# ncro with the vulnerable crates in its Cargo.lock bumped; see pins/registry.json.
{ inputs, pkgs }:
let
  upstream = inputs.ncro.packages.${pkgs.stdenv.hostPlatform.system}.ncro;

  crate = name: version: checksum: ''
    name = "${name}"
    version = "${version}"
    source = "registry+https://github.com/rust-lang/crates.io-index"
    checksum = "${checksum}"
  '';

  bumps = [
    {
      from = crate "rustls-webpki" "0.103.15" "f3c3cf1d8b1e7d4927e2d154c3fcb02979afb9939629c62cd9048d4f07b60ac2";
      to = crate "rustls-webpki" "0.103.16" "4443b1b6d39d7c663139942cc4558262562d2c84123bb6282ef177009ca8b281";
    }
    {
      from = crate "webpki-root-certs" "1.0.7" "f31141ce3fc3e300ae89b78c0dd67f9708061d1d2eda54b8209346fd6be9a92c";
      to = crate "webpki-root-certs" "1.0.10" "58ec80e73fd8baf57bf0d9615554c75348bda990d6d5bbeab964dd068319fecb";
    }
    {
      from = crate "ctutils" "0.4.2" "7d5515a3834141de9eafb9717ad39eea8247b5674e6066c404e8c4b365d2a29e";
      to = crate "ctutils" "0.4.4" "12218662ccac37d9714f2191252553d67585b97df8c839cbe49e0bde278dc865";
    }
    # ctutils 0.4.4 needs it.
    {
      from = crate "cmov" "0.5.3" "3f88a43d011fc4a6876cb7344703e297c71dda42494fee094d5f7c76bf13f746";
      to = crate "cmov" "0.5.4" "0c9ea0ac24bc397ab3c98583a3c9ba74fa56b09a4449bbe172b9b1ddb016027a";
    }
  ];

  lock = builtins.replaceStrings (map (b: b.from) bumps) (map (b: b.to) bumps) (
    builtins.readFile "${inputs.ncro}/Cargo.lock"
  );
in
upstream.overrideAttrs (old: {
  # importCargoLock, not a vendor derivation: the CVE scan can only see crates this way.
  cargoDeps = pkgs.rustPlatform.importCargoLock { lockFileContents = lock; };
  postPatch = (old.postPatch or "") + ''
    cp ${pkgs.writeText "ncro-Cargo.lock" lock} Cargo.lock
  '';
  env = old.env // {
    # sqlx asks for the bundled SQLite; link nixpkgs' one on every platform.
    LIBSQLITE3_SYS_USE_PKG_CONFIG = "1";
  };
})
