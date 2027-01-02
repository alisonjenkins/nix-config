# home-k8s-master-1 disks on the NVMe

home-k8s-master-1 is a VM on home-kvm-hypervisor-1. All three of its disks are LVs on one Samsung 9100 PRO 2 TB NVMe in the hypervisor.

They used to be qcow2 files on the hypervisor's root, a RAID1 pair of Crucial P3 Plus drives. On 2026-12-28 those drives reported 89% and 77% of their rated life used. In a 16-minute sample after a boot, master-1's root disk made about 89% of the writes to each of them. Moving the VM takes that load off.

**Do not merge or deploy the hypervisor change before step 5 of the move.** NixVirt hard-stops a running VM when its definition changes. If the LVs do not hold the data yet, master-1 is killed and stays down.

## Layout

```
home-kvm-hypervisor-1
  Samsung 9100 PRO 2 TB, by-id nvme-Samsung_SSD_9100_PRO_2TB_S7YFNJ0L222462A
    GPT partition, PARTLABEL k8s-master-1-data
      LUKS2 -> /dev/mapper/k8s_master_1_data_crypt   (crypttab, keyfile /etc/luks/k8s-master-1-data.key)
        LVM VG k8s_master_1_data
          LV root        290G  -> vda                     guest /boot and / (LVM inside the guest)
          LV nix-builds  400G  -> vdb, serial nix-builds  guest /var/lib/nix-builds (build-dir)
          LV nix-store   600G  -> vdc, serial nix-store   guest /nix
          free space           -> growth, or a CSI LV later
```

- **One drive, no mirror.** The old files sat on a RAID1 pair. If this NVMe dies, master-1 and everything on its local-path volumes goes with it.
- **Encryption:** LUKS on the host. The keyfile sits on the host's own root, so the disk opens after the normal remote unlock (`docs/homelab-luks-unlock.md`) with no extra prompt. The key is not in git or sops. A recovery passphrase and a header backup are kept off the host, because the keyfile lives on the worn drives.
- **512-byte LUKS sectors:** the guest disks were created with 512-byte sectors, and the guest's partition table and filesystems expect them. LUKS with 4096-byte sectors would change what the guest sees.
- **LVM on the host:** each guest disk can grow on its own, and all of them can move to another drive while the VM runs (see "Moving to another drive"). The host's LVM does not scan LVs (`scan_lvs = 0`, the default), so it never activates the guest's own VG.
- **If the drive is missing:** the crypttab entry is `nofail`, so the hypervisor still boots. `nixvirt.service` waits for the three LVs until the device timeout, then starts the VMs anyway. master-1 is last in the list, so only master-1 stays down.

## The move

This section is a record of the move, made when `/nix` was still 300G. It was grown to 600G on 2027-01-02. To repeat these steps with the old 300G image, first set `nix-store.size` back to `300G` in `k8s-master-1-data-disk.nix`: the copy in step 4 needs equal sizes.

master-1, and the cluster with it, is down from step 3 until step 6. Everything before step 3 runs while it is up. Run the commands on home-kvm-hypervisor-1 unless a step says otherwise.

### 1. Prepare

1. Deploy home-kvm-hypervisor-1 from `main` first. The later deploy then changes only the disks, and the generation before it is a clean one to roll back to.
   If `main` has moved, merge it into this branch first. Then deploy that same `main` commit. Otherwise step 5 would put older packages back.
2. On ali-desktop, build what deploy-rs activates from this branch and copy it over, so the downtime does not include a build:

   ```bash
   nix build --no-link .#deploy.nodes.home-kvm-hypervisor-1.profiles.system.path
   nix copy --to ssh-ng://home-kvm-hypervisor-1.lan .#deploy.nodes.home-kvm-hypervisor-1.profiles.system.path
   ```

3. On the hypervisor, compare the running system with the copied one. Take the second path from `nix eval --raw` of the attribute above. Expect no package changes:

   ```bash
   nix store diff-closures /run/current-system <copied path>
   ```

4. Check that only master-1's VM definition changes. The other VMs must keep the same definition, or the deploy hard-stops them too, and that includes the storage server.
5. Check that no CI job is running on master-1's runners.

6. On the hypervisor, note the generation to roll back to, and protect it from garbage collection:

   ```bash
   readlink /nix/var/nix/profiles/system     # system-<number>-link
   sudo nix-store --realise "$(readlink -f /nix/var/nix/profiles/system)" --add-root /nix/var/nix/gcroots/pre-nvme
   ```

### 2. Set up the drive

The layout is in `flake-modules/hosts/home-kvm-hypervisor-1/k8s-master-1-data-disk.nix`, as a disko config for this one drive. It is separate from the host's own disko config, which covers the boot drives.

