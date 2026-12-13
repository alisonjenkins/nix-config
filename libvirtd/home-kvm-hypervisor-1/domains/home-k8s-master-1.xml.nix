{pkgs}: ''
  <domain type='kvm'>
    <name>home-k8s-master-1</name>
    <uuid>6612dc40-fc53-43c0-b22a-b09a0b638787</uuid>
    <metadata>
      <libosinfo:libosinfo xmlns:libosinfo="http://libosinfo.org/xmlns/libvirt/domain/1.0">
        <libosinfo:os id="http://libosinfo.org/linux/2022"/>
      </libosinfo:libosinfo>
    </metadata>
    <!-- 152 GiB of the host's 251 GiB (k3s + Jellyfin + Prometheus/Grafana). The RX 9070
         hostdev below pins all guest RAM (QEMU mlocks it), so this guest cannot be
         swapped or ballooned. Committed RAM is 152 + 64 (storage) + 8 (download) = 224 GiB,
         leaving about 22 GiB free for the host. Cold power-cycle to apply: virsh destroy && virsh start. -->
    <memory unit='KiB'>159383552</memory>
    <currentMemory unit='KiB'>159383552</currentMemory>
    <!-- 44 of 64 host threads (was 16). Host is EPYC 7543P, 32c/64t; the other
         two running guests are lightly loaded on their own allocations
         (download-server-1 ~29% of 6, home-storage-server-1 ~12% of 8) and
         stay untouched at 6 + 8. home-vpn-gateway-1 stays active=false
         (download-server-1 already covers that role) so its 2 are not
         reserved. Remaining budget: 64 - 6 - 8 - 44 = 6 threads held back for
         host/hypervisor overhead (virtqemud, and home-storage-server-1's
         virtio-blk backend, which runs as host CPU time outside its guest's
         own vcpu accounting). Cold power-cycle to apply: virsh destroy &&
         virsh start. -->
    <vcpu placement='static'>44</vcpu>
    <!-- Dedicated disk I/O threads: virtio-blk work (etcd fsyncs especially)
         runs off the vCPU threads instead of stealing guest time. -->
    <iothreads>2</iothreads>
    <os firmware='efi'>
      <type arch='x86_64' machine='pc-q35-9.1'>hvm</type>
      <firmware>
        <feature enabled='no' name='enrolled-keys'/>
        <feature enabled='yes' name='secure-boot'/>
      </firmware>
      <loader readonly='yes' secure='yes' type='pflash' format='raw'>/run/libvirt/nix-ovmf/edk2-x86_64-secure-code.fd</loader>
      <nvram template='/run/libvirt/nix-ovmf/edk2-i386-vars.fd'>/var/lib/libvirt/qemu/nvram/home-k8s-master-1_VARS.fd</nvram>
    </os>
    <features>
      <acpi/>
      <apic/>
      <vmport state='off'/>
      <smm state='on'/>
    </features>
    <cpu mode='host-passthrough' check='none' migratable='on'>
      <topology sockets='1' cores='44' threads='1'/>
    </cpu>
    <cputune>
      <shares>4096</shares>
    </cputune>
    <clock offset='utc'>
      <timer name='rtc' tickpolicy='catchup'/>
      <timer name='pit' tickpolicy='delay'/>
      <timer name='hpet' present='no'/>
    </clock>
    <on_poweroff>destroy</on_poweroff>
    <on_reboot>restart</on_reboot>
    <on_crash>destroy</on_crash>
    <pm>
      <suspend-to-mem enabled='no'/>
      <suspend-to-disk enabled='no'/>
    </pm>
    <devices>
      <emulator>/run/libvirt/nix-emulators/qemu-system-x86_64</emulator>
      <disk type='file' device='disk'>
        <driver name='qemu' type='qcow2' cache='none' io='native' discard='unmap' iothread='1' queues='4'/>
        <source file='/var/lib/libvirt/images/home-k8s-master-1.qcow2'/>
        <target dev='vda' bus='virtio'/>
        <boot order='2'/>
        <address type='pci' domain='0x0000' bus='0x04' slot='0x00' function='0x0'/>
      </disk>
      <!-- Nix build scratch: sparse qcow2 on the hypervisor root, created by
           home-k8s-master-1-nix-builds-image.service. The guest mounts
           /dev/disk/by-id/virtio-nix-builds as nix build-dir, so CI build bursts
           fill this disk instead of the one kubelet watches. iothread 2 keeps
           build I/O off vda's thread (etcd fsyncs). -->
      <disk type='file' device='disk'>
        <driver name='qemu' type='qcow2' cache='none' io='native' discard='unmap' iothread='2' queues='4'/>
        <source file='/var/lib/libvirt/images/home-k8s-master-1-nix-builds.qcow2'/>
        <target dev='vdb' bus='virtio'/>
        <serial>nix-builds</serial>
      </disk>
      <!-- /nix: sparse qcow2 on the hypervisor root, created by
           home-k8s-master-1-nix-store-image.service. The guest mounts it at /nix
           (label nix), so CI build outputs in /nix/store no longer fill the root
           disk kubelet watches. Shares iothread 2 with the build scratch disk,
           keeping both off vda's thread (etcd fsyncs). See
           docs/home-k8s-master-1-nix-disk.md. -->
      <disk type='file' device='disk'>
        <driver name='qemu' type='qcow2' cache='none' io='native' discard='unmap' iothread='2' queues='4'/>
        <source file='/var/lib/libvirt/images/home-k8s-master-1-nix-store.qcow2'/>
        <target dev='vdc' bus='virtio'/>
        <serial>nix-store</serial>
      </disk>
      <disk type='file' device='cdrom'>
        <driver name='qemu' type='raw'/>
        <target dev='sda' bus='sata'/>
        <readonly/>
        <boot order='1'/>
        <address type='drive' controller='0' bus='0' target='0' unit='0'/>
      </disk>
      <controller type='usb' index='0' model='qemu-xhci' ports='15'>
        <address type='pci' domain='0x0000' bus='0x02' slot='0x00' function='0x0'/>
      </controller>
      <controller type='pci' index='0' model='pcie-root'/>
      <controller type='pci' index='1' model='pcie-root-port'>
        <model name='pcie-root-port'/>
        <target chassis='1' port='0x10'/>
        <address type='pci' domain='0x0000' bus='0x00' slot='0x02' function='0x0' multifunction='on'/>
      </controller>
      <controller type='pci' index='2' model='pcie-root-port'>
        <model name='pcie-root-port'/>
        <target chassis='2' port='0x11'/>
        <address type='pci' domain='0x0000' bus='0x00' slot='0x02' function='0x1'/>
      </controller>
      <controller type='pci' index='3' model='pcie-root-port'>
        <model name='pcie-root-port'/>
        <target chassis='3' port='0x12'/>
        <address type='pci' domain='0x0000' bus='0x00' slot='0x02' function='0x2'/>
      </controller>
      <controller type='pci' index='4' model='pcie-root-port'>
        <model name='pcie-root-port'/>
        <target chassis='4' port='0x13'/>
        <address type='pci' domain='0x0000' bus='0x00' slot='0x02' function='0x3'/>
      </controller>
      <controller type='pci' index='5' model='pcie-root-port'>
        <model name='pcie-root-port'/>
        <target chassis='5' port='0x14'/>
        <address type='pci' domain='0x0000' bus='0x00' slot='0x02' function='0x4'/>
      </controller>
      <controller type='pci' index='6' model='pcie-root-port'>
        <model name='pcie-root-port'/>
        <target chassis='6' port='0x15'/>
        <address type='pci' domain='0x0000' bus='0x00' slot='0x02' function='0x5'/>
      </controller>
      <controller type='pci' index='7' model='pcie-root-port'>
        <model name='pcie-root-port'/>
        <target chassis='7' port='0x16'/>
        <address type='pci' domain='0x0000' bus='0x00' slot='0x02' function='0x6'/>
      </controller>
      <controller type='pci' index='8' model='pcie-root-port'>
        <model name='pcie-root-port'/>
        <target chassis='8' port='0x17'/>
        <address type='pci' domain='0x0000' bus='0x00' slot='0x02' function='0x7'/>
      </controller>
      <controller type='pci' index='9' model='pcie-root-port'>
        <model name='pcie-root-port'/>
        <target chassis='9' port='0x18'/>
        <address type='pci' domain='0x0000' bus='0x00' slot='0x03' function='0x0' multifunction='on'/>
      </controller>
      <controller type='pci' index='10' model='pcie-root-port'>
        <model name='pcie-root-port'/>
        <target chassis='10' port='0x19'/>
        <address type='pci' domain='0x0000' bus='0x00' slot='0x03' function='0x1'/>
      </controller>
      <controller type='pci' index='11' model='pcie-root-port'>
        <model name='pcie-root-port'/>
        <target chassis='11' port='0x1a'/>
        <address type='pci' domain='0x0000' bus='0x00' slot='0x03' function='0x2'/>
      </controller>
      <controller type='pci' index='12' model='pcie-root-port'>
        <model name='pcie-root-port'/>
        <target chassis='12' port='0x1b'/>
        <address type='pci' domain='0x0000' bus='0x00' slot='0x03' function='0x3'/>
      </controller>
      <controller type='pci' index='13' model='pcie-root-port'>
        <model name='pcie-root-port'/>
        <target chassis='13' port='0x1c'/>
        <address type='pci' domain='0x0000' bus='0x00' slot='0x03' function='0x4'/>
      </controller>
      <controller type='pci' index='14' model='pcie-root-port'>
        <model name='pcie-root-port'/>
        <target chassis='14' port='0x1d'/>
        <address type='pci' domain='0x0000' bus='0x00' slot='0x03' function='0x5'/>
      </controller>
      <controller type='sata' index='0'>
        <address type='pci' domain='0x0000' bus='0x00' slot='0x1f' function='0x2'/>
      </controller>
      <controller type='virtio-serial' index='0'>
        <address type='pci' domain='0x0000' bus='0x03' slot='0x00' function='0x0'/>
      </controller>
      <interface type='bridge'>
        <mac address='52:54:00:0a:29:2c'/>
        <source bridge='br0'/>
        <model type='virtio'/>
        <!-- vhost multiqueue: one queue per vCPU so NIC softirq spreads across
             all 44 instead of serialising on one. -->
        <driver name='vhost' queues='44'/>
        <address type='pci' domain='0x0000' bus='0x01' slot='0x00' function='0x0'/>
      </interface>
      <!-- Second NIC on the isolated jumbo (MTU 9000) br-storage bridge. Carries
           the Jellyfin media NFS mount straight to home-storage-server-1
           (10.10.10.2) off the LAN br0 — same fast path download-server-1 uses.
           Guest PCI address omitted so libvirt auto-assigns a free root-port. -->
      <interface type='bridge'>
        <mac address='52:54:00:0a:29:41'/>
        <source bridge='br-storage'/>
        <model type='virtio'/>
        <mtu size='9000'/>
        <driver name='vhost' queues='4'/>
      </interface>
      <serial type='pty'>
        <target type='isa-serial' port='0'>
          <model name='isa-serial'/>
        </target>
      </serial>
      <console type='pty'>
        <target type='serial' port='0'/>
      </console>
      <channel type='unix'>
        <target type='virtio' name='org.qemu.guest_agent.0'/>
        <address type='virtio-serial' controller='0' bus='0' port='1'/>
      </channel>
      <channel type='spicevmc'>
        <target type='virtio' name='com.redhat.spice.0'/>
        <address type='virtio-serial' controller='0' bus='0' port='2'/>
      </channel>
      <input type='tablet' bus='usb'>
        <address type='usb' bus='0' port='1'/>
      </input>
      <input type='mouse' bus='ps2'/>
      <input type='keyboard' bus='ps2'/>
      <graphics type='spice' autoport='yes'>
        <listen type='address'/>
      </graphics>
      <sound model='ich9'>
        <address type='pci' domain='0x0000' bus='0x00' slot='0x1b' function='0x0'/>
      </sound>
      <audio id='1' type='spice'/>
      <video>
        <model type='virtio' heads='1' primary='yes'/>
        <address type='pci' domain='0x0000' bus='0x00' slot='0x01' function='0x0'/>
      </video>
      <redirdev bus='usb' type='spicevmc'>
        <address type='usb' bus='0' port='2'/>
      </redirdev>
      <redirdev bus='usb' type='spicevmc'>
        <address type='usb' bus='0' port='3'/>
      </redirdev>
      <watchdog model='itco' action='reset'/>
      <!-- Cannot reclaim while the GPU is attached: all guest RAM is pinned. -->
      <memballoon model='virtio'>
        <address type='pci' domain='0x0000' bus='0x05' slot='0x00' function='0x0'/>
      </memballoon>
      <rng model='virtio'>
        <backend model='random'>/dev/urandom</backend>
        <address type='pci' domain='0x0000' bus='0x06' slot='0x00' function='0x0'/>
      </rng>
      <!-- RX 9070 (Navi 48) passthrough for VAAPI transcode on k3s. Verified with
           lspci 2026-10-11: 1002:7550 VGA at 83:00.0 and 1002:ab40 audio at
           83:00.1, each alone in its IOMMU group (35, 36). The host address is not
           stable across card moves, so re-verify with lspci -Dnn after any
           physical work. Guest addresses: bus 0x07 slot 0x00, fn 0 multifunction
           plus fn 1. -->
      <hostdev mode='subsystem' type='pci' managed='yes'>
        <source>
          <address domain='0x0000' bus='0x83' slot='0x00' function='0x0'/>
        </source>
        <address type='pci' domain='0x0000' bus='0x07' slot='0x00' function='0x0' multifunction='on'/>
      </hostdev>
      <hostdev mode='subsystem' type='pci' managed='yes'>
        <source>
          <address domain='0x0000' bus='0x83' slot='0x00' function='0x1'/>
        </source>
        <address type='pci' domain='0x0000' bus='0x07' slot='0x00' function='0x1'/>
      </hostdev>
    </devices>
  </domain>
''
