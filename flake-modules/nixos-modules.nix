{ inputs, self, ... }: {
  flake.nixosModules = {
    ncro = {
      imports = [ inputs.ncro.nixosModules.ncro (import ../modules/ncro { inherit inputs; }) ];
    };

    # Core modules
    audio-context-suspend = import ../modules/audio-context-suspend.nix;
    audio-usb-reconnect-heal = import ../modules/audio-usb-reconnect-heal.nix;
    aws = import ../modules/aws;
    base = {
      imports = [ ../modules/base self.nixosModules.ncro ];
    };
    camera-resume = import ../modules/camera-resume.nix;
    hetzner = import ../modules/hetzner;
    initrd-ssh = import ../modules/initrd-ssh.nix;
    home-lan-hosts = import ../modules/home-lan-hosts.nix;
    k8s-dns-vip = import ../modules/k8s-dns-vip.nix;
    desktop = import ../modules/desktop;
    docker = import ../modules/docker;
    emulation = import ../modules/emulation;
    github-actions-runner = import ../modules/github-actions-runner/nixos.nix;
    kernel-tuning = import ../modules/kernel-tuning;
    libvirtd = import ../modules/libvirtd;
    locale = import ../modules/locale;
    mosh = import ../modules/mosh;
    luks-controller-unlock = import ../modules/luks-controller-unlock.nix;
    luksPCR15 = import ../modules/luksPCR15;
    netboot-node = import ../modules/netboot-node;
    netboot-server = import ../modules/netboot-server;
    niks3-cache-push = import ../modules/niks3-cache-push;
    nightly-update-trigger = import ../modules/nightly-update-trigger;
    nohang = import ../modules/nohang;
    llama-cpp = import ../modules/llama-cpp;
    llama-swap = import ../modules/llama-swap/nixos.nix;
    opentrack = import ../modules/opentrack;
    podman = import ../modules/podman;
    power-management = import ../modules/power-management;
    rocm = import ../modules/rocm;
    servers = import ../modules/servers;
    sunshine = import ../modules/sunshine;
    tts = import ../modules/tts;
    tpm-resume-rebind = import ../modules/tpm-resume-rebind.nix;
    uresourced = import ../modules/uresourced;
    virtual-cameras = import ../modules/virtual-cameras;
    vr = import ../modules/vr;
    wifi-regdom-from-timezone = import ../modules/wifi-regdom-from-timezone.nix;
    wifi-sleep-reload = import ../modules/wifi-sleep-reload.nix;

    # Network/VPN modules
    amnezia-vpn-gateway = import ../modules/amnezia-vpn-gateway;
    proxy-vpn-gateway = import ../modules/proxy-vpn-gateway;

    # Development modules
    development-web = import ../modules/development/web;

    # Desktop modules
    desktop-1password = import ../modules/desktop-1password;
    desktop-aws-tools = import ../modules/desktop-aws-tools;
    desktop-base = import ../modules/desktop-base;
    desktop-gaming-arm64 = import ../modules/desktop-gaming-arm64;
    desktop-greetd = import ../modules/desktop-greetd;
    desktop-greetd-regreet = import ../modules/desktop-greetd-regreet;
    desktop-kde-connect = import ../modules/desktop-kde-connect;
    desktop-kubernetes = import ../modules/desktop-kubernetes;
    desktop-kwallet = import ../modules/desktop-kwallet;
    desktop-local-k8s = import ../modules/desktop-local-k8s;
    desktop-media = import ../modules/desktop-media;
    desktop-sddm = import ../modules/desktop-sddm;
    desktop-wm-plasma6 = import ../modules/desktop-wm-plasma6;
    desktop-wm-sway = import ../modules/desktop-wm-sway;

    # Hardware modules
    hardware-aquaero-ctl = import ../modules/hardware-aquaero-ctl.nix;
    hardware-fingerprint = import ../modules/hardware-fingerprint;
    hardware-scarlett-mixer = import ../modules/hardware-scarlett-mixer.nix;
    hardware-touchpad = import ../modules/hardware-touchpad;
    vfio-isolate = import ../modules/vfio-isolate;

    # Server modules
    cloud-hypervisor-vms = import ../modules/cloud-hypervisor-vms;
    k8s-master = import ../modules/k8s-master;
    storage-server = import ../modules/storage-server;
    disk-evacuation = import ../modules/disk-evacuation;
  };
}
