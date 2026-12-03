# Steam Frame (standalone home-manager)

`homeConfigurations.steamos` (`flake-modules/hosts/home-only`): the Valve
Steam Frame's `steamos` user on SteamOS (aarch64-linux, read-only root).
Home config: this directory. Frame-specific fixes come from
[lhns/steam-frame-nix](https://github.com/lhns/steam-frame-nix)
(`steamFrame.*` options); the rest is a terminal-focused subset of
`home/programs` (zsh, tmux, nvim, git, gh, ssh, direnv, fzf, zoxide, ...).
It deliberately does not import `home-linux` (niri, stylix, x86-only apps).

All steps run in Konsole in the Frame's nested desktop, not over SSH into
the Frame and not in the Steam session: switching there lets clipboard-sync
restart with the desktop's environment (steam-frame-nix README, "Two
sessions").

## First install

1. Check the user name is `steamos` (`id -un`): steam-frame-nix's
   installer and `just switch` both pick `homeConfigurations.<user>`. If it
   isn't, clone first, set `frameUsername` in
   `flake-modules/hosts/home-only/default.nix`, `git commit` it, and in
   step 3 pass `--flake ~/nix-config` instead of `--clone ...`:

   ```sh
   git clone https://github.com/alisonjenkins/nix-config ~/nix-config
   ```
2. `passwd` if no password is set yet (the installer needs `sudo` to put
   Nix on the read-only root).
3. Install Nix and switch to this repo in one go. The repo is public, so
   HTTPS needs no credentials:

   ```sh
   curl -fsSL https://steam-frame-nix.lhns.de | bash -s -- install \
     --clone https://github.com/alisonjenkins/nix-config
   ```

   Add `--ref <branch>` to install from a branch that isn't merged yet.
   It clones into `~/nix-config`, links `~/.config/home-manager` to it and
   runs `home-manager switch` (dotfiles in the way become
   `*.hm-backup-<time>`). The first switch builds clipboard-sync from source
   and fetches nvim, so give it a while on mains power.
4. Point the Nix daemon at the binary caches the NixOS hosts use
   (`modules/base`). The user `steamos` isn't a trusted Nix user, so
   per-user `extra-substituters` in Home Manager's `nix.settings` would be
   ignored. The cache has to go in the daemon's own config. The installer's
   Nix keeps `/etc/nix` across SteamOS updates:

   ```sh
   f=/etc/nix/nix.conf
   grep -q '^!include nix.custom.conf' "$f" && f=/etc/nix/nix.custom.conf
   sudo tee -a "$f" >/dev/null <<'NIXCONF'
   extra-substituters = https://cache.nixcache.org https://nix-community.cachix.org
   extra-trusted-public-keys = nixcache.org-1:fd7sIL2BDxZa68s/IqZ8kvDsxsjt3SV4mQKdROuPoak= nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs=
   NIXCONF
   sudo systemctl restart nix-daemon
   nix config show | grep -E '^(substituters|trusted-public-keys)'
   ```

   If step 3's switch failed, for example on a source fetch timing out, run
   the step 3 command again: it continues with the switch. Fixed-output
   derivations (source fetches) are the same on every system, so the x86
   hosts' pushes already cover them. Anything compiled for aarch64-linux is
   only cached if something aarch64 pushed it, and the arm64 CI job is
   currently off.
5. Reboot once when the installer ends with "Restart once" (keyboard layout
   and the SteamVR dashboard patches are read at process start).
6. Open a new Konsole: bash hands over to zsh (set `NO_ZSH=1` to stay in
   bash).

## SSH key (Frame -> ali-desktop)

There is no 1Password agent on the Frame (`sshUse1Password = false`), so the
Frame has its own key and every SSH host stanza uses `~/.ssh/id_ed25519`:

```sh
ssh-keygen -t ed25519 -C steam-frame -f ~/.ssh/id_ed25519
ssh-add ~/.ssh/id_ed25519   # agent runs in the Steam session; shared by both sessions
cat ~/.ssh/id_ed25519.pub
```

Then authorise the public key on ali-desktop: add it as `steamFrame` in
`flake-modules/lib.nix` (`flake.lib.sshKeys`), append it to `ali-desktop`'s
`users.users.ali.openssh.authorizedKeys.keys`, and `just switch` there.
Optionally add it to GitHub too, for pushes from the headset. The
installer cloned over HTTPS, so point pushes at SSH:

```sh
git -C ~/nix-config remote set-url --push origin git@github.com:alisonjenkins/nix-config.git
```

After that,
`ssh ali-desktop.lan` (or `ali-desktop` via Tailscale, if the Frame joins
the tailnet) works.

## Updating

```sh
cd ~/nix-config && git pull && just switch
```

`just switch` runs `home-manager switch --flake .#$(id -un)` on any
non-NixOS machine. To go back: `home-manager generations`, then run the
`activate` script of an older one. steam-frame-nix's own undo for what it
writes outside the store: `nix run github:lhns/steam-frame-nix#cleanup -- --all`.

## Photon

Photon (the Matrix client, `alisonjenkins/photon`) is in `home.packages` and
compiles on the headset: the binary cache has no aarch64-linux builds. The
first switch after it lands builds Rust and all of Photon's dependencies, so
expect it to take a while and to need several GB free in `/nix`; keep the
Frame on power. Later switches rebuild only Photon's own crates unless its
`Cargo.lock` changed. The `photon` flake input moves with the nightly update.

It shows up in the app menu as Photon, or run `photon` in Konsole. The
wrapper in `default.nix` points it at nixpkgs' Mesa (turnip). If the window
never opens, run it from Konsole and check which Vulkan adapter wgpu reports;
`VK_DRIVER_FILES` there is the first knob.
