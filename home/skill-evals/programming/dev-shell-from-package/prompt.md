---
description: 'Adding a dev shell beside an existing package derives it from the package instead of repeating its inputs.'
max_turns: 4
allowed_tools: [Skill]
---
My `flake.nix` already builds my Rust CLI:

```nix
packages.default = pkgs.rustPlatform.buildRustPackage {
  pname = "mytool";
  version = "0.1.0";
  src = ./.;
  cargoLock.lockFile = ./Cargo.lock;
  nativeBuildInputs = [ pkgs.pkg-config ];
  buildInputs = [ pkgs.openssl pkgs.sqlite ];
};
```

Add a `devShells.default` that also has rust-analyzer and clippy. Reply with only the Nix for the new output in one code block.
