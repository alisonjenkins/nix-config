# Tailscale (tailnet tail476348.ts.net) node addresses.
#
# Single source of truth for Tailscale IPs in this repo, exposed as
# `outputs.lib.tailnet` (flake-modules/lib.nix). A node keeps its addresses
# until it is logged out and re-added to the tailnet; if that happens, update
# the entry here (`tailscale status` lists them).
#
# Unlike a LAN address, a tailnet source address is bound to the node's
# WireGuard key: tailscaled only delivers packets on tailscale0 from the peer
# that owns that address. So a firewall rule that allows a node's tailnet IP
# on tailscale0 (and only there) allows that device, not whoever holds an IP.
#
# Fields: ipv4, ipv6, fqdn (derived).
{ lib }:
let
  domain = "tail476348.ts.net";
  rawNodes = {
    ali-desktop = { ipv4 = "100.127.142.30"; ipv6 = "fd7a:115c:a1e0::a336:8e1e"; };
    ali-framework-laptop = { ipv4 = "100.74.192.43"; ipv6 = "fd7a:115c:a1e0::2e34:c02b"; };
    ali-work-laptop = { ipv4 = "100.73.208.45"; ipv6 = "fd7a:115c:a1e0::f534:d02d"; };
    ali-mba = { ipv4 = "100.111.187.99"; ipv6 = "fd7a:115c:a1e0::2236:bb63"; };
    ali-mba-linux = { ipv4 = "100.76.41.60"; ipv6 = "fd7a:115c:a1e0::da36:293c"; };
    pixel-9-pro = { ipv4 = "100.96.228.56"; ipv6 = "fd7a:115c:a1e0::7b34:e438"; };
    download-server-1 = { ipv4 = "100.71.108.110"; ipv6 = "fd7a:115c:a1e0::134:6c6e"; };
    home-storage-server-1 = { ipv4 = "100.101.100.9"; ipv6 = "fd7a:115c:a1e0::6136:6409"; };
    home-kvm-hypervisor-1 = { ipv4 = "100.70.211.116"; ipv6 = "fd7a:115c:a1e0::3834:d374"; };
    home-k8s-master-1 = { ipv4 = "100.87.232.102"; ipv6 = "fd7a:115c:a1e0::6734:e866"; };
    pikvm = { ipv4 = "100.111.187.31"; ipv6 = "fd7a:115c:a1e0::3c34:bb1f"; };
    hetzner-k8s-master-1 = { ipv4 = "100.95.143.88"; ipv6 = "fd7a:115c:a1e0::436:8f59"; };
  };

  nodes = lib.mapAttrs (name: node: node // { fqdn = "${name}.${domain}"; }) rawNodes;

  # Tailscale hands out IPv4 from 100.64.0.0/10 and IPv6 from
  # fd7a:115c:a1e0::/48. A typo outside those ranges fails evaluation.
  inCgnat = ip:
    let o = map lib.toInt (lib.splitString "." ip);
    in lib.length o == 4 && lib.elemAt o 0 == 100
      && lib.elemAt o 1 >= 64 && lib.elemAt o 1 <= 127;
  pairs = field: lib.mapAttrsToList (name: n: { inherit name; addr = n.${field}; }) nodes;
  dups = field: lib.attrNames (lib.filterAttrs (_: ps: lib.length ps > 1)
    (lib.groupBy (p: p.addr) (pairs field)));
  errors =
    map (p: "${p.name}.ipv4 = ${p.addr} is outside 100.64.0.0/10")
      (lib.filter (p: !(inCgnat p.addr)) (pairs "ipv4"))
    ++ map (p: "${p.name}.ipv6 = ${p.addr} is outside fd7a:115c:a1e0::/48")
      (lib.filter (p: !(lib.hasPrefix "fd7a:115c:a1e0::" p.addr)) (pairs "ipv6"))
    ++ map (a: "duplicate ipv4 ${a}") (dups "ipv4")
    ++ map (a: "duplicate ipv6 ${a}") (dups "ipv6");

  tailnet = {
    inherit domain nodes;
    # Both addresses of each named node, for firewall source lists.
    addressesOf = names: lib.concatMap (name: with nodes.${name}; [ ipv4 ipv6 ]) names;
  };
in
if errors == [ ] then tailnet
else throw "lib/tailnet.nix:\n  ${lib.concatStringsSep "\n  " errors}"
