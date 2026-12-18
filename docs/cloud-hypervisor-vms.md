# cloud-hypervisor VMs

`modules/cloud-hypervisor-vms` runs long-lived VMs under cloud-hypervisor, one
systemd unit per VM. Why: [ADR 0071](adr/0071-run-homelab-vms-under-cloud-hypervisor.md).

## Day to day

| Task | Command (on the hypervisor) |
|---|---|
| Status, recent log | `systemctl status cloud-hypervisor-<vm>` |
| Full log | `journalctl -u cloud-hypervisor-<vm>` |
| Serial console (LUKS prompt, rescue) | `sudo cloud-hypervisor-console <vm>`, detach with Ctrl-] |
| Graceful shutdown | `sudo systemctl stop cloud-hypervisor-<vm>` (ACPI power button, then waits) |
| Start | `sudo systemctl start cloud-hypervisor-<vm>` |
| Apply changed VM settings | `sudo systemctl restart cloud-hypervisor-<vm>` (reboots the guest) |
| Live info | `sudo ch-remote --api-socket /run/cloud-hypervisor/<vm>/api.sock info` |

A host switch never restarts a VM. Changed VM settings (CPUs, memory, disks,
NICs) take effect at the next restart of its unit.

## Defining a VM

```nix
modules.cloudHypervisorVms = {
  enable = true;
  vms.example = {
    vcpus = 4;
    memoryMiB = 4096;
    disks = [ { path = "/var/lib/cloud-hypervisor/example.raw"; numQueues = 4; } ];
    nics = [ { tap = "vm-example"; mac = "52:54:00:aa:bb:cc"; bridge = "br0"; } ];
  };
};
```

- The host must use systemd-networkd: it creates the taps and enslaves them
  to the bridge.
- Disk images live in `/var/lib/cloud-hypervisor`, owned by the
  `cloud-hypervisor` user. A disk elsewhere is added to the unit's
  writable paths.
- Guests boot their own disk through UEFI (`firmware`, the default). For a
  host-built kernel set `firmware = null` and `kernel = { image; initrd; cmdline; }`.
- `numQueues` on a NIC defaults to two per vCPU, which matches libvirt's
  `queues=<vcpus>`.

## Moving a libvirt VM

1. In the guest, name NICs by MAC with `systemd.network.links` and use those
   names everywhere. The PCI layout changes, so kernel names will.
2. Shut the domain down (`virsh shutdown <vm>`).
3. Convert the disk: `qemu-img convert -p -O raw <vm>.qcow2 /var/lib/cloud-hypervisor/<vm>.raw`,
   then `chown cloud-hypervisor: /var/lib/cloud-hypervisor/<vm>.raw`. Keep the qcow2
   until the VM has run well for a week.
4. Set the libvirt domain `active = false`, define the VM here with the same
   MACs, deploy the host.
5. Roll back: stop the unit, set the domain `active = true`, deploy.

## VFIO passthrough

List the PCI addresses in `pciDevices` and bind their IDs to vfio-pci with
`modules.vfioIsolate`. Before start, a root check fails with a message naming
the device if it is missing or on another driver, then gives its IOMMU group
to the VMM user. VFIO pins all guest memory, so `balloon.enable` must be false.

## Errors

| Message | Meaning |
|---|---|
| `tap(s) ... missing` | networkd did not create the tap. `networkctl status <tap>`. |
| `disk ... does not exist` | Wrong path, or the image was not copied or converted yet. |
| `PCI device ... is not present` | The address changed (board or slot change). Check `lspci -D`. |
| `... is bound to 'X', not vfio-pci` | Add its vendor:device ID to `modules.vfioIsolate.pciIds`, reboot. |
| `guest did not power off within Ns` | The guest ignored the power button; it was killed. Check the guest's journal. |

## Tests

`nix build .#cloud-hypervisor-vms-test -L` boots a busybox guest under the
module (nested KVM). It checks the tap, the confinement of the VMM, the
guest's disk, NIC and MAC, the graceful stop, and the error messages.
