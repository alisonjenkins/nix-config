{ pkgs, lib, config, inputs, ... } @ args:
let
  mandates = import ../shared-mandates.nix;
  inherit (mandates) gitStrategy workStyle;

  # Read via `args ... or` for the same reason as hasFable below.
  cheapDelegate = args.cheapDelegate or "local";
  modelRouting = assert lib.assertOneOf "cheapDelegate" cheapDelegate [ "copilot" "gemini" "local" ];
    mandates.mkModelRouting cheapDelegate;

  # Fable is unavailable on the work account. A `model: fable` agent there does
  # NOT quietly fall back to opus — when a model is blocked, Claude Code falls
  # back to the subagent's *inherited* model, which is the sonnet main loop, so
  # the escalation would silently do nothing while appearing to work. Name the
  # top tier per host instead of relying on any fallback.
  #
  # Read via `args ... or` rather than a named formal: a lambda default on a
  # module argument is ignored by the module system (see
  # home/skills/programming/languages/nix.md), and this module is imported in
  # contexts that may not declare the arg at all.
  hasFable = args.hasFable or true;
  topTierModel = if hasFable then "fable" else "opus";

  # Work MCP server (work only): read via `args ... or` for the same reason as
  # hasFable above. It's a remote HTTP-only MCP server, so something has to
  # hold its bearer token. A Claude Code `http`-type entry would make Claude
  # Code itself hold it, sitting statically in ~/.claude.json — reachable by
  # any process running as this user. Instead `workMcpLauncher` below (a
  # stdio `mcp-remote` bridge) fetches the PAT (and the server's URL — kept
  # out of the Nix store the same way, since it names the internal service)
  # at invocation time from whichever store `workMcpProvider` names, so
  # neither value ever lives in a file Claude Code or anything else reads
  # from disk, and never in the Nix store (world-readable, and this repo's
  # CI pushes it to a binary cache). `workMcpProvider` is a one-line swap
  # between stores: "onepassword" (default — the work 1Password account) or
  # "keychain" (macOS Keychain).
  #
  # The onepassword provider's item/vault/field names would themselves leak
  # the internal service's name into this public repo, so they never appear
  # here as literal strings: `workMcpSecretsFile` names a sops-encrypted file
  # (see home/programs/ssh/default.nix for the same pattern with work SSH
  # keys) holding the actual `op://` refs, decrypted at activation into
  # `~/.local/state/work-mcp/`. The launcher reads them from there at
  # invocation time, so the refs live only in encrypted git history and the
  # user's own disk, never in a Nix string.
  workMcp = args.workMcp or false;
  workMcpProvider = args.workMcpProvider or "onepassword";
  workMcpSecretsFile = args.workMcpSecretsFile or null;
  workMcpKeychainService = args.workMcpKeychainService or "work-mcp";
  workMcpKeychainUrlService = args.workMcpKeychainUrlService or "work-mcp-url";
  workMcpTokenRefPath = "${config.home.homeDirectory}/.local/state/work-mcp/token_ref";
  workMcpUrlRefPath = "${config.home.homeDirectory}/.local/state/work-mcp/url_ref";

  # Consultant agents: read-only advisors the session escalates to when it hits
  # a countable trigger (third failed attempt, hard-to-reverse decision, …).
  # They are advisory by design — the expensive model decides, the sonnet main
  # loop writes the code, which is where the saving comes from.
  #
  # Frontmatter is generated here rather than living in the markdown so
  # consult-top's model can be templated from topTierModel. Same string-valued
  # `agents` entry the git agents already use.
  mkConsultant = { model, effort, maxTurns, skills, extraDenied ? [ ] }: body: ''
    ---
    name: ${body.name}
    description: ${body.description}
    model: ${model}
    effort: ${effort}
    maxTurns: ${toString maxTurns}
    memory: user
    skills:
    ${lib.concatMapStringsSep "\n" (s: "  - ${s}") skills}
    disallowedTools:
    ${lib.concatMapStringsSep "\n" (t: "  - ${t}") ([ "Edit" "Write" "NotebookEdit" ] ++ extraDenied)}
    ---

  '' + builtins.readFile body.path;

  consultOpus = mkConsultant {
    model = "opus";
    effort = "xhigh";
    maxTurns = 30;
    # Preloaded because a subagent gets no skill listing and cannot discover a
    # skill on its own. These two are what a consult is almost always about.
    skills = [ "debugging" "design" ];
  } {
    name = "consult-opus";
    description = "Consult a stronger model when stuck or facing a hard-to-reverse decision. Use on the third failed attempt at the same failure, when two hypotheses are disproved with no third, when a decision picks a dependency, data format or module boundary, or when the user reports the same thing still broken twice. Read-only: returns a decision and its rationale, not an edit.";
    path = ./agents/consult-opus.md;
  };

  consultTop = mkConsultant {
    model = topTierModel;
    effort = "max";
    maxTurns = 40;
    skills = [ "design" ];
    # Agent denied so the ladder terminates here regardless of the spawn-depth
    # limit: consult-top must never escalate further or fan out.
    extraDenied = [ "Agent" ];
  } {
    name = "consult-top";
    description = "Last-rung consultant for whole-system decisions and investigations larger than a single sitting. Spawned by consult-opus, not by the main session.";
    path = ./agents/consult-top.md;
  };

  cavemanPkg = pkgs.caveman;
  cavememPkg = pkgs.cavemem;
  # Off: in the memory benchmark its search put 6% of the needed facts in context
  # and answers had 18% of them (9% with no memory at all), at a higher cost
  # per query (scripts/retrieval-eval/bench/results/compare-memory.md).
  cavememEnabled = false;
  cavememHook = event: lib.optional cavememEnabled {
    hooks = [
      {
        type = "command";
        command = "${cavememPkg}/bin/cavemem hook run ${event}";
        timeout = 10;
      }
    ];
  };
  claudeStatusbarPkg = pkgs.claude-statusbar;

  # Time hooks (pkgs/claude-time-hooks): a poll guard before each Bash call and
  # a slow-step nudge after it. Silent unless they fire, so they cost no tokens
  # on an ordinary call. Never block a call.
  timeHook = mode: {
    matcher = "Bash";
    hooks = [
      {
        type = "command";
        command = "${pkgs.claude-time-hooks}/bin/claude-time-hooks ${mode}";
        timeout = 5;
      }
    ];
  };

  # Merged statusLine: caveman mode badge + claude-statusbar usage bar on one line.
  # Only one statusLine command may exist in settings.json, so we compose the two.
  # caveman-statusline.sh ignores stdin and prints nothing when no mode is active;
  # `cs` reads Claude Code's session JSON from stdin. So run caveman with stdin
  # closed to grab its badge, then hand the untouched real stdin to `cs`. Inline
  # `cs` (not `cs render`) — no daemon, no auto-upgrade, purely functional.
  statusLineCombined = pkgs.writeShellScript "claude-statusline-combined" ''
    badge=$(${pkgs.bash}/bin/bash "${cavemanPkg}/hooks/caveman-statusline.sh" </dev/null)
    [ -n "$badge" ] && printf '%s ' "$badge"
    exec ${claudeStatusbarPkg}/bin/cs
  '';

  # Cross-platform sound for the Notification hook (fires when Claude waits
  # for user input). Bypasses the tmux/ghostty bell-propagation chain.
  notifyBell = pkgs.writeShellScript "claude-notify-bell" (
    if pkgs.stdenv.hostPlatform.isDarwin then ''
      ${pkgs.coreutils}/bin/nohup /usr/bin/afplay /System/Library/Sounds/Glass.aiff >/dev/null 2>&1 &
    '' else ''
      ${pkgs.coreutils}/bin/nohup ${pkgs.pulseaudio}/bin/paplay \
        ${pkgs.sound-theme-freedesktop}/share/sounds/freedesktop/stereo/bell.oga \
        >/dev/null 2>&1 &
    ''
  );

  # /speckit-init — the single global entry point to GitHub spec-kit (replaces
  # cavekit's /ck:* commands). spec-kit's Claude integration is per-project: it
  # writes .claude/skills/speckit-<name>/SKILL.md plus a .specify/ tree of bash
  # scripts the generated skills shell out to, so it cannot be shipped globally.
  # This skill just runs the initialiser in whatever repo the session is in.
  # The `specify` binary is substituted as an absolute store path rather than
  # resolved from PATH.
  speckitInitSkill = pkgs.runCommand "speckit-init-skill" { } ''
    mkdir -p $out/speckit-init
    substitute ${./speckit-init-SKILL.md} $out/speckit-init/SKILL.md \
      --replace-fail '@specify@' '${lib.getExe pkgs.spec-kit}'
  '';

  # Merge skill directories from four sources: the curated anthropics/skills
  # subset (anthropic-skills.nix, shared with the cloud-kit package),
  # hire-your-mck (hire-your-mck.nix), the runtime-agnostic families in
  # home/skills/, and the skill-shipping packages (caveman, claude-statusbar,
  # spec-kit).
  anthropicSkillsFarm = pkgs.callPackage ./anthropic-skills.nix { };
  hireYourMckFarm = pkgs.callPackage ./hire-your-mck.nix { };
  # Locally-authored skills live at home/skills/, not under this module: they
  # carry agentskills.io spec frontmatter only and are linked into opencode too,
  # so no single agent runtime owns them. flake.lib.skills auto-discovers that
  # directory, so a new family needs no edit here.
  sharedSkillsFarm = pkgs.linkFarm "shared-skills" (
    lib.mapAttrsToList (name: path: { inherit name path; }) inputs.self.lib.skills
  );
  # modules.memoryRecall.skills.shortListing, read by path because this module is
  # imported where memoryRecall may not be.
  shortListing = lib.attrByPath [ "modules" "memoryRecall" "skills" "shortListing" ]
    { enable = false; chars = 160; }
    config;
  skillTransformPkg = lib.attrByPath [ "modules" "memoryRecall" "package" ] pkgs.memory-recall config;

  # With shortListing on, the installed SKILL.md files get a one-sentence
  # description and the full text as a "When to use" section; bundled files stay
  # symlinks. The sources are untouched.
  allSkills =
    if shortListing.enable then
      pkgs.runCommand "claude-code-skills-short" { nativeBuildInputs = [ skillTransformPkg ]; } ''
        skill-transform --input ${fullSkills} --output $out --short-chars ${toString shortListing.chars}
      ''
    else
      fullSkills;

  # modules.rootly, read by path because this module is imported where it may not be.
  rootly = lib.attrByPath [ "modules" "rootly" ] { enable = false; skills = null; } config;
  strobes = lib.attrByPath [ "modules" "strobes" ] { enable = false; skills = null; } config;
  printing3d = lib.attrByPath [ "modules" "printing3d" ] { enable = false; skills = null; } config;

  # The remaining paths are *parents* of many skills, so merging contents is right.
  fullSkills = pkgs.symlinkJoin {
    name = "claude-code-skills";
    paths = [
      anthropicSkillsFarm
      hireYourMckFarm
      sharedSkillsFarm
      "${cavemanPkg}/skills"
      "${claudeStatusbarPkg}/share/claude-statusbar/skills"
      speckitInitSkill
    ] ++ lib.optional config.programs.rea.enable config.programs.rea.skills
      ++ lib.optional rootly.enable rootly.skills
      ++ lib.optional strobes.enable strobes.skills
      ++ lib.optional printing3d.enable printing3d.skills;
  };

  lspmuxPkg = inputs.ali-neovim.packages.${pkgs.stdenv.hostPlatform.system}.lspmux;
  lspWrappers = inputs.ali-neovim.legacyPackages.${pkgs.stdenv.hostPlatform.system}.lspWrappers;

  # Helper: wrap a binary path with lspmux client
  mux = bin: {
    command = "${lspmuxPkg}/bin/lspmux";
    args = [ "client" "--server-path" bin ];
  };

  # rust-analyzer builds every Cargo project it finds one level below its root,
  # so starting it in a folder of repositories runs cargo check in all of them.
  rustLsp = pkgs.writeShellApplication {
    name = "rust-lsp";
    text = ''
      dir=$PWD
      until [[ -e $dir/.git || -e $dir/Cargo.toml || -e $dir/rust-project.json ]]; do
        if [[ $dir == / ]]; then
          printf 'event=rust_lsp_refused reason=not_in_a_project path=%q\n' "$PWD" >&2
          exit 1
        fi
        dir=''${dir%/*}
        dir=''${dir:-/}
      done
      exec ${lib.escapeShellArgs ([ (mux serverBinaries.rust).command ] ++ (mux serverBinaries.rust).args)}
    '';
  };

  # Claude-Code-specific extension-to-language mappings
  extensionMappings = {
    nix        = { ".nix" = "nix"; };
    go         = { ".go" = "go"; ".mod" = "gomod"; };
    python     = { ".py" = "python"; };
    bash       = { ".sh" = "shellscript"; ".bash" = "shellscript"; };
    typescript = { ".ts" = "typescript"; ".tsx" = "typescriptreact";
                   ".js" = "javascript"; ".jsx" = "javascriptreact"; };
    rust       = { ".rs" = "rust"; };
    terraform  = { ".tf" = "terraform"; ".tfvars" = "terraform-vars"; };
    yaml       = { ".yaml" = "yaml"; ".yml" = "yaml"; };
    json       = { ".json" = "json"; ".jsonc" = "jsonc"; };
    lua        = { ".lua" = "lua"; };
    toml       = { ".toml" = "toml"; };
    markdown   = { ".md" = "markdown"; };
    docker     = { ".dockerfile" = "dockerfile"; };
  };

  # ---- MCP gateway (mcp-gateway) ---------------------------------------------
  # A single always-on aggregator MCP server that hosts the heavy / situational
  # downstream servers (github, k8s, terraform, obscura, context7). Those
  # downstreams connect to the GATEWAY, not to Claude Code — so their tool names
  # AND their verbose `instructions` blocks never enter Claude Code's per-session
  # context (the dominant subagent-baseline cost). The model reaches them lazily
  # through the gateway_* meta-tools (gateway_search_tools / gateway_invoke).
  #
  # We do NOT route nixos / cavemem through the gateway: nixos is used
  # constantly in this repo.
  #
  # mcp-gateway's per-backend `command` is a single shlex-split string with NO
  # `args` list and NO shell — so github + obscura (which need launch-time setup:
  # a gh-keyring token; an obscura storage dir + UK-locale env) are each wrapped
  # in their own store-path launcher script, referenced as an absolute command.
  githubMcpLauncher = pkgs.writeShellScript "github-mcp-launcher" ''
    export GITHUB_PERSONAL_ACCESS_TOKEN="$(${pkgs.gh}/bin/gh auth token)"
    exec ${pkgs.master.github-mcp-server}/bin/github-mcp-server stdio
  '';

  # Fetches the work MCP PAT and server URL at invocation time from whichever
  # store `workMcpProvider` names, then bridges this stdio MCP connection to
  # that remote HTTP endpoint via `mcp-remote` (npx), injecting the token as
  # a header on that one subprocess only. Swapping provider is a one-line
  # change (`workMcpProvider`) — both branches just set `token`/`url`.
  workMcpLauncher = pkgs.writeShellScript "work-mcp-launcher" ''
    set -euo pipefail
    case "${workMcpProvider}" in
      onepassword)
        token=$(${pkgs._1password-cli}/bin/op read "$(cat "${workMcpTokenRefPath}")")
        url=$(${pkgs._1password-cli}/bin/op read "$(cat "${workMcpUrlRefPath}")")
        ;;
      keychain)
        token=$(/usr/bin/security find-generic-password \
          -a "$USER" -s "${workMcpKeychainService}" -w)
        url=$(/usr/bin/security find-generic-password \
          -a "$USER" -s "${workMcpKeychainUrlService}" -w)
        ;;
      *)
        echo "workMcpLauncher: unknown workMcpProvider '${workMcpProvider}'" >&2
        exit 1
        ;;
    esac
    # Pass the token via env, not argv: an argv value is visible to any local
    # user via `ps aux` / `/proc/<pid>/cmdline`. The single-quoted arg below
    # is the literal string `''${WORK_MCP_TOKEN}` (bash leaves it unexpanded
    # inside single quotes) — mcp-remote expands `''${VAR}` in header values
    # itself, from its own env, so the token never appears as a process
    # argument anywhere. The URL is a plain argv value (not a secret in the
    # same sense) but is still fetched at runtime rather than hardcoded here,
    # since the Nix store is world-readable and this repo's CI pushes it to
    # a binary cache — the internal hostname shouldn't sit in either.
    exec env WORK_MCP_TOKEN="$token" ${pkgs.nodejs}/bin/npx -y mcp-remote \
      "$url" \
      --header 'Authorization:Bearer ''${WORK_MCP_TOKEN}'
  '';

  obscuraMcpLauncher = pkgs.writeShellScript "obscura-mcp-launcher" ''
    dir="''${XDG_STATE_HOME:-$HOME/.local/state}/obscura"
    mkdir -p "$dir"
    exec env OBSCURA_TIMEZONE=Europe/London OBSCURA_GEOLOCATION=51.5074,-0.1278 \
      ${pkgs.obscura}/bin/obscura --storage-dir "$dir" \
      mcp --stealth --allow-private-network
  '';

  # YAML config for the gateway. `command` strings are shlex-split (spaces =
  # arg separators), so absolute store paths + plain trailing args are fine;
  # anything needing env/setup goes through a launcher script above.
  # REA (~170 tools) sits here when enabled so its tool names stay out of every
  # session's context; its skill says how to load it.
  gatewayBackends = [ "github" "k8s" "terraform" "obscura" "context7" ]
    ++ lib.optional config.programs.rea.enable "rea";

  # Pre-indented to sit under `backends:` in the YAML below.
  reaGatewayBackend = lib.optionalString config.programs.rea.enable (lib.concatStringsSep "\n" [
    "  rea:"
    "    description: \"Reverse engineering: decompile and inspect binaries, packages, firmware and web apps\""
    "    command: \"${config.programs.rea.mcpLauncher}\""
  ]);

  mcpGatewayConfig = pkgs.writeText "mcp-gateway.yaml" ''
    meta_mcp:
      enabled: true
      # warm_start is REQUIRED for discovery: without it backends stay stopped
      # with tools_count=0 and gateway_search_tools returns nothing. Warm-start
      # spawns each backend once at session start and caches its tool list, so
      # the model can find downstream tools via gateway_search_tools — while the
      # client still sees only the ~15 gateway_* meta-tools (the token win). This
      # is no worse than the old setup, where each of these ran as a direct
      # per-session MCP server anyway (just with all their tool names in context).
      warm_start: ${builtins.toJSON gatewayBackends}
    backends:
      github:
        description: "GitHub API: issues, pull requests, code search, releases, commits"
        command: "${githubMcpLauncher}"
      k8s:
        description: "Kubernetes: contexts, namespaces, nodes, resources, pod logs and exec"
        command: "${pkgs.master.mcp-k8s-go}/bin/mcp-k8s-go"
      terraform:
        description: "Terraform registry: providers, modules, policies and docs"
        command: "${pkgs.master.terraform-mcp-server}/bin/terraform-mcp-server stdio"
      obscura:
        description: "Headless stealth browser for web scraping, fetches and form automation"
        command: "${obscuraMcpLauncher}"
      context7:
        description: "Up-to-date library / framework / SDK documentation lookup"
        command: "${pkgs.master.context7-mcp}/bin/context7-mcp"
    ${reaGatewayBackend}
  '';

  # Datadog-scoped Claude: layers the pup-claude plugin (Datadog `pup` CLI + 49
  # agents + skills) onto the default wrapped `claude` only when invoked, keeping
  # pup out of the default session/subagent baseline. Resolves `claude` from the
  # ambient PATH (the home-manager-wrapped binary) so its own --plugin-dir /
  # --mcp-config wrapping is preserved; this just appends another --plugin-dir.
  claudeDd = pkgs.writeShellScriptBin "claude-dd" ''
    exec claude --plugin-dir ${pkgs.pup-claude} "$@"
  '';

  # Subcommand-aware dispatcher nested INSIDE programs.claude-code.package.
  #
  # The home-manager claude-code module delivers our mcpServers + lspServers
  # (and superpowers) by wrapping the binary with `--plugin-dir <…>`
  # flags injected into EVERY invocation. But Claude Code's subcommands
  # (`remote-control`, `mcp`, `setup-token`, …) reject `--plugin-dir` and die
  # with `Error: Unknown argument: <plugindir>`. The module's `finalPackage`
  # wrapper is readOnly/internal (not overridable) and structural (it carries
  # the MCP/LSP config), so we can't drop it.
  #
  # Instead we hand the module a `package` whose own `bin/claude` is this
  # dispatcher around the real binary (`bin/.claude-real`). The module then
  # renames our dispatcher to `.claude-wrapped` and wraps THAT with its
  # `--plugin-dir` flags. Call chain: module-wrapper → dispatcher → real claude.
  # The dispatcher peels the module-injected flags and forwards them only for
  # the bare REPL / prompt invocations, stripping them when a subcommand follows
  # so subcommands run clean. `@REAL@` is substituted with the absolute store
  # path of `.claude-real` at build time (below).
  #
  # Since claudeWrapped carries a version >= 2.1.157 the module no longer
  # injects any flags (plugins, MCP and LSP load as personal plugins from
  # ~/.claude/skills/), so the peeling is a no-op guard. The dispatcher stays
  # for the Darwin cert-store fix and in case the module falls back to the
  # legacy wrapper again.
  claudeDispatcher = pkgs.writeShellScript "claude-dispatcher" ''
    ${lib.optionalString pkgs.stdenv.hostPlatform.isDarwin ''
      # nixpkgs' launcher does `--set-default CLAUDE_CODE_CERT_STORE system`,
      # which on the work Mac makes every session fail with
      # UNABLE_TO_GET_ISSUER_CERT_LOCALLY. It only sets the variable when
      # unset, so an empty value keeps Claude Code on its own default store.
      # Set here rather than via home.sessionVariables: shells that inherit
      # __HM_SESS_VARS_SOURCED (tmux panes) never re-source those.
      export CLAUDE_CODE_CERT_STORE="''${CLAUDE_CODE_CERT_STORE-}"
    ''}
    inject=()
    while [ $# -gt 0 ]; do
      case "$1" in
        # `--flag=value` form: single token.
        --plugin-dir=*|--plugin-dir-no-mcp=*|--mcp-config=*) inject+=("$1"); shift ;;
        # `--flag value` form: consume the value too, but guard against a
        # trailing flag with no value (else `shift 2` errors / loops forever).
        --plugin-dir|--plugin-dir-no-mcp|--mcp-config)
          if [ $# -ge 2 ]; then inject+=("$1" "$2"); shift 2; else inject+=("$1"); shift; fi ;;
        *) break ;;
      esac
    done
    case "''${1:-}" in
      remote-control|rc|mcp|config|setup-token|update|doctor|plugin|marketplace|login|logout|auth|agents|serve|install|migrate-installer|setup)
        # Subcommand: drop the injected --plugin-dir/--mcp-config flags.
        exec -a "$0" @REAL@ "$@" ;;
      *)
        # REPL or prompt arg: keep the plugins/MCP config.
        exec -a "$0" @REAL@ "''${inject[@]}" "$@" ;;
    esac
  '';

  # claude-code with bin/claude replaced by the dispatcher; the upstream
  # entrypoint is preserved as bin/.claude-real.
  #
  # The name carries the version: home-manager reads it with lib.getVersion to
  # decide between persistent personal plugins (2.1.157+, linked under
  # ~/.claude/skills/) and the legacy `--plugin-dir` wrapper. Without it the
  # module falls back to the legacy wrapper and warns on every eval.
  claudeWrapped = pkgs.symlinkJoin {
    name = "claude-code-${pkgs.claude-code.version}";
    inherit (pkgs.claude-code) version;
    paths = [ pkgs.claude-code ];
    postBuild = ''
      mv $out/bin/claude $out/bin/.claude-real
      install -m755 ${claudeDispatcher} $out/bin/claude
      substituteInPlace $out/bin/claude --replace '@REAL@' "$out/bin/.claude-real"
      chmod 555 $out/bin/claude
    '';
    inherit (pkgs.claude-code) meta;
  };

  # Map friendly name → binary path from neovim flake's exports.
  # Prefers faster alternatives (pyright, vtsls, tfls) where available.
  serverBinaries = {
    nix        = "${lspWrappers.nixd}/bin/nixd";
    go         = "${lspWrappers.gopls}/bin/gopls";
    python     = "${lspWrappers.pyright}/bin/pyright-langserver";
    bash       = "${lspWrappers.bash-language-server}/bin/bash-language-server";
    typescript = "${lspWrappers.vtsls}/bin/vtsls";
    rust       = "${lspWrappers.rust-analyzer}/bin/rust-analyzer";
    terraform  = "${lspWrappers.tfls}/bin/tfls";
    yaml       = "${lspWrappers.yaml-language-server}/bin/yaml-language-server";
    json       = "${lspWrappers.vscode-json-language-server}/bin/vscode-json-language-server";
    lua        = "${lspWrappers.emmylua-ls}/bin/emmylua-ls";
    toml       = "${lspWrappers.taplo-lsp}/bin/taplo-lsp";
    markdown   = "${lspWrappers.marksman}/bin/marksman";
    docker     = "${lspWrappers.docker-langserver}/bin/docker-langserver";
  };
in
{
  imports = [ inputs.claude-monitor.homeManagerModules.default ];

  # Decrypts the onepassword provider's `op://` refs out of sops at
  # activation time — see workMcpSecretsFile above for why they can't be Nix
  # strings in this public repo.
  sops.secrets = lib.mkIf (workMcp && workMcpProvider == "onepassword") {
    "op_token_ref" = {
      sopsFile = workMcpSecretsFile;
      mode = "0600";
      path = workMcpTokenRefPath;
    };
    "op_url_ref" = {
      sopsFile = workMcpSecretsFile;
      mode = "0600";
      path = workMcpUrlRefPath;
    };
  };

  # Live dashboard of every Claude Code session in tmux (working / needs
  # permission / your turn). The module appends its `claude-monitor hook`
  # entries to programs.claude-code.settings.hooks alongside the ones below.
  programs.claude-monitor.enable = true;
  # nixpkgs 26.11 links rusqlite against the system sqlite; claude-monitor does not list it yet.
  programs.claude-monitor.package = inputs.claude-monitor.packages.${pkgs.stdenv.hostPlatform.system}.default.overrideAttrs (old: {
    buildInputs = (old.buildInputs or [ ]) ++ [ pkgs.sqlite ];
  });

  # Web view as a background user service (systemd unit on Linux, launchd agent
  # on macOS); it also runs the live refresh loop that keeps the store current
  # for `restore`. Port 8801: DynamoDB Local holds the 8765 default on
  # ali-desktop. mTLS is on everywhere, with the client certificate imported
  # into the Zen profile at activation (Linux and macOS). See
  # docs/ai-control-centre.md and ADR 0042.
  programs.claude-monitor.serve = {
    enable = true;
    port = 8801;
    mtls = true;
  };
  programs.claude-monitor.web.browserSetup = {
    enable = true;
    browsers = [ "zen" ];
  };

  # spec-kit (`specify`) serves both agents: Claude Code via the /speckit-init
  # skill above, and GitHub Copilot CLI via `specify init --integration copilot`.
  home.packages = [ claudeDd claudeStatusbarPkg pkgs.spec-kit ];

  programs.claude-code = {
    enable = true;
    package = claudeWrapped;

    settings = {
      enabledPlugins."cc-plugin-you-should-know@builtin" = true;

      # Opt out of autoupdate/error-reporting/bug-command. We deliberately do
      # NOT set DISABLE_TELEMETRY (nor the umbrella
      # CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC): DISABLE_TELEMETRY also
      # disables Claude Code's feature-flag (GrowthBook) evaluation, which
      # Remote Control requires — setting it silently removes /remote-control
      # from the menu ("Remote Control requires feature-flag evaluation, which
      # is disabled because DISABLE_TELEMETRY is set"). Leaving it unset only
      # re-enables the feature-flag config fetch; OTel usage export stays off
      # (opt-in via CLAUDE_CODE_ENABLE_TELEMETRY, which
      # home/modules/observability-stack sets when that module is on). The superpowers
      # brainstorm primeradiant.com logo beacon — the original reason for
      # DISABLE_TELEMETRY — is suppressed independently via its own dedicated
      # SUPERPOWERS_DISABLE_TELEMETRY switch below.
      env = {
        SUPERPOWERS_DISABLE_TELEMETRY = "1";
        DISABLE_AUTOUPDATER = "1";
        DISABLE_ERROR_REPORTING = "1";
        DISABLE_BUG_COMMAND = "1";
        CLAUDE_CODE_SUBAGENT_MODEL = "haiku";
      };

      alwaysThinkingEnabled = true;

      # Tokens, capped at the model's window: pulls compaction forward on 1M-window models.
      autoCompactWindow = 350000;

      # Sonnet always, including plan mode: it is the fastest model that
      # isn't Haiku, and Haiku can't run auto mode. Everything Sonnet cannot
      # handle alone — a hard design call, plan mode on something with no
      # obvious shape, being stuck — escalates on demand through the
      # consultant agents below instead of running the whole session on a
      # bigger, slower model by default.
      #
      # Note this key is now nix-managed, so the activation script at the foot
      # of this file replaces it on every rebuild: a `/model` chosen mid-session
      # lasts for that session and is reset to sonnet on the next switch.
      # Main loop only. Sub-agents that name no model fall through to
      # CLAUDE_CODE_SUBAGENT_MODEL (env above); per-agent `model:` still wins since
      # Claude Code 2.1.251. Never set CLAUDE_CODE_SUBAGENT_MODEL_FORCE: it would override them.
      model = "sonnet";

      # Skill listing visibility. The listing budget is 1% of the model's
      # context window, with per-entry text capped at 1536 chars; on a 1M-token
      # model there is headroom, but on a 200k model the listing truncates and
      # Claude Code drops descriptions from the least-used skills first.
      #
      # Values: "on" (default) | "name-only" (listed without description) |
      # "user-invocable-only" (hidden from Claude, still typable) | "off".
      # Only bundled/personal/project skills — plugin skills ignore this.
      #
      # Used here to make the specialist skills below *children* of a family
      # skill: "name-only" keeps them fully invocable and visible in the `/`
      # menu, but drops their (long) descriptions from the listing. The parent
      # family skill carries the trigger keywords and routes to them, so they
      # cost ~10 chars each in baseline context instead of ~500.
      #   documents -> docx, pdf, pptx, xlsx, doc-coauthoring, internal-comms
      #   web-ui    -> frontend-design, web-artifacts-builder, webapp-testing
      #   skill-authoring -> skill-creator
      #   token-efficiency -> mcp-builder
      #   delegation -> local-llm-setup, cavecrew
      #   review    -> security
      #   documents -> slack-gif-creator, hire-your-mck
      # "user-invocable-only" removes a skill from the model's listing but keeps
      # it in the / menu: for skills only the user ever starts. Skill-doctor on
      # 2026-10-27 showed the model had invoked none of these on either machine
      # (ADR 0055).
      skillOverrides = {
        docx = "name-only";
        pdf = "name-only";
        pptx = "name-only";
        xlsx = "name-only";
        doc-coauthoring = "name-only";
        internal-comms = "name-only";
        hire-your-mck = "name-only";
        frontend-design = "name-only";
        web-artifacts-builder = "name-only";
        webapp-testing = "name-only";
        skill-creator = "name-only";
        # Never model-invoked; routed from the families above, the name still shows.
        mcp-builder = "name-only";
        slack-gif-creator = "name-only";
        local-llm-setup = "name-only";
        security = "name-only";
        cavecrew = "name-only";
        # Slash commands the user types; claude-statusbar stays listed as the
        # router for the statusbar-* commands.
        caveman = "user-invocable-only";
        caveman-commit = "user-invocable-only";
        caveman-compress = "user-invocable-only";
        caveman-help = "user-invocable-only";
        caveman-review = "user-invocable-only";
        caveman-stats = "user-invocable-only";
        statusbar = "user-invocable-only";
        statusbar-doctor = "user-invocable-only";
        statusbar-preview = "user-invocable-only";
        statusbar-reset = "user-invocable-only";
        statusbar-style = "user-invocable-only";
        statusbar-theme = "user-invocable-only";
        speckit-init = "user-invocable-only";
        nix-pull-build = "user-invocable-only";
        process-todo = "user-invocable-only";
        docs-audit = "user-invocable-only";
        ci-audit = "user-invocable-only";
        # Skills synced from claude.ai (~/.claude/skills/synced). The docs only
        # offer syncClaudeAiSkills = false for the whole set; a prefixed key
        # here is undocumented but verified on 2.1.308 to take the skill out of
        # the listing. Together they were 3,160 tokens a turn on the desktop,
        # the single largest item, with chrome-browser the only one the model
        # had ever run. Four duplicate the local farm (docx, pdf, pptx, xlsx).
        "anthropic-skills:built-in-browser" = "user-invocable-only";
        "anthropic-skills:computer-use" = "user-invocable-only";
        "anthropic-skills:deep-research" = "user-invocable-only";
        "anthropic-skills:docs" = "user-invocable-only";
        "anthropic-skills:docx" = "user-invocable-only";
        "anthropic-skills:google-workspace" = "user-invocable-only";
        "anthropic-skills:import-memory" = "user-invocable-only";
        "anthropic-skills:morning" = "user-invocable-only";
        "anthropic-skills:pdf" = "user-invocable-only";
        "anthropic-skills:pptx" = "user-invocable-only";
        "anthropic-skills:skill-creator" = "user-invocable-only";
        "anthropic-skills:xlsx" = "user-invocable-only";
      };

      # Terminal UI renderer: "fullscreen" = flicker-free alt-screen renderer
      # with virtualized scrollback (equivalent to CLAUDE_CODE_NO_FLICKER=1).
      # Equivalent to running `/tui fullscreen`. "default" = classic renderer.
      tui = "fullscreen";

      # Caveman mode badge + claude-statusbar usage bar (merged, see statusLineCombined).
      statusLine = {
        type = "command";
        command = "${statusLineCombined}";
      };

      permissions = {
        defaultMode = "auto";
        allow = [
          "Read(*)"
          "Edit(*)"
          "Write(*)"
          "WebFetch(*)"
          "WebSearch(*)"
          "mcp__nixos__*"
          "mcp__cavemem__*"
          # MCP gateway: auto-allow only the read-only discovery meta-tools.
          # gateway_invoke is deliberately NOT allowed so that actual downstream
          # calls (incl. k8s / terraform mutations, github writes) prompt — the
          # Bash safety hook never covered MCP tools, and routing 5 servers
          # through one gateway would otherwise collapse their per-server gating.
          "mcp__mcp-gateway__gateway_list_servers"
          "mcp__mcp-gateway__gateway_list_tools"
          "mcp__mcp-gateway__gateway_search_tools"
          "Bash(git:*)"
          "Bash(GIT_PAGER=cat git:*)"
          "Bash(GIT_DIFF_OPTS= git:*)"
          "Bash(nix:*)"
          "Bash(nix-build:*)"
          "Bash(nix-shell:*)"
          "Bash(nix-store:*)"
          "Bash(nix-instantiate:*)"
          "Bash(nix-prefetch-url:*)"
          "Bash(nix-collect-garbage:*)"
          "Bash(just:*)"
          # Gemini delegation. Auto mode's classifier refuses to start agy under
          # write-shell (an agent that runs commands), so delegated build and
          # test work never ran. agy's own allow/deny rules from
          # home/modules/antigravity-cli are the guardrail: no push, PR writes,
          # cluster, secrets or deploy.
          "Bash(bash ${config.home.homeDirectory}/.claude/skills/delegation/scripts/delegate-to-gemini.sh:*)"
          "Bash(bash ~/.claude/skills/delegation/scripts/delegate-to-gemini.sh:*)"
          "Bash(DELEGATE_MODEL=gemini-4-argon-medium bash ~/.claude/skills/delegation/scripts/delegate-to-gemini.sh:*)"
          "Bash(DELEGATE_MODEL=gemini-4-argon-high bash ~/.claude/skills/delegation/scripts/delegate-to-gemini.sh:*)"
          "Bash(grep:*)"
          "Bash(find:*)"
          "Bash(ls:*)"
          "Bash(cat:*)"
          "Bash(head:*)"
          "Bash(tail:*)"
          "Bash(wc:*)"
          "Bash(which:*)"
          "Bash(echo:*)"
          "Bash(python3:*)"
          "Bash(jq:*)"
          "Bash(curl:*)"
          "Bash(gh:*)"
          "Bash(systemctl status:*)"
          "Bash(systemctl cat:*)"
          "Bash(systemctl list-units:*)"
          "Bash(systemctl show:*)"
          "Bash(journalctl:*)"
          "Bash(dmesg:*)"
          "Bash(sensors:*)"
          "Bash(fish:*)"
          "Bash(chmod:*)"
          "Bash(mkdir:*)"
          "Bash(cargo:*)"
          "Bash(bash -n:*)"
          "Bash(sops:*)"
          "Bash(kubectl:*)"
          "Bash(k3s:*)"
          "Bash(ssh-keygen:*)"
          "Bash(nix-env:*)"
        ];
        deny = [ ];
      };

      hooks = {
        PermissionRequest = [
          {
            matcher = "Bash";
            hooks = [
              {
                type = "agent";
                prompt = builtins.concatStringsSep "\n" [
                  "You are a safety-validation agent protecting a NixOS Linux workstation. A Bash command is about to be executed that doesn't match any pre-approved pattern. Your job is to investigate whether it is safe, and if so, optionally cache the approval."
                  ""
                  "COMMAND BEING EVALUATED:"
                  "$TOOL_INPUT"
                  ""
                  "INVESTIGATION GUIDELINES:"
                  "- FIRST, read the conversation transcript at the path provided in the input JSON (transcript_path field) to understand the calling agent's INTENT — what task is it trying to accomplish and why is it running this command? Understanding intent is critical to making the right safety call."
                  "- If the command references a script file, READ the script to understand what it does"
                  "- If the command uses rm/delete on a path, verify what's at that path"
                  "- If the command involves git push, check which branch is current and whether --force is used"
                  "- If the command pipes output to another command, evaluate the full pipeline"
                  "- For commands with variable expansion or subshells, consider what they might resolve to"
                  ""
                  "DENY (respond 'no') — ONLY for commands that are clearly and unambiguously destructive regardless of intent:"
                  "- Destructively remove files from important system/user paths (/, /home, /etc, /boot, /nix, /usr, ~) — but NOT project-local or temp paths"
                  "- Write to block devices (dd of=/dev/sdX, mkfs, wipefs, shred, fdisk/parted on /dev/)"
                  "- Force-push to main/master, git reset --hard, git clean -f, or git checkout/restore . (discard uncommitted work)"
                  "- Shut down, reboot, halt, or poweroff the system"
                  "- Stop/disable/mask critical services (sshd, NetworkManager, nix-daemon, systemd-*, dbus, tailscaled, udev)"
                  "- Execute piped remote code (curl|bash, wget|sh, eval $(curl ...))"
                  "- Kill PID 1 or critical system processes"
                  "- Write directly to /etc or redirect to block devices"
                  ""
                  "ALLOW (respond 'yes') if the command is safe based on both the command itself AND the calling agent's intent:"
                  "- Normal development workflow (any standard CLI tools)"
                  "- Reading system state (systemctl, journalctl, dmesg, ip, ss, etc.)"
                  "- Cleaning project-local or temp files"
                  "- Building, testing, or evaluating"
                  "- Pushing to git without --force"
                  "- Fetching data without piping to a shell"
                  "- Any read-only or informational command"
                  "- Sending secrets/credentials to remote servers IF the intent is clearly legitimate (deployment, server configuration, sops operations, etc.)"
                  ""
                  "ESCALATE TO USER (respond 'ask') — when you've investigated intent but are still uncertain:"
                  "- The command could be safe or dangerous depending on context you can't fully determine even after reading the transcript"
                  "- Sending secrets/credentials to remote servers where the intent is unclear or suspicious"
                  "- Significant financial cost — provisioning expensive cloud resources (large EC2 like *.metal/*.24xlarge, GPU instances), creating cloud infra without cost controls, or high-volume paid API calls"
                  "- Unfamiliar tools or complex pipelines with hard-to-predict effects"
                  "- Any command where you're not confident after investigation"
                  ""
                  "When escalating, include a brief explanation of: what the command does, what the calling agent's apparent intent is, and why you're still uncertain. Give the user enough context to make an informed decision."
                  ""
                  "CACHING APPROVED COMMANDS:"
                  "If you decide to ALLOW the command, consider whether it is safe to cache a generalized pattern so this command type doesn't trigger the agent again. Be CONSERVATIVE with caching — a cached pattern auto-allows ALL future commands matching it without any safety review."
                  ""
                  "SAFE TO CACHE (add a Bash(command-prefix:*) pattern to .claude/settings.local.json):"
                  "- Read-only/informational commands that are always safe regardless of arguments (e.g., lspci, ip addr, ss, uname, df, free, top, ps, env, printenv, pw-cli, wpctl, iw, iwctl)"
                  "- Development tools that are inherently safe (e.g., cargo build, make, npm run, rustc)"
                  "- Commands already in the base allows that were somehow missed"
                  ""
                  "DO NOT CACHE — approve for this invocation only:"
                  "- Commands involving file deletion (rm, shred, unlink) — safe this time doesn't mean safe every time"
                  "- Commands involving network transfers (scp, rsync, curl with POST/PUT, nc, ssh) — destination matters"
                  "- Commands involving secrets or credentials — context-dependent"
                  "- Cloud provider CLI commands (aws, gcloud, az, terraform) — cost/scope varies per invocation"
                  "- Commands involving system modification (systemctl restart/enable, mount, umount)"
                  "- Package installation or removal commands"
                  "- Any command where different arguments could make it dangerous"
                  ""
                  "To cache: Read .claude/settings.local.json, add the pattern to permissions.allow, write the file back."
                  "To approve without caching: Just respond 'yes' without modifying any files."
                  ""
                  "Respond with ONLY one of: 'yes', 'no', or 'ask' followed by a brief reason if 'no' or 'ask'."
                ];
                timeout = 60;
              }
            ];
          }
        ];

        # Audible bell when Claude waits for user input — works under tmux+ghostty
        # where the terminal bell chain is suppressed.
        Notification = [
          {
            hooks = [
              {
                type = "command";
                command = "${notifyBell}";
                timeout = 5;
              }
            ];
          }
        ];

        # Caveman: auto-loads the full/mode-filtered SKILL.md as hidden system context each session
        # Cavemem: captures session start event for cross-session memory
        SessionStart = [
          {
            hooks = [
              {
                type = "command";
                command = "${pkgs.nodejs}/bin/node \"${cavemanPkg}/hooks/caveman-activate.js\"";
                timeout = 5;
                statusMessage = "Loading caveman mode...";
              }
            ];
          }
        ] ++ cavememHook "session-start";

        # Caveman: tracks /caveman commands and natural-language activation phrases
        # Cavemem: records each prompt for memory
        UserPromptSubmit = [
          {
            hooks = [
              {
                type = "command";
                command = "${pkgs.nodejs}/bin/node \"${cavemanPkg}/hooks/caveman-mode-tracker.js\"";
                timeout = 5;
                statusMessage = "Tracking caveman mode...";
              }
            ];
          }
        ] ++ cavememHook "user-prompt-submit";

        # Time hooks: record each Bash call's start and warn on polling.
        PreToolUse = [ (timeHook "pre") ];

        # Cavemem: captures tool results for memory
        # Time hooks: nudge after a Bash call that blocked for minutes
        PostToolUse = cavememHook "post-tool-use" ++ [ (timeHook "post") ];

        # Audible bell on task completion — Stop fires immediately at end of
        # turn, unlike Notification which only fires after ~60s idle.
        # Cavemem: persists session memory on agent stop
        Stop = [
          {
            hooks = [
              {
                type = "command";
                command = "${notifyBell}";
                timeout = 5;
              }
            ];
          }
        ] ++ cavememHook "session-end";
      };
    };

    # claude-statusbar slash commands (/statusbar, /statusbar-theme, …), source-
    # linked from the package into ~/.claude/commands/. Uses commandsDir (a
    # source-linked directory) rather than the `commands` attrset: that option's
    # string values are written as literal file *content*, whereas commandsDir
    # links the store-path dir.
    commandsDir = "${claudeStatusbarPkg}/share/claude-statusbar/commands";

    # cavekit used to live here (the "ck:" namespace — /ck:spec, /ck:build,
    # /ck:check). GitHub spec-kit replaced it: see the speckitInitSkill in the
    # let block and docs/spec-kit-setup.md. `pkgs.cavekit` is still packaged, so
    # re-adding it here is all it takes to bring the /ck:* commands back.
    # pup-claude is intentionally NOT global — it ships 49 agents + ~14 skills
    # that would load into every session/subagent. It's layered in on demand via
    # the `claude-dd` wrapper (see let block) only for Datadog work.
    # Named, so each plugin's directory under ~/.claude/skills/ is stable
    # (a list derives names from store paths, e.g. `bxa1s0m3h4sh-source`).
    # A mod sharing a packaged plugin's name would silently replace it in
    # the `//`, so reject that at eval time.
    plugins =
      let
        packaged = {
          superpowers = pkgs.superpowers;
          cache-tax = pkgs.cache-tax;
          savvy-progress = pkgs.savvy-progress;
        };
        mods = inputs.self.lib.mods;
        clashes = builtins.attrNames (builtins.intersectAttrs packaged mods);
      in
      lib.throwIf (clashes != [ ])
        "claude-code: mods/ entries ${lib.concatStringsSep ", " clashes} clash with packaged Claude Code plugins of the same name; rename the mod directory"
        (packaged // mods);

    # Listed explicitly (not agentsDir) so the shared gitStrategy mandate can
    # be appended to the git-touching agents.
    agents = {
      aws-iam-debugger = ./agents/aws-iam-debugger.md;
      haiku-worker = ./agents/haiku-worker.md;
      git-commit-generator = builtins.readFile ./agents/git-commit-generator.md + "\n" + gitStrategy;
      pr-creator = builtins.readFile ./agents/pr-creator.md + "\n" + gitStrategy;
      # Escalation ladder. modelRouting is context-only and never reaches an
      # agent, so neither consultant inherits the trigger list that sent work
      # here — each carries its own, different escalation rule in its body.
      consult-opus = consultOpus;
      consult-top = consultTop;
    };

    # User-level ~/.claude/CLAUDE.md — concatenated user mandates, applied to
    # every session. Only gitStrategy is also appended to agents; modelRouting
    # and workStyle are context-only.
    context = builtins.concatStringsSep "\n" [ gitStrategy modelRouting workStyle ];

    mcpServers = {
      # Aggregator gateway hosting the heavy / situational servers (github, k8s,
      # terraform, obscura, context7) as lazy downstreams — see mcpGatewayConfig
      # in the let block. Only the gateway_* meta-tools enter Claude Code's
      # context; downstream tool names + instruction blocks do not. The model
      # discovers + calls downstream tools via gateway_search_tools /
      # gateway_invoke. `serve --stdio` makes the gateway itself a stdio server.
      mcp-gateway = {
        command = "${pkgs.master.mcp-gateway}/bin/mcp-gateway";
        args = [ "serve" "--stdio" "--config" "${mcpGatewayConfig}" ];
      };

      # NixOS/Home Manager options and package search — kept direct (first-class;
      # used constantly in this repo).
      nixos = {
        command = "${pkgs.mcp-nixos-preferred}/bin/mcp-nixos";
      };

      # Cavemem: persistent cross-session memory (search, timeline, get_observations)
      # (Off while cavememEnabled is false.)
    } // lib.optionalAttrs cavememEnabled {
      cavemem = {
        command = "${cavememPkg}/bin/cavemem";
        args = [ "mcp" ];
      };
    } // lib.optionalAttrs workMcp {
      # See workMcpLauncher above: no secret lives in this store path,
      # only logic that fetches one at invocation time.
      workMcp = {
        command = "${workMcpLauncher}";
      };
    };

    # LSP servers shared with Neovim via lspmux — both editors connect to the
    # same LSP instances through the lspmux daemon
    lspServers = builtins.mapAttrs (name: bin:
      (if name == "rust" then { command = lib.getExe rustLsp; } else mux bin)
      // { extensionToLanguage = extensionMappings.${name}; }
    ) serverBinaries;
  };

  # settings.json must be a REAL writable file, not a store symlink: Claude Code
  # writes user-scope runtime state back into this exact path (`/effort`,
  # `/model`, …) and an EROFS on the store symlink makes those commands fail:
  #   Failed to read raw settings from ~/.claude/settings.json: EROFS
  # So we keep `programs.claude-code.settings` above as the single declarative
  # source, suppress the home.file symlink it would produce, and materialise the
  # generated JSON ourselves in an activation script (below).
  home.file."${config.programs.claude-code.configDir}/settings.json".enable = lib.mkForce false;

  # Same entry `programs.claude-code.skills` would create, set directly: that
  # option asserts `lib.pathIsDirectory`, which builds allSkills during eval
  # (IFD), and linkFarm/symlinkJoin never substitute, so evaluating an aarch64
  # host from an x86 machine without binfmt fails.
  home.file."${config.programs.claude-code.configDir}/skills" = {
    source = allSkills;
    recursive = true;
  };

  # Merge the nix-generated settings over whatever is already on disk. Every key
  # nix declares wins outright — the key is *deleted* from the old file rather
  # than deep-merged, so a hook or env var removed from the nix config actually
  # disappears instead of lingering forever. Keys nix never mentions (effort,
  # model, anything Claude Code grows later) are carried across rebuilds.
  home.activation.claudeCodeSettings = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    claudeSettingsTarget="${config.programs.claude-code.configDir}/settings.json"

    # Not a plain regular file (e.g. the previous generation's store symlink, or
    # corrupt JSON) ⇒ no runtime state worth preserving.
    claudeSettingsOld=$(mktemp)
    if [ -f "$claudeSettingsTarget" ] && [ ! -L "$claudeSettingsTarget" ] \
      && ${pkgs.jq}/bin/jq -e . "$claudeSettingsTarget" >/dev/null 2>&1; then
      cp "$claudeSettingsTarget" "$claudeSettingsOld"
    else
      echo '{}' > "$claudeSettingsOld"
    fi

    claudeSettingsNew=$(mktemp)
    ${pkgs.jq}/bin/jq -s '
      .[0] as $old | .[1] as $new | ($new | keys) as $managed
      | ($old | with_entries(select(.key as $k | $managed | index($k) | not))) + $new
    ' "$claudeSettingsOld" \
      "${config.home.file."${config.programs.claude-code.configDir}/settings.json".source}" \
      > "$claudeSettingsNew"

    run mkdir -p "$(dirname "$claudeSettingsTarget")"
    run install -m 0644 "$claudeSettingsNew" "$claudeSettingsTarget"
    rm -f "$claudeSettingsOld" "$claudeSettingsNew"
  '';

}
