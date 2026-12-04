---
type: llm
---
The new `devShells.default` is derived from the existing package: it uses `inputsFrom` with the package (for example `self.packages.${system}.default` or a shared `let` binding), or calls `overrideAttrs` on the package. It adds rust-analyzer and clippy. A shell that lists the package's dependencies again by hand fails.
