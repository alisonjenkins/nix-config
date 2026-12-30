# Substituters and their signing keys, shared by the per-platform nix settings
# and the ncro proxy that fronts them.
{ lib }:
let
  cache = url: publicKey: { inherit url publicKey; };

  nixcache = cache "https://cache.nixcache.org" "nixcache.org-1:fd7sIL2BDxZa68s/IqZ8kvDsxsjt3SV4mQKdROuPoak=";
  nixos = cache "https://cache.nixos.org" "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY=";
  # Verified via https://app.cachix.org/api/v1/cache/jovian: a wrong key makes
  # every substitute from it get rejected silently.
  jovian = cache "https://jovian.cachix.org" "jovian.cachix.org-1:8Vq4Txku6VZIRhYrHYki3Ab9XHJRoWmdYqMqj4rB/Uc=";
  # Third-party daily builds of Jovian-NixOS `development` against
  # nixos-unstable, including the Valve kernel + Mesa fork. Saves ~30 min of
  # kernel compile per Steam Deck rebuild.
  hacker1024Jovian = cache "https://hacker1024-jovian.cachix.org" "hacker1024-jovian.cachix.org-1:YGV/5tSwGzqffiA1TuhqnWN8PWlJX6nwPo6ZTMcRHmg=";
  nixCommunity = cache "https://nix-community.cachix.org" "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs=";
  nixGaming = cache "https://nix-gaming.cachix.org" "nix-gaming.cachix.org-1:nbjlureqMbRAxR1gJ/f3hxemL9svXaZF/Ees8vCUUs4=";
  nixpkgsWayland = cache "https://nixpkgs-wayland.cachix.org" "nixpkgs-wayland.cachix.org-1:3lwxaILxMRkVhehr5StQprHdEo4IrE8sRho9R9HOLYA=";
  fenix = cache "https://fenix.cachix.org" "fenix.cachix.org-1:ecJhr+RdYEdcVgUkjruiYhjbBloIEGov7bos90cZi0Q=";
  lantian = cache "https://cache.lantian.pub/lantian" "lantian:WVGO7vsRMSEN+h7Lp7kv6SAmrkEXgUGbbXm7jMDjBuQ=";
  flox = cache "https://cache.flox.dev" "flox-cache-public-1:7F4OyH7ZCnFhcze3fJdfyXYLQw/aV7GEed86nQ7IsOs=";
  nixDarwin = cache "https://nix-darwin.cachix.org" "nix-darwin.cachix.org-1:n7gkud0jAyzI+nqLlfCq6tpMGpz3Q8L4wQsz14b2cDo=";
  devenv = cache "https://devenv.cachix.org" "devenv.cachix.org-1:w1cLUi8dv3hnoSPGAuibQv+f9TZLr6cv/Hm9XgU50cw=";
  deployRs = cache "https://deploy-rs.cachix.org" "deploy-rs.cachix.org-1:xfNobmiwF/vzvK1gpfediPwpdIP0rpDFikKp5dGG7NA=";
  crane = cache "https://crane.cachix.org" "crane.cachix.org-1:8Sw/sLmpKfTpXEd/ZEAxGHH2g6p5g+xOYnlz8+3nNQY=";
  numtide = cache "https://numtide.cachix.org" "numtide.cachix.org-1:2ps1kLBUWjxIneOy1Ik6cQjb41X0iXVXeHigGmycPPE=";
  herculesCi = cache "https://hercules-ci.cachix.org" "hercules-ci.cachix.org-1:ZZeDl9Va+xe9j+KqdzoBZMFJHVQ42Uu/c/1/KMC5Lw0=";
in
{
  linux =
    { cachyosKernel }:
    [ nixcache nixos jovian hacker1024Jovian nixCommunity nixGaming nixpkgsWayland fenix ]
    ++ lib.optional cachyosKernel lantian;

  darwin = [ nixcache nixos nixCommunity fenix flox nixDarwin devenv deployRs crane numtide herculesCi ];
}
