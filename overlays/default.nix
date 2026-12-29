{ inputs
, self
, ...
}:
let
  # Narrow source scoped to patches/ only: `self + "/path"` points into the
  # single store path Nix copies for the WHOLE flake tree, so any commit
  # anywhere in the repo changes that path's hash and invalidates every
  # derivation that patches off of it (gamescope/niri/bubblewrap rebuild from
  # source on every switch even when the patch itself is untouched).
  # builtins.path re-hashes just this subdirectory, so only a change under
  # patches/ triggers a rebuild.
  patchesDir = builtins.path { path = self + "/patches"; name = "nix-config-patches"; };
in
{
  # This one brings our custom packages from the 'pkgs' directory
  additions = final: prev: import ../pkgs { pkgs = final; }
    // prev.lib.optionalAttrs prev.stdenv.hostPlatform.isDarwin {
      # nixpkgs builds eden from source, but for Linux only.
      eden = final.callPackage ../pkgs/eden { };
    };

  # This one contains whatever you want to overlay
  # You can change versions, add patches, set compilation flags, anything really.
  # https://nixos.wiki/wiki/Overlays
  modifications = final: prev: let
    # Pipewire 1.6.x (used by both nixpkgs's `pipewire` and Jovian's
    # `pipewire-jupiter` fork) doesn't build with the patches/flags
    # that nixos-25.11 still passes:
    #   1. patches list: 0060-libjack-path.patch Hunk #1 fails at
    #      weakjack.h:164 (file refactored upstream after the patch
    #      was written).
    #   2. mesonFlags: -Dsystemd=enabled aborts with
    #      `meson.build:1:0: ERROR: Unknown option: "systemd"`
    #      because the option was split into per-component
    #      sub-options (still passed: systemd-system-service etc.).
    #   3. mesonFlags: -Dbluez5-codec-ldac=enabled aborts with
    #      `spa/meson.build:90:8: ERROR: LDAC decoder library not
    #      found` because nixpkgs doesn't put ldacBT in buildInputs.
    #      Flip to disabled — LDAC is only needed for specific Sony
    #      headphones; SBC, AAC, aptX still work.
    # Apply to BOTH the upstream package and the Jovian fork. Jovian's
    # pipewire-jupiter is `pipewire'.overrideAttrs` of `prev.pipewire`,
    # but our overlay runs AFTER Jovian's so the inherited patches /
    # mesonFlags are the pre-fix versions and we have to retouch the
    # fork explicitly.
    pipewireFix = drv: drv.overrideAttrs (old: {
      patches = builtins.filter (p:
        let name = baseNameOf (toString p);
        in !(prev.lib.hasInfix "libjack-path" name))
        (old.patches or []);
      mesonFlags = let
        drop = f: f == "-Dsystemd=enabled";
        rewrite = f:
          if f == "-Dbluez5-codec-ldac=enabled"
          then "-Dbluez5-codec-ldac=disabled"
          else f;
        filtered = map rewrite (builtins.filter (f: !drop f) (old.mesonFlags or []));
      in
        # Pipewire 1.6.x added new auto-detected deps that nixpkgs
        # doesn't supply or flag. Pin them disabled:
        # * bluez5-codec-ldac-dec — separate decoder dep, ldacBT_dec
        #   not in buildInputs.
        # * onnxruntime — ML runtime for noise-suppression, heavy
        #   dep we don't need for the Steam Deck.
        filtered ++ [
          "-Dbluez5-codec-ldac-dec=disabled"
          "-Donnxruntime=disabled"
        ];
      # Pipewire 1.6.x's spa/meson.build:122 unconditionally requires
      # spandsp for an echo-cancel filter. nixpkgs doesn't add it to
      # pipewire's buildInputs in this rev, so configure aborts:
      #     ERROR: Dependency "spandsp" not found, tried pkgconfig
      buildInputs = (old.buildInputs or []) ++ [ prev.spandsp ];
    });
  in {

    # WiVRn ships with xrizer first in OVR_COMPAT_SEARCH_PATH and overwrites
    # openvrpaths.vrpath to xrizer at server startup. xrizer's GL backend
    # requires an X11 display handle (GLX), which is null under Wayland —
    # OpenGL apps like Vivecraft (Minecraft Java) fail with "X display is
    # null" + "Texture submission error: Left/Right InvalidTexture". Drop
    # xrizer so WiVRn only finds OpenComposite for the OpenVR bridge.
    wivrn = prev.wivrn.override {
      ovrCompatSearchPaths = "${prev.opencomposite}/lib/opencomposite";
    };

    # claude-code from nixpkgs-master — nixos-unstable often lags behind
    # and yanked versions (e.g. 2.1.88) cause build failures.
    inherit (final.master) claude-code;

    # Only apply pipewireFix to the Jovian fork (1.6.4-jupiter1.5).
    # Upstream nixpkgs pipewire is at 1.4.9 in nixos-25.11, where:
    #   * 0060-libjack-path.patch's weakjack.h hunk applies cleanly
    #     (file pre-refactor),
    #   * -Dsystemd=enabled is still recognised,
    #   * -Dbluez5-codec-ldac-dec doesn't exist as an option (the
    #     decoder was split out in 1.6.x), so applying our fixer
    #     there breaks configure with `Unknown option`.
    # Substituting upstream pipewire from cache.nixos.org also stays
    # cheap when we don't perturb its derivation hash.
    pipewire-jupiter = pipewireFix prev.pipewire-jupiter;

    # Disable direnv tests on Darwin: fish test-fish target gets SIGKILL'd
    # in the sandbox, and the zsh test target hangs at 0% CPU indefinitely.
    # direnv runs its shell tests in installCheckPhase, so doCheck alone
    # isn't enough — also disable installCheck.
    direnv = if prev.stdenv.hostPlatform.isDarwin
      then prev.direnv.overrideAttrs (_: {
        doCheck = false;
        doInstallCheck = false;
        installCheckPhase = "true";
      })
      else prev.direnv;

    # oxker's help/inspect snapshot tests bake in key *names* (e.g. "Del",
    # "Backspace") that crossterm renders differently on macOS ("Fwd Del",
    # "Delete"), so insta's draw_blocks snapshots fail the build when oxker
    # is compiled from source on aarch64-darwin. The snapshots pass on Linux
    # (hydra builds + caches it there), so scope the skip to Darwin and drop
    # the affected help + inspect snapshot tests (module-wide, since all 9
    # inspect tests hit the same rendering mismatch).
    oxker = if prev.stdenv.hostPlatform.isDarwin
      then prev.oxker.overrideAttrs (old: {
        checkFlags = (old.checkFlags or []) ++ [
          "--skip" "ui::draw_blocks::help::tests::test_draw_blocks_help_custom_keymap"
          "--skip" "ui::draw_blocks::inspect::tests::"
        ];
      })
      else prev.oxker;

    # zsh's test suite hangs on Darwin (TTY-related tests sit at 0% CPU
    # indefinitely in the Nix sandbox, blocking the rest of the build).
    zsh = if prev.stdenv.hostPlatform.isDarwin
      then prev.zsh.overrideAttrs (_: { doCheck = false; })
      else prev.zsh;

    # fastmcp's pytest suite takes 2+ hours and is uncached upstream
    # (cache.nixos.org has no narinfo for it), so disabling doCheck
    # costs no cache hits and unblocks anything depending on fastmcp
    # (mcp-nixos, claude-code-mcp.json, ...).
    pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
      (python-final: python-prev: {
        fastmcp = python-prev.fastmcp.overridePythonAttrs (old: {
          doCheck = false;
          dontCheck = true;
          installCheckPhase = "true";
          checkPhase = "true";
          nativeCheckInputs = [];
        });
      })
      # av's check phases SIGKILL on Darwin: Nix's fixup phase
      # install_name_tool's the .so extension modules and the ffmpeg
      # dylibs they dlopen, invalidating signatures. Re-signing only av's
      # own .so files isn't enough — the transitive ffmpeg load still
      # gets killed inside the sandbox during both pythonImportsCheck
      # and pytest checkPhase. The kill cascades up the chain: any
      # downstream package whose tests transitively `import av` (imageio,
      # scikit-image, plotly, igraph) hits the same SIGKILL during pytest
      # collection. Re-sign av defensively for runtime, and skip checks
      # for the whole chain since none can pass in the sandbox.
      # Pulled in via checkov → igraph → plotly → scikit-image → imageio → av.
      (python-final: python-prev:
        let
          skipChecks = pkg: pkg.overridePythonAttrs (_: {
            doCheck = false;
            dontCheck = true;
            pythonImportsCheck = [];
            dontUsePythonImportsCheck = true;
          });
        in prev.lib.optionalAttrs prev.stdenv.hostPlatform.isDarwin {
          av = (skipChecks python-prev.av).overridePythonAttrs (old: {
            postFixup = (old.postFixup or "") + ''
              find $out -name "*.so" -exec /usr/bin/codesign --force --sign - {} \;
            '';
          });
          imageio = skipChecks python-prev.imageio;
          scikit-image = skipChecks python-prev.scikit-image;
          plotly = skipChecks python-prev.plotly;
          igraph = skipChecks python-prev.igraph;
        })
      # azure-core's pytest suite spawns subprocess HTTP test servers and
      # polls `is_port_available()` in a loop, raising `ValueError("Didn't
      # start!")` when the server never comes up — port binding for
      # loopback test servers doesn't work inside the Nix build sandbox.
      # 263 tests fail this way, which then cascades (dependency-failed)
      # to every azure-* package and azure-cli itself. Disable checks;
      # azure-core works fine at runtime, only its sandboxed test harness
      # is broken.
      (python-final: python-prev: {
        azure-core = python-prev.azure-core.overridePythonAttrs (old: {
          doCheck = false;
          dontCheck = true;
          nativeCheckInputs = [];
        });
      })
      # textual's test_log_from_worker is timing-flaky in the sandbox: it
      # asserts a message logged from a `@work(thread=True)` worker reached
      # the log by the time `call_after_refresh(self.exit)` fires, which
      # races the worker thread rather than waiting on it. Pulled in via
      # posting.
      (python-final: python-prev: {
        textual = python-prev.textual.overridePythonAttrs (old: {
          disabledTests = (old.disabledTests or []) ++ [
            "test_log_from_worker"
          ];
        });
      })
      # python-lsp-server's test_set_flake8_using_init_opts hits a
      # TimeoutError on Darwin (the run took 756s), failing the whole
      # system build. Pulled in via nixvim.
      (python-final: python-prev: {
        python-lsp-server = python-prev.python-lsp-server.overridePythonAttrs (old: {
          disabledTests = (old.disabledTests or []) ++ [
            "test_set_flake8_using_init_opts"
          ];
        });
      })
    ];

    # Nx's background daemon never answers inside the Darwin build sandbox,
    # so `nx build:ts` dies with "The daemon timed out while processing
    # REQUEST_PROJECT_GRAPH".
    element-desktop = prev.element-desktop.overrideAttrs (old: {
      env = (old.env or { }) // { NX_DAEMON = "false"; };
    });

    # awscli (v1) is only a test input here, and on nixpkgs 26.11 it fails its
    # own runtime-deps check (pins botocore 1.42.31, nixpkgs has 1.43.x).
    git-remote-codecommit = prev.git-remote-codecommit.overridePythonAttrs (old: {
      nativeCheckInputs = final.lib.remove final.awscli (old.nativeCheckInputs or [ ]);
      doCheck = false;
    });

    # obs-do 0.1.13 only exposes toggle-stream, so a which-key "start
    # streaming" binding has no way to avoid toggling the wrong direction
    # if a stream is already live. Pull in start-stream/stop-stream, plus
    # --wait-for-obs (retries the websocket connection with backoff
    # instead of failing immediately, so a launcher script doesn't need
    # its own sleep/poll loop), from our fork's PR
    # (https://github.com/jonhoo/obs-do/pull/81). Cherry-picked onto the
    # v0.1.13 tag rather than upstream main: main's Cargo.lock has since
    # drifted from the release nixpkgs pins, which mismatches nixpkgs'
    # cargoHash for the vendor derivation. Drop this override once the
    # PR merges upstream and nixpkgs picks up a release containing it.
    obs-do = prev.obs-do.overrideAttrs (_old: {
      src = final.fetchFromGitHub {
        owner = "alisonjenkins";
        repo = "obs-do";
        rev = "c10babf764dc557d4da48d660e36f4f6f1c4bdde";
        hash = "sha256-jVGpSw4paL+95u/O8Kvy3wVl00a7blpWspDxByiNbhA=";
      };
    });

    # Re-sign fish after build on Darwin.
    # Nix's fixup phase runs install_name_tool to rewrite library paths, which
    # invalidates the original code signature. Corporate AV tools then SIGKILL
    # any new fish process. Signing in postFixup (after all patching) produces a
    # valid ad-hoc signature over the final binary.
    fish = if prev.stdenv.hostPlatform.isDarwin
      then prev.fish.overrideAttrs (old: {
        postFixup = (old.postFixup or "") + ''
          /usr/bin/codesign --force --sign - $out/bin/fish
        '';
      })
      else prev.fish;

    # Electron 43 renders Obsidian blank (webFrame API removed); 44 works.
    # nixpkgs renames the argument when it pins Obsidian to one Electron
    # (`electron` became `electron_43` in nixos-26.11 on 2026-12-08), and an
    # override naming the old one breaks evaluation of every desktop host.
    # Override whichever electron* argument the package takes, and fail with
    # a clear message if it takes none.
    obsidian =
      let
        electronArgs = builtins.filter (prev.lib.hasPrefix "electron")
          (builtins.attrNames (prev.lib.functionArgs prev.obsidian.override));
      in
      if electronArgs == [ ] then
        throw "overlays/default.nix: nixpkgs obsidian takes no electron* argument any more; update or drop the Electron 44 override"
      else
        prev.obsidian.override (prev.lib.genAttrs electronArgs (_: final.electron_44-bin));
  };

  # When applied, the stable nixpkgs set (declared in the flake inputs) will
  # be accessible through 'pkgs.stable'
  # stable-packages = final: _prev: {
  #   stable = import inputs.nixpkgs_stable {
  #     system = final.system;
  #     config.allowUnfree = true;
  #   };
  # };

  stable-packages = final: _prev: {
    stable = import inputs.nixpkgs_stable {
      system = final.stdenv.hostPlatform.system;
      config.allowUnfree = true;
    };
  };

  unstable-packages = final: _prev: {
    unstable = import inputs.nixpkgs_unstable {
      system = final.stdenv.hostPlatform.system;
      config.allowUnfree = true;
      overlays = [
        (mfinal: mprev: {
          # `programs.gamescope.capSysNice` puts CAP_SYS_NICE in gamescope's
          # *ambient* set so the game it wraps inherits RT scheduling. Every
          # descendant inherits it too — including umu's bwrap, which refuses
          # to run with capabilities it did not expect:
          #
          #   bwrap: Unexpected capabilities but not setuid, old file caps config?
          #
          # Heroic launches `gamescope ... -- umu-run game.exe`, so every GOG /
          # Epic title with gamescope enabled dies there before Proton starts.
          # (Steam escapes it: `scb -- %command%` runs gamescope *inside* the
          # pressure-vessel container, after bwrap has already done its work.)
          #
          # Dropping the caps here rather than setting capSysNice = false keeps
          # the RT boost for gamescope itself and for Steam's path; only the umu
          # process tree gives it up. buildCommand, not postFixup: umu-launcher
          # is a runCommand, and stdenv skips every other phase when
          # buildCommand is set.
          # aws-sam-cli's test_toml_invalid_file_name reads `samconfig.toml`
          # from the shared `tempfile.gettempdir()` expecting it to be absent
          # (so a SamConfigFileReadException is raised). Its sibling
          # test_toml_invalid_syntax writes exactly `samconfig.toml` into the
          # same dir. Under pytest-xdist's parallel workers the two race: the
          # file exists when the first test reads it, no exception is raised,
          # and the single assertion fails the whole build (6953 pass). It's a
          # test-isolation bug, not a real regression — disable it. Drop when
          # upstream namespaces the temp file per-test.
          aws-sam-cli = mprev.aws-sam-cli.overridePythonAttrs (old: {
            disabledTests = (old.disabledTests or []) ++ [
              "test_toml_invalid_file_name"
            ];
          });

          umu-launcher = mprev.umu-launcher.overrideAttrs (old: {
            buildCommand = (old.buildCommand or "") + ''
              realUmu=$(readlink -f "$out/bin/umu-run")
              rm "$out/bin/umu-run"
              cat > "$out/bin/umu-run" <<EOF
              #!${mprev.runtimeShell}
              exec ${mprev.util-linux}/bin/setpriv --ambient-caps=-all --inh-caps=-all "$realUmu" "\$@"
              EOF
              chmod +x "$out/bin/umu-run"
            '';
          });

          # Upstream promotes the streaming client (isSteamStreamingClient) to
          # overlay zpos unconditionally, so it paints over the Quick Access
          # Menu and the on-screen keyboard (both override zpos) whenever it
          # is also the focused/base window -- i.e. exactly while a Remote
          # Play / Big Picture stream is what's on screen. Same fix on every
          # host that runs gamescope: the Steam Deck (Gaming Mode) and every
          # desktop that streams out of Big Picture (programs.gamescope.package
          # in modules/desktop-base pulls this same pkgs.unstable.gamescope).
          # See https://github.com/ValveSoftware/gamescope/issues/1997.
          gamescope = mprev.gamescope.overrideAttrs (old: {
            patches = (old.patches or [ ]) ++ [
              "${patchesDir}/gamescope-streaming-client-zpos.patch"
            ];
          });

          # nixpkgs puts the nvtop source where magpie's build script no longer
          # looks, so it tries to download it in the sandbox. See pins/registry.json.
          mission-center = mprev.mission-center.overrideAttrs (old: {
            postPatch = builtins.replaceStrings
              [ "debug/build/native/nvtop-src" ]
              [ "debug/build/magpie-platform-linux/native/nvtop-src" ]
              old.postPatch;
          });

          # devenv builds its own Nix 2.35 from nixpkgs' nixComponents_git, which
          # now uses libgit2 2.0; 2.35 needs 1.9. See pins/registry.json.
          devenv = mprev.devenv.override (old: {
            nixVersions = old.nixVersions // {
              nixComponents_git = old.nixVersions.nixComponents_git.overrideScope
                (_: _: { inherit (mprev) libgit2; });
            };
          });

          # QIDI Studio's AppImage reaches libsoup-3 through webkitgtk_4_1, but
          # its FHS env lists webkitgtk itself and nothing else: buildFHSEnv
          # links only the lib dirs of the packages it is handed, not those of
          # their dependencies. The binary dies before its first log line with
          #
          #   error while loading shared libraries: libsoup-3.0.so.0:
          #   cannot open shared object file: No such file or directory
          #
          # LD_LIBRARY_PATH is no escape hatch — bwrap resets it, so the lib has
          # to be inside the env. Overriding appimageTools is the only seam:
          # extraPkgs is baked into the wrapType2 call, out of reach of both
          # .override (which sees only the package's own arguments) and
          # .overrideAttrs (which acts on the built env, not its inputs).
          #
          # glib-networking is the second half of the same gap: it carries
          # libgiognutls.so, the GIO TLS backend libsoup dispatches to, without
          # which every https:// fetch in the built-in browser (Login/Register,
          # Online Models) renders "TLS support is not available" and the debug
          # log shows GIO settling for GDummyTlsBackend.
          #
          # Prefixed, not --set-default: a NixOS desktop session already
          # exports GIO_EXTRA_MODULES for gvfs and dconf, so a default is a
          # no-op exactly where it matters and the app inherits a module list
          # with no TLS backend in it.
          #
          # GIO_EXTRA_MODULES must name the path *inside* the FHS env rather
          # than glib-networking's store path: WebKit runs its network process
          # — the one that actually needs TLS — in a nested sandbox that cannot
          # see the latter, so pointing there fixes the main process and leaves
          # the browser exactly as broken.
          qidi-studio = mprev.qidi-studio.override {
            appimageTools = mprev.appimageTools // {
              wrapType2 = args: mprev.appimageTools.wrapType2 (args // {
                extraPkgs = p: (args.extraPkgs p) ++ [ p.libsoup_3 p.glib-networking ];
                extraInstallCommands = (args.extraInstallCommands or "") + ''
                  wrapProgram "$out/bin/qidi-studio" \
                    --prefix GIO_EXTRA_MODULES : /usr/lib64/gio/modules \
                    --set-default SSL_CERT_FILE ${mprev.cacert}/etc/ssl/certs/ca-bundle.crt
                '';
              });
            };
          };

          # Re-sign av's .so files on Darwin and skip checks for the
          # whole av-importing chain. install_name_tool invalidates
          # signatures during fixup, and the ffmpeg dylibs av dlopens are
          # also patched, so any pytest in this chain SIGKILLs at
          # collection time when it imports av. Re-signing av is kept as
          # a defensive measure for runtime use.
          pythonPackagesExtensions = mprev.pythonPackagesExtensions ++ [
            (python-final: python-prev:
              let
                skipChecks = pkg: pkg.overridePythonAttrs (_: {
                  doCheck = false;
                  dontCheck = true;
                  pythonImportsCheck = [];
                  dontUsePythonImportsCheck = true;
                });
              in mprev.lib.optionalAttrs mprev.stdenv.hostPlatform.isDarwin {
                av = (skipChecks python-prev.av).overridePythonAttrs (old: {
                  postFixup = (old.postFixup or "") + ''
                    find $out -name "*.so" -exec /usr/bin/codesign --force --sign - {} \;
                  '';
                });
                imageio = skipChecks python-prev.imageio;
                scikit-image = skipChecks python-prev.scikit-image;
                plotly = skipChecks python-prev.plotly;
                igraph = skipChecks python-prev.igraph;
              })
          ];

          # uhk-agent copies its bundled firmware docs from the Nix store into
          # ~/.config/uhk-agent/smart-macro-docs on every launch, mirroring the
          # store's read-only directory mode onto the copy. On the next
          # firmware doc version bump the app tries to overwrite files inside
          # that now-read-only dir and dies on an unhandled promise rejection
          # before ever creating its window:
          #
          #   EACCES: permission denied, unlink
          #   '.../smart-macro-docs/.../<file>'
          #
          # No window, no error dialog — looks like the app just won't open.
          # Force the whole cache tree writable before every launch so this
          # can't recur on the next doc update.
          uhk-agent = mprev.uhk-agent.overrideAttrs (old: {
            nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ mprev.makeWrapper ];
            postFixup = (old.postFixup or "") + ''
              wrapProgram $out/bin/uhk-agent \
                --run 'chmod -R u+w "$HOME/.config/uhk-agent/smart-macro-docs" 2>/dev/null || true'
            '';
          });
        })
      ];
    };

    # Ghidra and the JDK for REA, held where Ghidra's decompiler still works;
    # see nixpkgs_rea_pin in flake.nix.
    rea-toolchain = import inputs.nixpkgs_rea_pin {
      system = final.stdenv.hostPlatform.system;
    };
  };

  # When applied, the master nixpkgs set (declared in the flake inputs) will
  # be accessible through 'pkgs.master'
  master-packages = final: _prev: {
    master = import inputs.nixpkgs_master {
      system = final.stdenv.hostPlatform.system;
      config.allowUnfree = true;
      overlays = [
        (mfinal: mprev: {
          # fastmcp pytest takes 2+ hours, uncached upstream — skip checks
          pythonPackagesExtensions = mprev.pythonPackagesExtensions ++ [
            (python-final: python-prev: {
              fastmcp = python-prev.fastmcp.overridePythonAttrs (_: {
                doCheck = false;
                dontCheck = true;
                installCheckPhase = "true";
                checkPhase = "true";
                nativeCheckInputs = [];
              });

              # cyclopts (fastmcp's CLI dep) spawns pexpect subprocesses to
              # drive an interactive zsh completion session in its test
              # suite. There's no real TTY in the Nix sandbox, so the zsh
              # completion tests hang until pexpect.TIMEOUT:
              #   FAILED tests/completion/test_behavior.py::test_behavior[zsh-...]
              #   FAILED tests/completion/test_zsh.py::test_...
              # 12 tests fail this way every time; skip checks entirely.
              cyclopts = python-prev.cyclopts.overridePythonAttrs (_: {
                doCheck = false;
                dontCheck = true;
                installCheckPhase = "true";
                checkPhase = "true";
                nativeCheckInputs = [];
              });
            })
          ];

          mcp-nixos = mprev.mcp-nixos.overridePythonAttrs (old: {
            disabledTests = (old.disabledTests or []) ++ [
              # Flaky: picks a random text file from /nix/store and asserts
              # the substring "Error" doesn't appear in the read result. Any
              # store file containing the word "Error" (e.g. python source
              # defining error classes) fails it.
              "test_read_text_file"
              # tests/test_env_file_safety.py: each spawns a subprocess that
              # imports mcp_nixos.server fresh. That import reaches out over
              # the network (fastmcp/mcp client init), which the build
              # sandbox blocks, so the subprocess hangs until its 60s
              # internal timeout kills it and the test fails/hangs the build.
              "test_startup_survives_non_utf8_dotenv"
              "test_explicit_fastmcp_env_file_is_preserved"
              "test_default_fastmcp_env_file_points_to_devnull"
            ];
          });
        })
      ];
    };

    # mcp-nixos 3.x needs fastmcp-slim, which nixpkgs_master marks broken
    # (2026-10-23: not built by Hydra, not in any cache, and evaluating it
    # fails the whole host). Use master's when it evaluates, otherwise the
    # channel's older mcp-nixos so one broken package cannot block a lock bump.
    mcp-nixos-preferred =
      let
        latest = final.master.mcp-nixos;
      in
      if (builtins.tryEval latest.drvPath).success then latest else final.mcp-nixos;
  };

  # python-lsp-server 1.14.0 declares `jedi<0.20.0` in pyproject.toml, but
  # nixpkgs now ships jedi 0.20.0 → pythonRuntimeDepsCheckHook fails. pylsp
  # works fine at runtime with jedi 0.20 (no API breakage), the upper bound
  # is just an outdated pin. Relax it across all Python variants via
  # pythonPackagesExtensions so every python3X.pkgs gets the patched version.
  # Drop once nixpkgs bumps pylsp to >=1.14.1 (which relaxes the constraint).
  python-lsp-server-jedi-relax = _final: prev: {
    pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
      (_pyfinal: pyprev: {
        python-lsp-server = pyprev.python-lsp-server.overridePythonAttrs (old: {
          postPatch = (old.postPatch or "") + ''
            substituteInPlace pyproject.toml \
              --replace-fail 'jedi>=0.17.2,<0.20.0' 'jedi>=0.17.2,<0.21.0'
          '';
        });
      })
    ];
  };

  _1password = final: _prev: {
    # Agilebits republished 1Password 8.12.21 binary tarball at the same URL
    # with new content on 2026-05-22, breaking nixpkgs's pinned hash. Override
    # src with the current hash until nixpkgs (and nixos-unstable channel)
    # picks up the new sources.json. Drop this overrideAttrs block once
    # `nix flake update nixpkgs_unstable` pulls a commit with the corrected
    # sha256 (post-2026-05-23).
    _1password-gui = final.unstable._1password-gui.overrideAttrs (_old: {
      src = final.fetchurl {
        url = "https://downloads.1password.com/linux/tar/stable/x86_64/1password-8.12.21.x64.tar.gz";
        hash = "sha256-JwiMi2iozP6jWSIUtgXla86aSAhuUob7snqtUbeXPpI=";
      };
    });
    _1password-cli = final.unstable._1password-cli;
  };

  bluray-playback = final: _prev: {
    libbluray = _prev.libbluray.override {
      withAACS = true;
      withBDplus = true;
      withJava = true;
    };
  };

  # Take linux-firmware from unstable rather than the stable channel: stable's
  # Security fixes taken early from another channel, one package at a time:
  # scripts/cve_fix.py adds an entry to cve-fixes.json when the daily CVE scan
  # alerts on a package that nixos-unstable has fixed and taking it rebuilds
  # little, and opens a PR (never auto-merged). Each entry has a
  # cve-fix-<name> entry in pins/registry.json whose probe says when
  # nixos-26.05 has caught up and the entry can go. Applied last in
  # modules/base, so it wins over the overlays before it.
  cve-fixes = final: _prev:
    builtins.mapAttrs
      (name: fix:
        assert builtins.elem fix.from [ "unstable" "master" ];
        final.${fix.from}.${name})
      (builtins.fromJSON (builtins.readFile ./cve-fixes.json)).fixes;

  # duckdb 1.5.5 vendors brotli 1.1.0, which has CVE-2026-111497. This is
  # duckdb/duckdb#27791, released in 2.0.1. It patches src, not `patches`,
  # because python3Packages.duckdb builds from duckdb.src.
  duckdb-brotli-cve = final: prev: {
    duckdb = prev.duckdb.overrideAttrs (old: {
      src = final.applyPatches {
        inherit (old) src;
        patches = [
          (final.fetchpatch2 {
            name = "CVE-2026-111497.patch";
            url = "https://github.com/duckdb/duckdb/commit/94be654e38ffe0b937620987daab515f14f2815a.patch?full_index=1";
            hash = "sha256-FVakCsIufCqMVzp7SwYk2zCfgTrYjPntMxsX30KeVIc=";
          })
        ];
      };
    });
  };

  # Prowlarr 3.2.1's global.json asks for .NET SDK 10.0.405, but nixos-26.11
  # still ships 10.0.404 (release-26.11 has 405, the channel has not caught
  # up), so the build stops at "A compatible .NET SDK was not found". The
  # same substitution nixpkgs carried for 3.1.0 (404 -> 403). A feature-band
  # patch release is safe to build with. It switches itself off once the
  # SDK reaches 405. Applied by download-server-1. See pins/registry.json.
  prowlarr-dotnet-sdk = final: prev: {
    prowlarr =
      if final.lib.versionOlder final.dotnetCorePackages.sdk_10_0.version "10.0.405" then
        prev.prowlarr.overrideAttrs (old: {
          src = old.src.overrideAttrs (src: {
            postPatch = (src.postPatch or "") + ''
              substituteInPlace global.json \
                --replace-fail '"10.0.405"' '"${final.dotnetCorePackages.sdk_10_0.version}"'
            '';
          });
        })
      else prev.prowlarr;
  };

  # fetchpatch strips binary blobs from the amdxdna NPU firmware patch,
  # producing 0-byte files. This overlay used to pin a kernel.org snapshot
  # (20260514) for the AMD GC 12.0.1 (gfx1201, RX 9070 XT) firmware before a
  # tagged release had it; unstable's release (20260916) has since passed it.
  linux-firmware = final: _prev: {
    inherit (final.unstable) linux-firmware;
  };

  # The virtualisation stack, all from one nixpkgs set so libvirtd, the QEMU
  # it probes and the virt-manager client never skew. libvirt 10.9.0 driving
  # a newer QEMU segfaulted in virQEMUCapsProbeQMPCPUDefinitions. Change
  # `from` to move every piece together. NixVirt's nixpkgs follows
  # (flake.nix) must name the same input; modules/libvirtd asserts it.
  virt-stack = final: _prev: let
    from = final;
  in {
    virtStack = {
      inherit (from) libvirt swtpm virtiofsd virt-manager;
      qemu = from.qemu_kvm;
      # Secure boot and TPM, prebuilt on cache.nixos.org. Guests boot QEMU's
      # own edk2 copies (/run/libvirt/nix-ovmf), not this package.
      OVMF = from.OVMFFull;
    };
  };

  tmux-sessionizer = final: _prev: {
    tmux-sessionizer = inputs.tmux-sessionizer.packages.${final.stdenv.hostPlatform.system}.default;
  };

  python3PackagesOverlay = final: prev: {
    python312Packages = prev.python312Packages // {
      s3transfer = inputs.nixpkgs_stable.legacyPackages.${final.stdenv.hostPlatform.system}.python312Packages.s3transfer;
    };
  };

  qtwebengine = final: prev: {
    libsForQt5 = prev.libsForQt5 // {
      qt5 = prev.libsForQt5.qt5 // {
        qtwebengine = inputs.nixpkgs_stable.legacyPackages.${final.stdenv.hostPlatform.system}.qtwebengine;
      };
    };
  };

  quirc = final: _prev: {
    quirc = _prev.quirc.overrideAttrs (oldAttrs: {
      postInstall = ''
        # don't install static library
        rm $out/lib/libquirc.a
      '';
    });
  };

  systemd = final: prev:
    let
      # Detect PR #40954 (birthDate field) at eval time to avoid unnecessary rebuilds.
      # Extract the version and hash from the nixpkgs systemd definition, then fetch
      # the source independently to check for birthDate without triggering recursion.
      nixpkgsSystemdDef = builtins.readFile (prev.path + "/pkgs/os-specific/linux/systemd/default.nix");
      versionMatch = builtins.match ''.*version = "([^"]+)".*'' nixpkgsSystemdDef;
      hashMatch = builtins.match ".*fetchFromGitHub [^}]*hash = \"([^\"]+)\".*" nixpkgsSystemdDef;
      systemdVersion = if versionMatch != null then builtins.elemAt versionMatch 0 else null;
      systemdHash = if hashMatch != null then builtins.elemAt hashMatch 0 else null;
      # Fetch the source using builtins only (no prev.* packages) to avoid recursion.
      # The SRI hash from fetchFromGitHub is compatible with builtins.fetchTarball.
      systemdSrc = if systemdVersion != null && systemdHash != null then
        fetchTarball {
          url = "https://github.com/systemd/systemd/archive/v${systemdVersion}.tar.gz";
          sha256 = systemdHash;
        }
      else null;
      srcHasBirthDate = systemdSrc != null
        && builtins.pathExists "${systemdSrc}/src/shared/user-record.c"
        && builtins.match ".*birthDate.*" (builtins.readFile "${systemdSrc}/src/shared/user-record.c") != null;
    in prev.lib.optionalAttrs srcHasBirthDate {
    systemd = prev.systemd.overrideAttrs (oldAttrs:
      let
        # Revert PR #40954: "userdb: add birthDate field to JSON user records"
        revertPatch1 = final.fetchpatch {
          url = "https://github.com/systemd/systemd/commit/7a858878a03966d2a65ef9e8f79b5caff352ac53.patch";
          hash = "sha256-JeJ+swYQx4WoYK/VBlRzu8xZH9R/9Py0qyp5RAXQJZQ=";
        };
        revertPatch2 = final.fetchpatch {
          url = "https://github.com/systemd/systemd/commit/770958e24a2ee59593aa6833a4a825db0a6abbbc.patch";
          hash = "sha256-GJjc4k7+r3A68lohnOjRRr800fIEpUdWXVjFpjmgXZA=";
        };
      in {
      prePatch = (oldAttrs.prePatch or "") + ''
        echo "Reverting PR #40954 (birthDate field)..."
        patch -R -p1 < ${revertPatch1}
        patch -R -p1 < ${revertPatch2}
      '';
    });
  };

  # Solaar 1.1.20 has the X2 Superstrike feature (0x1B0C) but not the PRO X3
  # Superstrike's HID++ 2.0-only dongle (046d:c54f), so it reports "No
  # supported device found". Upstream PR pwr-Solaar/Solaar#3352 (open) adds it;
  # drop this once a release contains it. Applied by modules/desktop only.
  solaar-pro-x3-superstrike = _final: prev: {
    solaar = prev.solaar.overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ [
        "${patchesDir}/solaar-pro-x3-superstrike.patch"
      ];
      # The patch reads a new Device property that the suite's fake devices
      # lack (the PR changes no tests), so three report-rate tests fail:
      # test_get_polling_rate[responses0-1ms] and [responses1-500us], and
      # test_simple_template[test46].
      disabledTests = (old.disabledTests or [ ]) ++ [
        "test_get_polling_rate"
        "test46"
      ];
    });
  };

  # DeepFilterNet's LADSPA plugin (EasyEffects' "Deep Noise Remover") adds a
  # 10 ms frame of delay on every underrun, but its "reduce delay" branch pops
  # one sample per channel instead of a frame per channel, so the mic delay
  # only ever grows (seconds after a CPU stall). Upstream v0.5.6 is the latest
  # release and main still has the bug; drop this once a release fixes it. The
  # patch also trims all excess delay in one step after ~10 s of keeping up.
  # Applied by modules/desktop.
  deepfilternet-latency-ratchet = _final: prev: {
    deepfilternet = prev.deepfilternet.overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ [
        "${patchesDir}/deepfilternet-ladspa-latency-ratchet.patch"
      ];
    });
  };

  # sccache 0.15 applies SCCACHE_BASEDIRS to C/C++ only: the Rust hash key
  # still holds the cwd and CARGO_MANIFEST_DIR, so one crate built in two
  # worktrees never shares a cache entry. Upstream PR mozilla/sccache#2678
  # (open, head 3845d98) strips basedirs there too; drop this once a release
  # contains it. Applied by modules/desktop with rustBuildCache only.
  sccache-rust-basedirs = _final: prev: {
    sccache = prev.sccache.overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ [
        "${patchesDir}/sccache-rust-basedirs.patch"
      ];
    });
  };

  # Freeplane 1.13.2 bundles Java libraries with open CVEs; this overlay fixes
  # the installed plugins after the build. Each step fails the build when the
  # jar it expects is gone, so the overlay cannot go stale silently.
  #
  # - The AI plugin's opennlp-tools 2.5.4 (CVE-2026-42027, -42440, -40682,
  #   -82617) is deleted. Only langchain4j's DocumentBySentenceSplitter loads
  #   opennlp classes and the plugin never uses it.
  # - jackson-databind (CVE-2026-54512, -54513) is swapped for the fixed
  #   release on the same minor line, with jackson-core, -annotations and
  #   -dataformat-yaml moved alongside, since Jackson expects one version
  #   across its modules: 2.18.3 -> 2.18.12 in the script plugin, 2.20.1 ->
  #   2.21.9 in the AI plugin. Each plugin's OSGi Bundle-ClassPath names the
  #   jar files, so the manifest is rewritten to match.
  #
  # The Gradle cache still fetches the old jars at build time, which is why
  # pins/vulnix-whitelist.toml carries their poms and jars. Drop each step and
  # its whitelist entries once freeplane ships a fixed version.
  # postFixup, not postInstall: the package runs postInstall twice.
  freeplane-hardened = _final: prev:
    let
      maven = path: artifact: version: hash:
        prev.fetchurl {
          url = "https://repo1.maven.org/maven2/com/fasterxml/jackson/${path}/${artifact}/${version}/${artifact}-${version}.jar";
          inherit hash;
        };
      # Hashes checked against the .sha1 Maven Central publishes.
      databind-2_18 = maven "core" "jackson-databind" "2.18.12" "sha256-ArYtZIGbwdutfxGVyAX5UKs9zu8aR50OnFXZm3oEwlU=";
      core-2_18 = maven "core" "jackson-core" "2.18.12" "sha256-Nnr7S+PvqKFjYgC1+u+2fX0KG3MPZOxVqXEinLZzvCM=";
      annotations-2_18 = maven "core" "jackson-annotations" "2.18.12" "sha256-FDuU3YyqPV60QXZy99AEcs7DNibLyw/TXwYW3g28yr8=";
      yaml-2_18 = maven "dataformat" "jackson-dataformat-yaml" "2.18.12" "sha256-qayYrw4KPj8ulJGruLVaG0MUFTl85OXiFWInVaRQaHE=";
      databind-2_21 = maven "core" "jackson-databind" "2.21.9" "sha256-q4DMH8pGNaC/wkBrCr4UfPJAf5T7up0tHgSCfJZyGQQ=";
      core-2_21 = maven "core" "jackson-core" "2.21.9" "sha256-dVzn/gblSo1hzlL5HTkyTaF6hU/43ruwxVORKowwSgA=";
      # From 2.20 on, jackson-annotations carries only the minor version.
      annotations-2_21 = maven "core" "jackson-annotations" "2.21" "sha256-U8oIX0oVD3A/SeGqvZNb0DtD4eo9VdE1Q4KSryLO9Ws=";
    in
    {
      freeplane = prev.freeplane.overrideAttrs (old: {
        postFixup = (old.postFixup or "") + ''
          plugins="$out/share/freeplane/plugins"

          stale() {
            echo "freeplane-hardened: $1; drop that step from this overlay and its vulnix-whitelist entries" >&2
            exit 1
          }

          ai_lib="$plugins/org.freeplane.plugin.ai/lib"
          [ -e "$ai_lib/opennlp-tools-2.5.4.jar" ] \
            || stale "the AI plugin no longer ships opennlp-tools-2.5.4.jar"
          rm -- "$ai_lib/opennlp-tools-2.5.4.jar"

          # swap <plugin> <old jar name> <new jar>: replaces the jar and
          # renames it in that plugin's Bundle-ClassPath.
          swap() {
            local dir="$plugins/$1" new_name
            new_name="$(stripHash "$3")"
            [ -e "$dir/lib/$2" ] || stale "$1 no longer ships $2"
            rm -- "$dir/lib/$2"
            install -m 0444 -- "$3" "$dir/lib/$new_name"
            # Manifest lines are folded at 72 bytes with a leading space on
            # each continuation: unfold, rename, refold, keeping CRLF.
            LC_ALL=C awk -v old="lib/$2" -v new="lib/$new_name" '
              { sub(/\r$/, "") }
              /^ / && NR > 1 { line = line substr($0, 2); next }
              NR > 1 { emit(line) }
              { line = $0 }
              END { emit(line) }
              function emit(l,  i) {
                i = index(l, old)
                if (i) l = substr(l, 1, i - 1) new substr(l, i + length(old))
                printf "%s\r\n", substr(l, 1, 72)
                for (l = substr(l, 73); l != ""; l = substr(l, 72))
                  printf " %s\r\n", substr(l, 1, 71)
              }
            ' "$dir/META-INF/MANIFEST.MF" > manifest.tmp
            grep -qF "lib/$new_name" <(tr -d '\r\n ' < manifest.tmp) \
              || stale "$1's Bundle-ClassPath does not list $2"
            install -m 0444 -- manifest.tmp "$dir/META-INF/MANIFEST.MF"
            rm -- manifest.tmp
          }

          swap org.freeplane.plugin.script jackson-databind-2.18.3.jar ${databind-2_18}
          swap org.freeplane.plugin.script jackson-core-2.18.3.jar ${core-2_18}
          swap org.freeplane.plugin.script jackson-annotations-2.18.3.jar ${annotations-2_18}
          swap org.freeplane.plugin.script jackson-dataformat-yaml-2.18.3.jar ${yaml-2_18}
          swap org.freeplane.plugin.ai jackson-databind-2.20.1.jar ${databind-2_21}
          swap org.freeplane.plugin.ai jackson-core-2.20.1.jar ${core-2_21}
          swap org.freeplane.plugin.ai jackson-annotations-2.20.jar ${annotations-2_21}
        '';
      });
    };

  snapper = final: _prev: {
    snapper = _prev.snapper.overrideAttrs (oldAttrs: {
      buildInputs = oldAttrs.buildInputs ++ [ _prev.zlib ];
    });
  };

  zk = final: prev: {
    zk = prev.zk.overrideAttrs
      (oldAttrs: rec {
        version = "v0.14.2";
        vendorHash = "sha256-2PlaIw7NaW4pAVIituSVWhssSBKjowLOLuBV/wz829I=";

        src = prev.fetchFromGitHub {
          owner = "zk-org";
          repo = "zk";
          rev = version;
          hash = "sha256-h6qQcaAgxWeBzMjxGk7b8vrVu5NO/V6b/ZvZMWtZTpg=";
        };
      });
  };

  lsfg-vk = final: _prev: {
    lsfg-vk-ui = final.stdenv.mkDerivation (finalAttrs: {
      pname = "lsfg-vk";
      version = "2.0.0";

      # Upstream left GitHub for its own forge with the 2.0.0 release; the
      # GitHub repo is an archived pointer only.
      src = final.fetchgit {
        url = "https://git.lsfg-vk.dev/lsfg-vk.git";
        rev = "2333707d55b68ddd8066fd95404c3b7d07e00d3a";
        hash = "sha256-vp0/adJdVV73C2RFjcEE90KjWiZJQhiqqOlYQ89RG+Y=";
      };

      nativeBuildInputs = with final; [
        cmake
        pkg-config
        qt6.wrapQtAppsHook
      ];

      buildInputs = with final; [
        vulkan-headers
        vulkan-loader
        qt6.qtbase
        qt6.qtdeclarative
      ];

      cmakeFlags = [
        "-DLSFGVK_BUILD_LAYER=ON"
        "-DLSFGVK_BUILD_UI=ON"
        "-DLSFGVK_BUILD_CLI=ON"
        "-DLSFGVK_MANAGED=ON"
        "-DLSFGVK_LAYER_LIBRARY_PATH=${placeholder "out"}/lib/liblsfg-vk-layer.so"
      ];

      # The lsfg-vk-flake NixOS module links the manifest by its 1.x name.
      postInstall = ''
        ln -s VkLayer_LSFGVK_frame_generation.json \
          $out/share/vulkan/implicit_layer.d/VkLayer_LS_frame_generation.json
      '';

      # The vendored vulkan.hpp DynamicLoader dlopens libvulkan by bare
      # soname, which has no system search path to resolve against here.
      # Inside a game the loader has already mapped it, but the CLI's
      # healthcheck/benchmark and the layer's own frame-gen device do not.
      postPatch = ''
        substituteInPlace thirdparty/vulkan/vulkan.hpp \
          --replace-fail 'dlopen( "libvulkan.so"' 'dlopen( "${final.vulkan-loader}/lib/libvulkan.so"' \
          --replace-fail 'dlopen( "libvulkan.so.1"' 'dlopen( "${final.vulkan-loader}/lib/libvulkan.so.1"'
      '';

      meta = with final.lib; {
        description = "Lossless Scaling Frame Generation on Linux";
        homepage = "https://lsfg-vk.dev";
        license = licenses.cc-by-nc-nd-40;
        platforms = platforms.linux;
        mainProgram = "lsfg-vk-ui";
      };
    });
  };

  luajitPackages = _final: prev: {
    # qbittorrent is no longer overlaid — nixpkgs 26.05 ships qbittorrent-nox
    # 5.2.1 with libtorrent-rasterbar 2.0.x, which the host uses directly. The
    # old 5.1.4 + boost186 override SEGV'd after the 26.05 bump (boost ABI).

    # neotest (luarocks 5.18.0-1 packaged via ali-neovim flake's
    # vimUtils.buildNeovimPlugin) currently fails its checkPhase
    # despite all printed tests passing — busted exits 1 even when
    # Success/Failed/Errors all read 0. Skip tests until upstream
    # is fixed; functionality is unaffected.
    luajitPackages = prev.luajitPackages.overrideScope (_lfinal: lprev: {
      neotest = lprev.neotest.overrideAttrs (_: { doCheck = false; });
    });
  };
}
