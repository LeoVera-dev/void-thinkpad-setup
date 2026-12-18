# Void Linux ThinkPad Setup (Leo) — "everything" edition

One command bootstrap to recreate my Void Linux + `niri` desktop on a ThinkPad.

This repo is **private** because it also contains a snapshot of my configs, local binaries/scripts, and app payloads.

## What this sets up

- **Primary DE/WM: Niri** (Wayland). XFCE can remain installed as a secondary/debug desktop.
- **Void packages** (desktop/dev/fonts/firmware): niri, Waybar, mako, fuzzel, ghostty, kitty, pipewire/wireplumber, NetworkManager, bluez, keyd, display manager, zsh, starship, tmux, neovim, yazi, etc. (see [`pkg/packages.txt`](pkg/packages.txt))
- **runit services**: dbus, NetworkManager, acpid, chronyd, keyd, bluetoothd, udevd, sddm, elogind, polkitd (+ optional tlp for ThinkPad)
- **System config**: `/etc/keyd/default.conf` (Caps tap=Esc, hold=Ctrl)
- **My dotfiles (exact)**: restores bare repo `~/.dotfiles` from [`payload/dotfiles.git.tar.gz`](payload/dotfiles.git.tar.gz) and checks it out to `$HOME`
- **My configs (current snapshot)**: restores `~/.config/*` from `payload/chunks/config-all.tar.gz.part-*` (caches excluded)
- **My nvim config (current worktree snapshot)**: `payload/nvim-config.tar.gz` (overlaid into `~/.config/nvim`)
- **My ~/bin and ~/.local/bin**: scripts + binaries (`niri-session`, `tmux-sessionizer`, `bt-classic-pair`, `music-now`, `music-tui`, `yt2mp3`, `t3`, `gh`, `uv`, `uvx`, `llama`, `herdr-core`, `obsidian`) and symlinks for bundled apps (`helium`, `herdr-app`, `llama-cli`, `llama-server`, `hc`)
- **Local app payloads**: Helium AppImage, herdr-app, llama.cpp cli/server (reassembled from chunks)
- **Themes/icons** bundled: Vague GTK theme + Everforest cursors

## Install on a fresh Void ThinkPad

```sh
# 1) base packages
sudo xbps-install -Syu xbps
sudo xbps-install -Sy git github-cli

# 2) clone this repo
git clone https://github.com/LeoVera-dev/void-thinkpad-setup.git
cd void-thinkpad-setup

# 3) authenticate GitHub (needed to download private payload release)
gh auth login

# 4) run (does everything)
chmod +x setup.sh
sudo ./setup.sh --user "$USER"

# optional preview
# sudo ./setup.sh --user "$USER" --dry-run
```

Then reboot, log in via your display manager (SDDM/LightDM from XFCE image) and pick **Niri (Void-safe)** as the session (XFCE remains installed for debugging). You can also run `~/bin/niri-session` from a TTY.

> Void note: this setup fixes the known Void issue where `niri --session` can freeze on login by installing a dbus-run-session wrapper and replacing niri session desktop entries.

## Flags

```sh
sudo ./setup.sh --user "$USER" --dry-run
sudo ./setup.sh --user "$USER" --no-packages
sudo ./setup.sh --user "$USER" --no-services
sudo ./setup.sh --user "$USER" --no-payload
sudo ./setup.sh --user "$USER" --no-dotfiles
sudo ./setup.sh --user "$USER" --no-thinkpad
```

## ThinkPad notes

- Script installs common Intel ThinkPad firmware (`linux-firmware-intel`, `intel-ucode`, `sof-firmware`) and enables `tlp` when `--thinkpad` is on.
- **Edit `~/.config/niri/config.kdl`** after install for the ThinkPad's display/output name (current config contains output names from the old machine).
- Check Wi-Fi (`nmtui`), audio (`wpctl status`), brightness, touchpad/trackpoint, and bluetooth after first boot.
- If your ThinkPad is AMD, replace Intel firmware/microcode packages in [`pkg/packages.txt`](pkg/packages.txt) before running.

## Secrets / auth (intentionally NOT restored)

These are excluded from the payload for safety (even in a private repo):
- `~/.config/opencode/service.json` (password)
- `~/.config/gh/hosts.yml` (GitHub auth token)
- SSH/GPG keys (`~/.ssh`, `~/.gnupg`)

After install:
```sh
gh auth login
# recreate opencode service config manually if needed
```

## Payload (how the "everything" gets onto the ThinkPad)

The big personal payload is stored as a GitHub release asset on this same repo (`payload-v1`): `void-payload.tar.gz.part-*`.

`setup.sh` downloads + reassembles + extracts it automatically (uses `gh` and your GitHub auth). This avoids git push size limits.

Payload contains:
- exact `~/.dotfiles` bare repo snapshot
- full `~/.config` snapshot (caches/secrets excluded)
- exact `~/.config/nvim` worktree snapshot
- `~/bin` and `~/.local/bin` scripts/binaries (including local `gh/uv/uvx/llama/herdr-core/t3/...`)
- Helium/herdr-app/llama app binaries

## Notes

- PipeWire is started by niri config (`spawn-at-startup "pipewire"`), matching the current setup.
- `~/bin/niri-session` launches niri via `dbus-run-session -- /usr/bin/niri` (the Void-safe pattern).
- The setup also installs `/usr/local/bin/niri-session` and overwrites `/usr/share/wayland-sessions/niri.desktop` to use it (backs up the package file as `niri.desktop.pkg`). This avoids the known Void issue where `niri --session` can freeze on login.
- The setup is opinionated/personal; review before running.
