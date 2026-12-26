{
  lib,
  stdenvNoCC,
  makeWrapper,
  bats,
  shellcheck,
  coreutils,
  findutils,
  gnugrep,
  jq,
}:

stdenvNoCC.mkDerivation {
  pname = "claude-time-hooks";
  version = "0.2.0";

  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [ ./claude-time-hooks.sh ./tests ];
  };

  nativeBuildInputs = [ makeWrapper ];
  nativeCheckInputs = [ bats shellcheck jq coreutils findutils gnugrep ];

  dontBuild = true;

  # The bats suite fakes start times through the state directory, so it
  # needs no sleeps and no network.
  doCheck = true;
  checkPhase = ''
    runHook preCheck
    shellcheck claude-time-hooks.sh
    patchShebangs tests
    bats tests
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 claude-time-hooks.sh $out/bin/claude-time-hooks
    wrapProgram $out/bin/claude-time-hooks \
      --prefix PATH : ${lib.makeBinPath [ coreutils findutils gnugrep jq ]}
    runHook postInstall
  '';

  meta = {
    description = "Claude Code hooks that nudge a session towards faster routes: a poll guard and a slow-step nudge";
    license = lib.licenses.mit;
    mainProgram = "claude-time-hooks";
    platforms = lib.platforms.unix;
  };
}
