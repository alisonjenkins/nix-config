# OCI image that runs the merge train (decision git/0006) as a CronJob on
# home-k8s-master-1. home-cluster pins it by digest:
#   clusters/home-cluster-1/flux-system/merge-train/cronjob.yaml
# Published to ghcr.io/alisonjenkins/merge-train by
# .github/workflows/merge-train-image.yaml.
{ self, ... }: {
  perSystem = { pkgs, lib, system, self', ... }:
    let
      scripts = pkgs.runCommand "merge-train-scripts" { } ''
        mkdir -p $out/share/merge-train
        cp -r --no-preserve=mode ${self + "/home/skills/git/scripts"}/. $out/share/merge-train/
        rm -rf $out/share/merge-train/tests
        chmod +x $out/share/merge-train/*.sh
        install -Dm755 ${self + "/pkgs/merge-train-image/entrypoint.sh"} $out/bin/merge-train-entrypoint
        patchShebangs $out
      '';

      # Everything merge-train.sh, its helpers and the entrypoint call.
      runtime = [
        pkgs.bash
        pkgs.coreutils
        pkgs.findutils
        pkgs.gh
        # No perl, python or docs: smaller image, less to patch.
        pkgs.gitMinimal
        pkgs.gnugrep
        pkgs.gnused
        pkgs.jq
        # ssh-keygen signs the train's merge commits.
        pkgs.openssh
        # flock, for the run lock.
        pkgs.util-linux
      ];

      uid = "10000";

      # ssh-keygen stops with "No user exists for uid" unless the uid has a
      # passwd entry, so the image ships one for the train user.
      etc = pkgs.runCommand "merge-train-etc" { } ''
        mkdir -p $out/etc
        printf 'root:x:0:0:root:/root:/sbin/nologin\ntrain:x:${uid}:${uid}:merge train:/home/train:/sbin/nologin\nnobody:x:65534:65534:nobody:/var/empty:/sbin/nologin\n' >$out/etc/passwd
        printf 'root:x:0:\ntrain:x:${uid}:\nnogroup:x:65534:\n' >$out/etc/group
      '';
    in
    {
      packages = lib.optionalAttrs (system == "x86_64-linux") {
        merge-train-image = pkgs.dockerTools.buildLayeredImage {
          name = "ghcr.io/alisonjenkins/merge-train";
          tag = "latest";
          # Reproducible: the same inputs give the same digest.
          created = "1970-01-01T00:00:01Z";
          contents = runtime ++ [ etc pkgs.cacert scripts ];
          extraCommands = ''
            mkdir -p tmp home/train
            chmod 1777 tmp
          '';
          config = {
            Entrypoint = [ "${scripts}/bin/merge-train-entrypoint" ];
            User = "${uid}:${uid}";
            WorkingDir = "/home/train";
            Env = [
              "PATH=${lib.makeBinPath runtime}"
              "HOME=/home/train"
              "SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
              "GIT_SSL_CAINFO=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
              "MERGE_TRAIN_BIN=${self'.packages.merge-train}/bin/merge-train"
              "MERGE_TRAIN_SCRIPT=${scripts}/share/merge-train/merge-train.sh"
              "GH_NO_UPDATE_NOTIFIER=1"
              "GH_PROMPT_DISABLED=1"
            ];
            Labels = {
              "org.opencontainers.image.source" = "https://github.com/alisonjenkins/nix-config";
              "org.opencontainers.image.description" = "nix-config merge train (decision git/0006)";
            };
          };
        };
      };

      checks = lib.optionalAttrs (system == "x86_64-linux") {
        merge-train-entrypoint-bats = pkgs.runCommand "merge-train-entrypoint-bats"
          {
            nativeBuildInputs = [ pkgs.bats pkgs.git pkgs.openssh pkgs.coreutils pkgs.shellcheck ];
          } ''
          shellcheck ${self.lib.repoSubset [ "pkgs/merge-train-image" ]}/pkgs/merge-train-image/entrypoint.sh
          export HOME=$TMPDIR
          bats ${self.lib.repoSubset [ "pkgs/merge-train-image" ]}/pkgs/merge-train-image/tests
          touch $out
        '';
      };
    };
}
