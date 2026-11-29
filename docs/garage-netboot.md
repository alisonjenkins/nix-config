# Garage netboot nodes

Old PCs in the garage boot over the network, run NixOS entirely from RAM and
join home-cluster-1 as k3s agents. They have no disk state, so any of them
can be powered off at any time and comes back identical.

| Piece | Where |
| --- | --- |
| Node image (x86_64) | `flake-modules/hosts/garage-node-x86_64`, `modules/netboot-node` |
| PXE server | `modules/netboot-server`, enabled on `home-k8s-master-1` |
| Cilium device name | `garage0` in home-cluster's `helmreleases/cilium.yaml` |

## How a boot works

1. The machine's firmware PXE ROM sends a DHCP request. The UDM hands out
   the address as usual. Pixiecore on master-1 runs in proxyDHCP mode and
   answers only the PXE part, so nothing changes on the router.
2. Pixiecore chainloads iPXE, which fetches the kernel and initrd (about
   670 MB, the whole closure as a squashfs) over HTTP on port 8079.
3. iPXE fills in `garage.bootmac=${mac}`. Pixiecore adds
   `garage.k3s-token=<token>`, read from
   `/var/lib/garage-netboot/k3s-token` on master-1.
4. On the node, `garage-identity.service` runs before udev names the NICs.
   It sets the hostname to `garage-<mac>`, renames the boot NIC to
   `garage0` and writes the token to `/run/garage/k3s-token`.
5. k3s joins as an agent with the label `home.alison-jenkins.com/pool=garage`
   and the taint `workload=garage:NoSchedule`. Only workloads that tolerate
   the taint land there.

## First boot

1. Deploy master-1 and merge the home-cluster change that adds `garage0`
   to Cilium's devices.
2. On master-1, create a short-lived join token and start the server:

   ```sh
   sudo k3s token create --ttl 2h --description garage-netboot \
     | sudo tee /var/lib/garage-netboot/k3s-token >/dev/null
   sudo systemctl restart garage-netboot-server
   ```

   The service stays stopped while the token file is missing.
3. In the machine's firmware, enable network (PXE) boot first in the boot
   order. Legacy BIOS and UEFI both work. The disk can stay in, since
   nothing reads it.
4. Power it on and watch `kubectl get nodes -w` for `garage-<mac>`.
   SSH works as root with the primary key, at the address the UDM gave it.

## Security notes

- `/proc/cmdline` is readable by every process on the node, pods
  included. That is why the token must be a TTL'd bootstrap token and
  never the server token in `secrets/home-k8s-master-1`. Once a node has
  joined, it uses its own kubelet credentials and no longer needs it.
- While the token is valid, any machine on the LAN that PXE boots gets it.
  Keep the TTL short and create a new one when you boot a machine. The
  Rust machine controller (the next step) will mint a token for each
  machine it wakes, through Pixiecore's API mode.

## Limits

- Everything is in RAM: about 0.7 GB for the image, plus container images
  and emptyDir volumes. Machines with less than 4 GB are not worth adding.
- Firmware ships only for common NICs (`firmwareDirs` in
  `modules/netboot-node`: Realtek, Broadcom bnx2/bnx2x, Tigon). Intel
  e1000e/igb need none. Add a path there if a NIC comes up without a link.
- No NFS client: NFS volumes stay on the disk-backed nodes.
- The netboot image is in master-1's closure, so master-1's store grows by
  about 1.4 GB.
