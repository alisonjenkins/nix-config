# Insecure packages this flake accepts, by exact name-version so each
# exception lapses on the next bump. One list for every pkgs instance:
# the NixOS module (modules/desktop-base) and the standalone home-manager
# pkgs (flake-modules/hosts/home-only). Each entry needs a
# pins/registry.json record.
[
  # EOL vendored Electron 39.2.7; see pins/registry.json
  # keybase-gui-6.6.3-insecure.
  "keybase-gui-6.6.3"
  # Insecure only for private repos (unencrypted node-to-node traffic);
  # ali-desktop runs the rad CLI and a user node. See pins/registry.json
  # radicle-node-1.11.0-insecure and radicle-node-1.12.0-insecure.
  # Drop 1.11.0 once flake.lock ships 1.12.0.
  "radicle-node-1.11.0"
  "radicle-node-1.12.0"
]
