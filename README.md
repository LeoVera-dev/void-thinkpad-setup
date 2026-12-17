# Void Linux ThinkPad Setup (Leo)

One-shot bootstrap for recreating this Void + niri desktop setup on a ThinkPad.

It is designed for **Void Linux (glibc, x86_64)** and mirrors the setup from this machine:
- `niri` (Wayland) + `waybar` + `mako` + `fuzzel` + `ghostty`
- `zsh` + `starship` + `tmux` + `neovim` + `yazi` + `btop` + `lazygit`
- `keyd` (Caps Lock tap = Esc, hold = Ctrl)
- dotfiles restored from the bare repo [`LeoVera-dev/dotfiles`](https://github.com/LeoVera-dev/dotfiles)
- nvim config restored from [`LeoVera-dev/nvim`](https://github.com/LeoVera-dev/nvim)

> **Read before running:** this script makes system changes (installs packages, enables services, writes `/etc/keyd/default.conf`). Review it first. It is idempotent-ish but not magic.

## Quick start (fresh Void install)

```sh
# as a regular user with sudo access
sudo xbps-install -Syu xbps
sudo xbps-install -Sy git

git clone https://github.com/LeoVera-dev/void-thinkpad-setup.git
cd void-thinkpad-setup
chmod +x setup.sh
sudo ./setup.sh --user "$USER"
```

## What it does

1. Updates xbps and installs packages (base desktop + dev + fonts + ThinkPad firmware/power)
2. Enables runit services (dbus, NetworkManager, keyd, sddm, bluetoothd, chronyd, acpid, etc.)
3. Installs system `keyd` config to `/etc/keyd/default.conf`
4. Restores dotfiles (bare repo checkout into `$HOME`)
5. Clones nvim config into `~/.config/nvim` (if missing)
6. Installs bundled themes/icons (`Vague` GTK theme, Everforest cursors) into `~/.themes` / `~/.icons`
7. Ensures `~/bin` scripts are executable and common dirs exist
8. Prints a manual checklist for secrets / machine-specific items

## Options

```sh
sudo ./setup.sh --user leo            # required: the target desktop user
sudo ./setup.sh --user leo --no-packages   # skip xbps package install
sudo ./setup.sh --user leo --no-services   # skip service enabling
sudo ./setup.sh --user leo --no-dotfiles   # skip dotfiles/nvim restore
sudo ./setup.sh --user leo --dry-run       # print actions only
```

## After reboot / first login

- Log in via SDDM and start the niri session (or run `~/bin/niri-session` from a TTY).
- Connect wifi with `nmtui` / NetworkManager.
- Verify: audio (`wpctl status`), brightness keys, bluetooth (`bluetoothctl`), touchpad.
- Copy secrets manually (NOT in this repo): `~/.ssh`, `~/.gnupg`, `~/.config/opencode/service.json`.
- Reinstall personal `~/.local/bin` tools (t3, gh, uv, herdr, helium, etc.) as needed.
- For Flatpaks: `flatpak remote-add --if-not-exists flathub https://flathub.org/repo/flathub.flatpakrepo` then install apps (e.g. Obsidian).

## Notes / ThinkPad specifics

- Installs common ThinkPad firmware: `linux-firmware-intel`, `intel-ucode`, `sof-firmware` (audio), `mesa-dri`, `vulkan-loader`/Intel Vulkan.
- Installs `tlp` for battery life (does **not** enable it automatically if you prefer another power stack; enable with `ln -s /etc/sv/tlp /var/service/`).
- If your ThinkPad is AMD, install the AMD firmware/ucode packages instead.
- The niri config in dotfiles includes monitor/output names from the original machine; adjust `~/.config/niri/config.kdl` for the ThinkPad display.
- The setup uses `dbus-run-session -- niri` (see `~/bin/niri-session`) which is the known-good pattern for Void/niri.

## What is intentionally NOT automated

- Secrets/keys (`~/.ssh`, `~/.gnupg`, tokens, `opencode/service.json`)
- Disk partitioning / bootloader
- `~/.local/bin` proprietary/personal binaries
- Browser profile sync
- Machine-specific monitor layout