1. **This claims the whole Samsung 9100 PRO.** Check that it is the right drive and that it is empty. The first command must show 1.8T, `Samsung SSD 9100 PRO 2TB`, serial `S7YFNJ0L222462A`, and no partitions. The second must print nothing:

   ```bash
   lsblk -o NAME,SIZE,MODEL,SERIAL,FSTYPE,MOUNTPOINTS /dev/disk/by-id/nvme-Samsung_SSD_9100_PRO_2TB_S7YFNJ0L222462A
   sudo wipefs --no-act /dev/disk/by-id/nvme-Samsung_SSD_9100_PRO_2TB_S7YFNJ0L222462A
   ```

2. On ali-desktop, send the formatter's build instructions over. The hypervisor refuses unsigned packages, so it fetches or builds the formatter itself. The first command prints a `.drv` path for the last one, which prints the formatter's path:

   ```bash
   nix path-info --derivation .#format-k8s-master-1-data
   nix copy --derivation --to ssh-ng://home-kvm-hypervisor-1.lan .#format-k8s-master-1-data
   ssh home-kvm-hypervisor-1.lan nix-store -r <printed .drv path>
   ```

3. On the hypervisor, run it. It makes the keyfile, the partition, LUKS, the VG, the three LVs and the filesystem for build scratch:

   ```bash
   sudo <printed path>/bin/format-k8s-master-1-data
   ```

   It refuses a drive that holds anything else, and it never replaces a key. If it stops half way, run it again: it only creates what is missing.

   One case needs a hand. If it stopped before it made the partition, the drive has an empty partition table and the next run says "is not empty". Check that `lsblk` shows no partitions on the drive and that `wipefs` lists only `gpt` and `PMBR`. Then clear the table and run the formatter again:

   ```bash
   sudo wipefs --all /dev/disk/by-id/nvme-Samsung_SSD_9100_PRO_2TB_S7YFNJ0L222462A
   ```

4. Add a recovery passphrase from the password manager:

   ```bash
   sudo cryptsetup luksAddKey --key-file /etc/luks/k8s-master-1-data.key /dev/disk/by-partlabel/k8s-master-1-data
   ```

5. Back up the header, copy the file off the host to somewhere private, then delete it here. Anyone with the header and a key can open the disk:

   ```bash
   sudo cryptsetup luksHeaderBackup /dev/disk/by-partlabel/k8s-master-1-data --header-backup-file /root/k8s-master-1-data.luks-header
   ```

6. The two copied LVs must match the old images exactly. This must print 311385128960 and 322122547200:

   ```bash
   sudo blockdev --getsize64 /dev/k8s_master_1_data/root /dev/k8s_master_1_data/nix-store
   ```

7. Close the drive and open it again, as a boot would. All three LVs must come back without a `vgchange -ay`:

   ```bash
   sudo vgchange -an k8s_master_1_data
   sudo cryptsetup close k8s_master_1_data_crypt
   sudo cryptsetup open --allow-discards --perf-no_read_workqueue --perf-no_write_workqueue --key-file /etc/luks/k8s-master-1-data.key /dev/disk/by-partlabel/k8s-master-1-data k8s_master_1_data_crypt
   sudo udevadm settle
   ls -l /dev/k8s_master_1_data/
   ```

`nix build .#k8s-master-1-data-disk` tests the formatter, growing an LV and unlocking at boot in a throwaway VM.

### 3. Shut master-1 down

```bash
sudo virsh shutdown home-k8s-master-1
sudo virsh domstate home-k8s-master-1     # repeat until it says "shut off"
```

Do not use `virsh destroy`. It is a power cut, and it would copy a dirty filesystem.

### 4. Copy

Build scratch (vdb) is throwaway, so only vda and vdc are copied.

`scripts/copy-disk-image.sh` copies in 4 GiB chunks and compares each one. If it stops part way, run the same command again: it skips the chunks that already match. It refuses to run while master-1 is on.

On ali-desktop, put the script on the hypervisor:

```bash
scp scripts/copy-disk-image.sh ali@192.168.1.10:/tmp/
```

On the hypervisor, start both copies as services, so that a dropped SSH session does not stop them:

```bash
sudo install -m 0755 /tmp/copy-disk-image.sh /root/copy-disk-image.sh
sudo systemd-run --collect --unit=copy-m1-root --setenv=PATH=/run/current-system/sw/bin /root/copy-disk-image.sh home-k8s-master-1 /var/lib/libvirt/images/home-k8s-master-1.qcow2 /dev/k8s_master_1_data/root
sudo systemd-run --collect --unit=copy-m1-nix-store --setenv=PATH=/run/current-system/sw/bin /root/copy-disk-image.sh home-k8s-master-1 /var/lib/libvirt/images/home-k8s-master-1-nix-store.qcow2 /dev/k8s_master_1_data/nix-store
```

Follow them until both say `DONE`. An `ERROR` line says what stopped a copy:

```bash
sudo journalctl -f -u copy-m1-root -u copy-m1-nix-store
```

