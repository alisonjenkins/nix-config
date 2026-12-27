{
  lib,
  stdenvNoCC,
  makeWrapper,
  blood-lang,
  git,
}:

stdenvNoCC.mkDerivation {
  pname = "worktree-tidy";
  version = "0.1.0";

  src = ./src;

  nativeBuildInputs = [
    blood-lang
    git
    makeWrapper
  ];

  # blood keeps its cache under HOME.
  configurePhase = ''
    export HOME=$TMPDIR
  '';

  buildPhase = ''
    runHook preBuild
    blood build --release -o worktree-tidy
    runHook postBuild
  '';

  doCheck = true;
  checkPhase = ''
    runHook preCheck
    blood check
    blood lint
    blood test
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall
    # The help text prints the executable's own file name, so keep it unmangled.
    install -Dm755 worktree-tidy $out/libexec/worktree-tidy
    makeWrapper $out/libexec/worktree-tidy $out/bin/worktree-tidy --prefix PATH : ${lib.makeBinPath [ git ]}
    runHook postInstall
  '';

  meta = {
    description = "Find and remove git worktrees and branches already integrated into the default branch";
    mainProgram = "worktree-tidy";
    inherit (blood-lang.meta) platforms;
  };
}
