# home-k8s-master-1 build disk

home-k8s-master-1 is a VM on home-kvm-hypervisor-1. Its GitHub Actions runner pods build through the VM's host nix-daemon, so sandbox build trees used to land in `/nix/var/nix/builds` on the single root disk. That disk also holds k3s, etcd, container images and local-path PVs. A burst of Rust builds could use about 50 GB in 10 minutes, kubelet hit DiskPressure and evicted runners and CNPG databases (2026-11-29, and daily around 11:30 UTC on 25 to 27 Nov).

The fix is a dedicated 2 TB NVMe in the hypervisor, used for nix build scratch first and for CSI cache volumes later.

Until the NVMe is fitted, vdb is an interim 150G sparse qcow2 on the hypervisor root (`/var/lib/libvirt/images/home-k8s-master-1-nix-builds.qcow2`). The guest side (mount, `build-dir`, mount check) is the same for both, so switching only changes the hypervisor.

## Layout

```
home-kvm-hypervisor-1
  NVMe (2 TB)
    GPT partition, PARTLABEL k8s-master-1-data
      LUKS2 -> /dev/mapper/k8s_master_1_data_crypt   (crypttab, keyfile /etc/luks/k8s-master-1-data.key)
        LVM VG k8s_master_1_data
          LV nix-builds (400G)  -> master-1 vdb, serial nix-builds
          free space            -> reserved for a CSI LV (OpenEBS LVM LocalPV), not set up yet

home-k8s-master-1
  /dev/disk/by-id/virtio-nix-builds (ext4, no partition table)
    mounted at /var/lib/nix-builds (nofail)
      build/  <- nix.settings.build-dir
```

- **Encryption:** LUKS on the host, with the key on the host's own encrypted root. It opens after the normal remote unlock (`docs/homelab-luks-unlock.md`) with no extra prompt. The key is not in git or sops.
- **Why host-side LVM:** each guest disk is its own LV, so each can grow on its own (`lvextend`, then `virsh blockresize`, then `resize2fs` in the guest). The host's LVM does not scan LVs (`scan_lvs = 0`, the default), so a guest VG inside a later CSI LV is never activated on the host.
- **Failure behaviour:** the host crypttab entry is `nofail`, so a dead drive does not stop the hypervisor booting. Only the master-1 domain then fails to start, because its vdb source is missing. In the guest the mount is also `nofail`. If it is missing, nix falls back to building on `/`, and `nix-builds-mount-check.service` fails so `systemctl --failed` shows it.

## Install steps

Do these in order. Deploying the config before the disk is set up would leave master-1 unable to start.

1. Shut down the VMs and the hypervisor, fit the drive, boot, and do the usual remote LUKS unlock.
2. On home-kvm-hypervisor-1, find the new drive. Check that it is the new 2 TB drive and not a boot disk or the old Samsung 960 PRO:

   ```bash
   lsblk -o NAME,SIZE,MODEL,SERIAL
   ls -l /dev/disk/by-id/ | grep nvme
   DISK=/dev/disk/by-id/nvme-<model>_<serial>   # the new drive
   ```

3. Partition it, make the keyfile, and format LUKS:

   ```bash
   sudo sgdisk --zap-all "$DISK"
   sudo sgdisk -n1:0:0 -t1:8309 -c1:k8s-master-1-data "$DISK"
   sudo install -d -m 0700 /etc/luks
   sudo dd if=/dev/urandom of=/etc/luks/k8s-master-1-data.key bs=64 count=1
   sudo chmod 0400 /etc/luks/k8s-master-1-data.key
   sudo udevadm settle
   sudo cryptsetup luksFormat --type luks2 --sector-size 4096 \
     --key-file /etc/luks/k8s-master-1-data.key /dev/disk/by-partlabel/k8s-master-1-data
   sudo cryptsetup open --allow-discards --key-file /etc/luks/k8s-master-1-data.key \
     /dev/disk/by-partlabel/k8s-master-1-data k8s_master_1_data_crypt
   ```

   Optional: also add a passphrase from your password manager as a recovery key, with `sudo cryptsetup luksAddKey --key-file /etc/luks/k8s-master-1-data.key /dev/disk/by-partlabel/k8s-master-1-data`.

4. Make the VG and the builds LV. The mkfs is optional, because the guest's `autoFormat` makes the ext4 on first boot, but doing it here lets you check the LV before the VM uses it:

   ```bash
   sudo pvcreate /dev/mapper/k8s_master_1_data_crypt
   sudo vgcreate k8s_master_1_data /dev/mapper/k8s_master_1_data_crypt
   sudo lvcreate -L 400G -n nix-builds k8s_master_1_data
   sudo mkfs.ext4 -L nix-builds /dev/k8s_master_1_data/nix-builds
   ```

5. Deploy home-kvm-hypervisor-1. This installs the crypttab entry and adds vdb to the master-1 domain. Then start master-1, or restart it if the deploy left it running: `virsh shutdown home-k8s-master-1`, then `virsh start home-k8s-master-1`. Check that the domain has the disk with `virsh domblklist home-k8s-master-1`.
6. Deploy home-k8s-master-1, then check:

   ```bash
   findmnt /var/lib/nix-builds
   systemctl status nix-builds-mount-check
   nix config show build-dir        # /var/lib/nix-builds/build
   ```

7. Delete the interim image on the hypervisor once master-1 runs on the LV: `sudo rm /var/lib/libvirt/images/home-k8s-master-1-nix-builds.qcow2`. Its contents are throwaway build scratch.
8. Reboot the hypervisor once while you are there, to check that the disk opens on its own after the remote unlock.

## Growing the builds LV

```bash
# hypervisor
sudo lvextend -L +200G k8s_master_1_data/nix-builds
virsh blockresize home-k8s-master-1 vdb <new size>G
# master-1
sudo resize2fs /dev/disk/by-id/virtio-nix-builds
```