After a hypervisor reboot, open the drive again (step 2, item 7) and shut master-1 down again (step 3) before you re-run the copies.

Compare the whole disks. Both must say `Images are identical.`:

```bash
sudo qemu-img compare -p -T none -f qcow2 -F raw /var/lib/libvirt/images/home-k8s-master-1.qcow2 /dev/k8s_master_1_data/root
sudo qemu-img compare -p -T none -f qcow2 -F raw /var/lib/libvirt/images/home-k8s-master-1-nix-store.qcow2 /dev/k8s_master_1_data/nix-store
```

Rename the old root image, so that an old definition fails to start instead of quietly running stale data:

```bash
sudo mv /var/lib/libvirt/images/home-k8s-master-1.qcow2 /var/lib/libvirt/images/home-k8s-master-1.qcow2.pre-nvme
```

Leave the old nix-store image where it is. The old config creates an empty one if it is missing.

If master-1 started from the old files after the copy began, the copy is stale. Shut it down and repeat this step; only the changed chunks are copied again.

### 5. Deploy the hypervisor

On ali-desktop, from this branch, straight after step 4:

```bash
just deploy .#home-kvm-hypervisor-1 --skip-checks --auto-rollback false --magic-rollback false
```

Both rollbacks are off on purpose. An automatic rollback would put the old definition back, hard-stop master-1 and leave it down. If the deploy fails, look at `systemctl status nixvirt` first.

The deploy starts master-1. Merge the PR once step 6 passes, so that the next deploy from `main` keeps the new disks.

### 6. Check

On the hypervisor, all three sources must be `/dev/k8s_master_1_data/…`:

```bash
sudo virsh domblklist home-k8s-master-1
```

On master-1:

```bash
df -h / /nix /var/lib/nix-builds
systemctl --failed
sudo k3s kubectl get nodes
sudo k3s kubectl get pods -A | grep -vE 'Running|Completed'
sudo k3s kubectl get clusters.postgresql.cnpg.io -A
sudo fstrim -av
```

The `fstrim` hands back the empty space that the copy filled with zeros.

At the next planned hypervisor reboot, check that the drive opens on its own after the remote unlock.

### 7. Remove the old files

Keep the old images until the cluster's data has a real backup or the new drive has a mirror. Until then they are the only other copy, frozen at step 3. They cost no writes while idle. Then delete them on the hypervisor:

```bash
sudo rm /var/lib/libvirt/images/home-k8s-master-1.qcow2.pre-nvme /var/lib/libvirt/images/home-k8s-master-1-nix-store.qcow2 /var/lib/libvirt/images/home-k8s-master-1-nix-builds.qcow2
```

## Rollback

Possible until step 7. **Everything master-1 wrote after step 3 is lost**, because the old files stopped there.

1. Shut master-1 down cleanly and wait for `shut off`, as in step 3.
2. On the hypervisor, put the old root image's name back:

   ```bash
   sudo mv /var/lib/libvirt/images/home-k8s-master-1.qcow2.pre-nvme /var/lib/libvirt/images/home-k8s-master-1.qcow2
   ```

3. Go back to the generation noted in step 1. In the move of 2026-12-28 that was 88. Do not use `nixos-rebuild switch --rollback`: after another deploy, the previous generation has the NVMe disks too. NixVirt puts the old definition back and starts master-1 from the old files:

   ```bash
   sudo nix-env --profile /nix/var/nix/profiles/system --switch-generation <number>
   sudo /nix/var/nix/profiles/system/bin/switch-to-configuration switch
   ```

4. Check with `sudo virsh domblklist home-k8s-master-1` that the sources are the qcow2 files.

If step 4 of the move or anything before it fails, there is nothing to roll back. Undo the rename if it was done, then run `sudo virsh start home-k8s-master-1` and it comes up on the old files.

## Moving to another drive

The plan is to move these LVs to the U.2 drives later. That needs no downtime: open the new drive with LUKS (512-byte sectors), then `pvcreate` it, `vgextend k8s_master_1_data` onto it, `pvmove` off the old drive and `vgreduce` the old one out. Add the new drive's crypttab entry before the next reboot. The three LVs use 1290 GiB (about 1385 GB) of address space, so they fit on one 1.6 TB drive.

## Growing a disk

```bash
# hypervisor
sudo lvextend -L +200G k8s_master_1_data/nix-builds
sudo virsh blockresize home-k8s-master-1 vdb <new size>G
# master-1
sudo resize2fs /dev/disk/by-id/virtio-nix-builds
```

Then set the same size in `flake-modules/hosts/home-kvm-hypervisor-1/k8s-master-1-data-disk.nix`. disko only creates LVs and never resizes them, so that file is what a replacement drive would get.

`/nix` is the same with `nix-store`, `vdc` and `virtio-nix-store`. For `root` the guest also has to grow its partition and its own LVM before the filesystem.
