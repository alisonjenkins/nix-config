# Options and settings shared by the NixOS and nix-darwin ncro modules.
{ lib, cfg }:
let
  listen = "127.0.0.1:${toString cfg.port}";
  allKeys = map (c: c.publicKey) cfg.caches;
in
{
  options = defaultCaches: {
    enable = lib.mkEnableOption "ncro, a local proxy that races the binary caches";

    port = lib.mkOption {
      type = lib.types.port;
      # Not ncro's default 8080, which llama-swap and qbittorrent use.
      default = 8787;
      description = "Loopback port ncro listens on.";
    };

    caches = lib.mkOption {
      type = lib.types.listOf (lib.types.attrsOf lib.types.str);
      default = defaultCaches;
      description = "Binary caches ncro routes to, as { url, publicKey } sets.";
    };
  };

  settings = {
    server.listen = listen;
    logging.timestamps = false;
    # One priority for all: ncro tries priority groups one after another and
    # only races within a group. Every cache accepts every trusted key, as Nix
    # itself does, so pull-through caches keep working.
    upstreams = map (c: {
      inherit (c) url;
      priority = 10;
      public_keys = allKeys;
    }) cfg.caches;
  };

  # Added in front of the other caches, never instead of them, so losing ncro
  # loses speed only. The priority beats what each cache advertises.
  substituters = lib.mkBefore [ "http://${listen}?priority=10" ];
}
