{ lib
, rustPlatform
, makeWrapper
, bash
, coreutils
, gh
, git
, git-lfs
, gnugrep
, gnused
, jq
, openssh
, util-linux
, # Where merge-train-gate.sh, check-no-fixups.sh and verify-signed.sh live.
  scriptsSrc ? ../../home/skills/git/scripts
}:
let
  # What the train and its helper scripts call.
  runtime = [
    bash
    coreutils
    gh
    git
    # The user git config names a bare `git-lfs` filter with
    # filter.lfs.required, so checkouts of LFS paths fail without it.
    git-lfs
    gnugrep
    gnused
    jq
    openssh
    util-linux
  ];
in
rustPlatform.buildRustPackage {
  pname = "merge-train";
  version = "0.1.0";

  # target/ is local build output.
  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./Cargo.toml
      ./Cargo.lock
      ./src
    ];
  };

  cargoLock.lockFile = ./Cargo.lock;

  # Runs the crate's unit tests.
  doCheck = true;

  nativeBuildInputs = [ makeWrapper ];

  postInstall = ''
    # The binary calls its helper scripts from QUEUE_SCRIPT_DIR.
    mkdir -p $out/share/merge-train
    cp -r --no-preserve=mode ${scriptsSrc}/. $out/share/merge-train/
    rm -rf $out/share/merge-train/tests
    chmod +x $out/share/merge-train/*.sh
    patchShebangs $out/share/merge-train

    wrapProgram $out/bin/merge-train \
      --set-default QUEUE_SCRIPT_DIR $out/share/merge-train \
      --prefix PATH : ${lib.makeBinPath runtime}
  '';

  meta = {
    description = "Lands queue:ready PRs through one tested train PR";
    mainProgram = "merge-train";
  };
}
