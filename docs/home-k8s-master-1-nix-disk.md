# home-k8s-master-1 /nix disk

home-k8s-master-1 (a VM on home-kvm-hypervisor-1) runs the GitHub Actions runner pods for nix-config and the other nix builder repos. They build through the VM's host nix-daemon, so every build output lands in `/nix/store`. Until this change `/nix` lived on the VM's root disk (vda), together with k3s, etcd, container images and the local-path PVs.

The daily build-desktops job in "Build and Cache Nix Flake" adds 60–75 GB to the store within 15–30 minutes. Root normally has only 75–100 GB free, so free space fell to about 15 GB, kubelet tainted the node with DiskPressure and evicted pods (CNPG databases, Loki, Prometheus, Jellyfin, the runners). It happened on every day from 2026-12-07 to 2026-12-12. nix cannot collect those paths while the build still holds them, and kubelet cannot see the writes because the host daemon makes them, not a pod.

Build scratch already moved to its own disk (vdb, `/var/lib/nix-builds`, see `docs/home-k8s-master-1-build-disk.md`). This change moves all of `/nix` to a third disk, so a build can fill only `/nix`, never root.

## Layout

| Guest disk | Host file | Size | Guest mount |
|---|---|---|---|
| vda | `/var/lib/libvirt/images/home-k8s-master-1.qcow2` | 290G | `/` |
| vdb (serial `nix-builds`) | `/var/lib/libvirt/images/home-k8s-master-1-nix-builds.qcow2` | 150G | `/var/lib/nix-builds` (build-dir) |
| vdc (serial `nix-store`) | `/var/lib/libvirt/images/home-k8s-master-1-nix-store.qcow2` | 300G sparse | `/nix` (ext4, label `nix`) |

`/nix` is mounted in the initrd (`neededForBoot`), because the system itself lives in the store. It is not `nofail`: without it the VM cannot boot. The boot loader is systemd-boot, which copies kernels and initrds to the ESP, so the boot itself never reads `/nix` on vda.

This is the layout this migration made. The disks have since been moved from these files to LVs on an NVMe, with the same guest mounts: see `docs/home-k8s-master-1-build-disk.md`. The paths and the rollback below are only for this older migration.

## Migration

The two config changes land in this order. Never deploy the home-k8s-master-1 change before step 5: a boot that mounts an empty `/nix` has no system to run.

1. **Merge and deploy the hypervisor PR.** It creates the sparse image and adds vdc to the master-1 domain. NixVirt may restart master-1 to apply the new definition (this happened with vdb on 2026-12-04). If it does not, attach the disk live instead of restarting:

   ```bash
   # on home-kvm-hypervisor-1
   sudo virsh domblklist home-k8s-master-1          # vdc listed? then skip the attach
   sudo virsh attach-disk home-k8s-master-1 \
     /var/lib/libvirt/images/home-k8s-master-1-nix-store.qcow2 vdc \
     --driver qemu --subdriver qcow2 --cache none --serial nix-store --live
   ```

2. **Format vdc and mount it somewhere temporary** (on master-1):

   ```bash
   ls -l /dev/disk/by-id/virtio-nix-store            # must point at the new 300G disk
   sudo mkfs.ext4 -L nix /dev/disk/by-id/virtio-nix-store
   sudo mkdir -p /mnt/newnix
   sudo mount -o noatime /dev/disk/by-label/nix /mnt/newnix
   ```

3. **First copy, live.** Copies most of the store while everything keeps running:

   ```bash
   sudo rsync -aHAX --numeric-ids --info=progress2 /nix/ /mnt/newnix/
   ```

4. **Merge the home-k8s-master-1 PR and install it for the next boot only**, so its closure is in the store before the final copy. Run from ali-desktop with deploy-rs `--boot` (or `nixos-rebuild boot --target-host`). Do not switch.

5. **Maintenance window** (k3s control plane goes down for a few minutes):

   ```bash
   # on master-1
   sudo systemctl stop k3s
   sudo systemctl stop nix-daemon.socket nix-daemon.service
   sudo rsync -aHAX --numeric-ids --delete /nix/ /mnt/newnix/
   sudo umount /mnt/newnix
   sudo systemctl reboot
   ```

6. **Check** after the reboot:

   ```bash
   findmnt /nix                         # /dev/vdc ext4
   df -h / /nix /var/lib/nix-builds
   systemctl --failed
   sudo k3s kubectl get nodes           # Ready, no disk-pressure taint
   nix-store --verify --check-contents  # optional, slow
   ```

7. **Remove the old copy from root.** It is hidden under the new mount, so reach it through a bind mount of `/`:

   ```bash
   sudo mkdir -p /mnt/rootfs
   sudo mount --bind / /mnt/rootfs
   ls /mnt/rootfs/nix                   # the old store, NOT the new disk
   findmnt /mnt/rootfs/nix              # must print nothing (not a mount)
   sudo rm -rf /mnt/rootfs/nix/store /mnt/rootfs/nix/var
   sudo umount /mnt/rootfs
   df -h /                              # about 35 GB more free
   sudo fstrim -v /                     # vda has discard=unmap: hands the freed blocks back to the hypervisor
   ```

   Keep the old copy until step 6 passes and the node has run a build. It is the rollback path: remove `fileSystems."/nix"` from the host config and reboot.

## Rollback

Before step 7: boot the previous generation from the systemd-boot menu (it has no `/nix` mount, so it uses the old store on root), or revert the home-k8s-master-1 change and redeploy.

After step 7 there is no copy on root. Rolling back then means copying `/nix` back from vdc first.
