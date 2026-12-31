{ config, lib, ... }:
let
  cfg = config.modules.gradientTrial;

  serverDir = "${cfg.dataDir}/server";
  workerDir = "${cfg.dataDir}/worker";

  # The CloudNativePG certificate names this; /etc/hosts points it at the
  # fixed-address Service, so verify-full works from outside the cluster.
  databaseHost = "${cfg.database.cluster}-rw.${cfg.database.namespace}.svc.cluster.local";
  databaseCaFile = "/run/gradient-db-ca/ca.crt";

  publicKeyOf = cache:
    lib.findFirst (lib.hasPrefix "${cache}:")
      (throw "modules.gradientTrial: no trusted-public-keys entry for ${cache}")
      config.nix.settings.trusted-public-keys;

  upstream = url: keyName: {
    type = "external";
    display_name = lib.removePrefix "https://" url;
    inherit url;
    public_key = publicKeyOf keyName;
  };

  secretNames = [
    "jwt"
    "crypt"
    "cache_signing_key"
    "admin_password_hash"
    "project_ssh_key"
  ];
  secretPath = name: config.sops.secrets."gradient/${name}".path;

  dataDirUnits = [
    "gradient-server"
    "gradient-worker"
    "gradient-local-worker-token"
  ];
in
{
  options.modules.gradientTrial = {
    enable = lib.mkEnableOption "a trial Gradient CI server and local worker (docs/gradient-trial.md)";

    dataDir = lib.mkOption {
      type = lib.types.path;
      description = "Directory for the NAR cache and worker state. Its contents are disposable.";
    };

    database = {
      namespace = lib.mkOption {
        type = lib.types.str;
        default = "kagent";
        description = "Namespace of the CloudNativePG cluster holding the `gradient` database.";
      };
      cluster = lib.mkOption {
        type = lib.types.str;
        default = "kagent-db";
        description = "CloudNativePG cluster holding the `gradient` database. Gradient needs PostgreSQL 18.";
      };
      address = lib.mkOption {
        type = lib.types.str;
        default = "10.43.53.20";
        description = "ClusterIP of the Service in front of the cluster's primary (home-cluster).";
      };
    };

    secretsFile = lib.mkOption {
      type = lib.types.path;
      description = "SOPS file holding the keys under `gradient/`.";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 8180;
      description = "Loopback port of the web UI, API and binary cache.";
    };
  };

  config = lib.mkIf cfg.enable {
    sops.secrets = lib.listToAttrs (map
      (name: lib.nameValuePair "gradient/${name}" { sopsFile = cfg.secretsFile; })
      (secretNames ++ [ "database_password" ]));

    # Gradient reads this file untrimmed, so no trailing newline.
    # JIT off: compiling the graph writer's recursive queries takes ten times longer than running them.
    sops.templates."gradient-database-url".restartUnits = [ "gradient-server.service" ];
    sops.templates."gradient-database-url".content =
      "postgresql://gradient:${config.sops.placeholder."gradient/database_password"}"
      + "@${databaseHost}:5432/gradient?sslmode=verify-full&sslrootcert=${databaseCaFile}"
      + "&options[jit]=off";

    networking.hosts.${cfg.database.address} = [ databaseHost ];

    # The nixpkgs module, so the packages come from cache.nixos.org.
    services.gradient = {
      enable = true;
      domain = "localhost";
      environmentVariables = {
        GRADIENT_USE_TLS = false;
        GRADIENT_SERVE_URL = "http://localhost:${toString cfg.port}";
        GRADIENT_BASE_DIR = serverDir;
      };
      secrets = {
        jwtFile = secretPath "jwt";
        cryptFile = secretPath "crypt";
        databaseUrlFile = config.sops.templates."gradient-database-url".path;
      };

      worker = {
        enable = true;
        # Cores match CI's builds here. Cache fetches share the build slots, so
        # there are more slots than CI's max-jobs.
        environmentVariables = {
          GRADIENT_WORKER_BASE_DIR = workerDir;
          GRADIENT_WORKER_BUILD_MAX_CONCURRENT = 12;
          GRADIENT_WORKER_BUILD_MAX_CORES = config.nix.settings.cores;
          # The default is the host system alone, and one 32-bit build then aborts
          # the whole evaluation.
          GRADIENT_WORKER_SYSTEM_ARCHITECTURES = "x86_64-linux,i686-linux";
          # In MiB, across all evaluation subprocesses.
          GRADIENT_WORKER_EVAL_MAX_MEMORY = 32 * 1024;
        };
      };

      state = {
        users.admin = {
          email = "admin@localhost";
          superuser = true;
          password_file = secretPath "admin_password_hash";
        };
        projects.nix-config = {
          created_by = "admin";
          private_key_file = secretPath "project_ssh_key";
        };
        caches.trial = {
          created_by = "admin";
          signing_key_file = secretPath "cache_signing_key";
          projects = [ { name = "nix-config"; } ];
          # Leaves room on the build disk, which CI shares for build scratch.
          max_storage_gb = 150;
          upstream_caches = [
            (upstream "https://cache.nixcache.org" "nixcache.org-1")
            (upstream "https://cache.nixos.org" "cache.nixos.org-1")
          ];
        };
        # Evaluations are started by hand so they never race the GitHub Actions
        # run for the same commit.
        tasks.ali-desktop = {
          project = "nix-config";
          created_by = "admin";
          repository = "https://github.com/alisonjenkins/nix-config";
          wildcard = [ "nixosConfigurations.ali-desktop.config.system.build.toplevel" ];
          # A new task without triggers gets 300 s polling by default.
          triggers = [ { type = "polling"; active = false; } ];
          # Kept evaluations hold GC roots in the store CI also uses; default is 30.
          keep_evaluations = 3;
        };
      };
    };

    # The host firewall is off, so only the loopback bind keeps this private.
    services.nginx.virtualHosts.localhost.listen = [
      { addr = "127.0.0.1"; inherit (cfg) port; }
    ];

    # Activation can run before the build disk is mounted; the oneshot below
    # creates the directories instead.
    users.users.gradient.createHome = lib.mkForce false;
    users.users.gradient-worker.createHome = lib.mkForce false;

    # CloudNativePG replaces its CA every 90 days.
    systemd.timers.gradient-db-ca = {
      wantedBy = [ "timers.target" ];
      timerConfig.OnCalendar = "hourly";
    };

    systemd.services = lib.mkMerge [
      (lib.genAttrs dataDirUnits (_: {
        requires = [ "gradient-trial-dirs.service" ];
        after = [ "gradient-trial-dirs.service" ];
      }))
      {
        # A oneshot rather than tmpfiles: tmpfiles does not wait for `nofail`
        # mounts and would create these on the root disk, underneath the mount.
        gradient-trial-dirs = {
          unitConfig.RequiresMountsFor = [ cfg.dataDir ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
          script = ''
            install -d -m 0755 ${cfg.dataDir}
            install -d -m 0750 -o gradient -g gradient ${serverDir}
            install -d -m 0700 -o gradient-worker -g gradient-worker ${workerDir}
          '';
        };

        gradient-db-ca = {
          description = "Fetch the CA certificate of Gradient's database";
          after = [ "k3s.service" ];
          wants = [ "k3s.service" ];
          serviceConfig = {
            Type = "oneshot";
            TimeoutStartSec = "15min";
          };
          # Only ca.crt: the same Secret also holds the CA's private key.
          script = ''
            until encoded=$(${config.services.k3s.package}/bin/k3s kubectl \
              --namespace ${cfg.database.namespace} get secret ${cfg.database.cluster}-ca \
              --output 'jsonpath={.data.ca\.crt}') && [ -n "$encoded" ]; do
              echo "waiting for the ${cfg.database.cluster}-ca secret" >&2
              sleep 10
            done
            install -d -m 0755 "$(dirname ${databaseCaFile})"
            printf '%s' "$encoded" | base64 --decode > ${databaseCaFile}.new
            chmod 0444 ${databaseCaFile}.new
            mv ${databaseCaFile}.new ${databaseCaFile}
          '';
        };

        gradient-server = {
          wants = [ "gradient-db-ca.service" ];
          after = [ "gradient-db-ca.service" ];
          serviceConfig = {
            CPUWeight = 50;
            IOWeight = 50;
            # Gradient lists the host's addresses over netlink before it
            # allows any outgoing request. Appends to the module's list.
            RestrictAddressFamilies = [ "AF_NETLINK" ];
          };
        };

        gradient-worker.serviceConfig = {
          RestrictAddressFamilies = [ "AF_NETLINK" ];
          # Evaluation runs in this unit, outside the nix-daemon memory cap.
          MemoryHigh = "40G";
          MemoryMax = "48G";
          CPUWeight = 20;
          IOWeight = 50;
        };
      }
    ];
  };
}
