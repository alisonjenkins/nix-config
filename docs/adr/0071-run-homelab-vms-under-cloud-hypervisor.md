# 0071. Run homelab VMs under cloud-hypervisor, from an in-repo module

- Status: Proposed
- Date: 2026-11-30

## Context

home-kvm-hypervisor-1 runs its VMs with libvirt and QEMU. Most of the
hypervisor's CVEs land in QEMU's large C device model. libvirt and QEMU were
also pinned to nixpkgs 24.11 for months because newer libvirt kept crashing,
so security fixes stalled. The VMs use a small part of QEMU: virtio disks and
NICs, a serial console and, on home-storage-server-1, VFIO passthrough of the
SAS HBAs.

## Decision

Move the VMs, one at a time, to cloud-hypervisor, run by
`modules/cloud-hypervisor-vms`: one systemd unit per VM, unprivileged, with
seccomp, Landlock and systemd sandboxing. Taps come from systemd-networkd and
are owned by the VMM user, so it needs no capabilities. Guests boot their own
disk through UEFI firmware (`OVMF-cloud-hypervisor`), so their NixOS config,
deploy-rs and LUKS unlock do not change. download-server-1 goes first.
home-storage-server-1 follows once its PCIe fault is fixed, through the same
module's `pciDevices`.

## Things that are not obvious

- **Config changes do not restart a VM.** `restartIfChanged = false`: a
  restart reboots the guest, and download-server-1 carries the home DNS. New
  VMM settings apply at the next manual restart.
- **Stop is graceful.** ExecStop sends an ACPI power button and waits
  `shutdownTimeoutSec` before systemd kills the VMM, as libvirt-guests did.
- **NIC names change.** The PCI layout differs from libvirt's, so guests must
  name NICs by MAC first (download-server-1: lan0, stor0).
- **Image format is explicit.** A raw image is never probed, so a guest cannot
  write a qcow2 header into its disk and redirect the host to a backing file.

## Alternatives rejected

- **Firecracker.** Smallest device model, but single-queue, non-vhost
  networking, no discard, no VFIO, no vTPM or watchdog, and direct kernel boot
  only. download-server-1 moves a lot of parallel torrent and NFS traffic, and
  home-storage-server-1 needs VFIO.
- **microvm.nix.** Adds a third-party flake input and changes the deploy model
  (the host builds the guest, and the guest's store is shared or a host-built
  image). It may still suit new, stateless guests later.
- **Staying on libvirt/QEMU.** Keeps the largest attack surface and the
  libvirt crash history.

## Consequences

- Two VMMs on the hypervisor until every VM has moved.
- The libvirt exporter no longer sees moved VMs; their unit state is the
  signal instead.
- A later vTPM (swtpm) could seal guest LUKS keys, so guests unlock once the
  hypervisor is unlocked. That is a separate decision.

## Evidence

- `nix build .#cloud-hypervisor-vms-test`: an unprivileged, seccomp-confined
  VMM boots a guest with a disk and a multiqueue NIC on a jumbo bridge, and
  stops it with the power button.

## Revisit when

- A VM needs a device cloud-hypervisor lacks.
- The cutover of download-server-1 shows a throughput regression.
