#!/usr/bin/env bash
set -euo pipefail

# Void ThinkPad bootstrap (Leo) - "do everything" edition
# Usage:
#   sudo ./setup.sh --user <name> [options]
#
# Options:
#   --user <name>        Target desktop user (required)
#   --no-packages        Skip package installation
#   --no-services        Skip service enabling
#   --no-payload         Skip restoring config/bin/apps payload
#   --no-dotfiles        Skip dotfiles bare-repo checkout
#   --thinkpad           Apply ThinkPad-specific tweaks (TLP enable, etc.) (default: on)
#   --no-thinkpad        Skip ThinkPad-specific tweaks
#   --payload-release <tag>  GitHub release tag to download payload from (default: payload-v1)
#   --payload-repo <owner/repo>  Repo containing payload release (default: LeoVera-dev/void-thinkpad-setup)
#   --dry-run            Print actions without changing system
#   -h, --help

REPO_URL_DOTFILES="https://github.com/LeoVera-dev/dotfiles.git"
REPO_URL_NVIM="https://github.com/LeoVera-dev/nvim"

TARGET_USER=""
DO_PACKAGES=1
DO_SERVICES=1
DO_PAYLOAD=1
DO_DOTFILES=1
DO_THINKPAD=1
DRY_RUN=0
PAYLOAD_RELEASE="payload-v1"
PAYLOAD_REPO="LeoVera-dev/void-thinkpad-setup"


log()  { printf "\033[1;32m==>\033[0m %s\n" "$*"; }
warn() { printf "\033[1;33m[warn]\033[0m %s\n" "$*"; }
err()  { printf "\033[1;31m[err]\033[0m %s\n" "$*" >&2; }
die()  { err "$*"; exit 1; }

run() {
  if [[ "$DRY_RUN" -eq 1 ]]; then
    printf "[dry-run]"; printf " %q" "$@"; printf "\n"
  else
    "$@"
  fi
}

as_user() {
  if [[ "$DRY_RUN" -eq 1 ]]; then
    printf "[dry-run] as %s:" "$TARGET_USER"; printf " %q" "$@"; printf "\n"
  else
    sudo -u "$TARGET_USER" -H "$@"
  fi
}

usage() {
  sed -n '1,40p' "$0"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --user) TARGET_USER="${2:-}"; shift 2 ;;
    --no-packages) DO_PACKAGES=0; shift ;;
    --no-services) DO_SERVICES=0; shift ;;
    --no-payload) DO_PAYLOAD=0; shift ;;
    --no-dotfiles) DO_DOTFILES=0; shift ;;
    --thinkpad) DO_THINKPAD=1; shift ;;
    --no-thinkpad) DO_THINKPAD=0; shift ;;
    --payload-release) PAYLOAD_RELEASE="${2:-}"; shift 2 ;;
    --payload-repo) PAYLOAD_REPO="${2:-}"; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "Unknown argument: $1" ;;
  esac
done

[[ -n "$TARGET_USER" ]] || { usage; die "--user is required"; }
id "$TARGET_USER" >/dev/null 2>&1 || die "User not found: $TARGET_USER"
[[ $EUID -eq 0 ]] || die "Run as root (use sudo)."

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
[[ -d "$TARGET_HOME" ]] || die "Home not found for $TARGET_USER: $TARGET_HOME"

log "Target user: $TARGET_USER ($TARGET_HOME)"
log "Repo dir:    $SCRIPT_DIR"
[[ "$DRY_RUN" -eq 1 ]] && warn "DRY RUN mode (no changes will be made)"

have() { command -v "$1" >/dev/null 2>&1; }

install_packages() {
  log "Updating xbps and installing packages"
  run xbps-install -Syu xbps || true
  run xbps-install -Syu

  local pkgs=()
  while IFS= read -r line; do
    [[ -z "$line" || "$line" == \#* ]] && continue
    pkgs+=("$line")
  done < "$SCRIPT_DIR/pkg/packages.txt"

  log "Installing ${#pkgs[@]} packages from pkg/packages.txt"
  run xbps-install -Sy "${pkgs[@]}" || {
    warn "Bulk install failed; retrying one-by-one to skip unavailable packages"
    for p in "${pkgs[@]}"; do
      run xbps-install -Sy "$p" || warn "Package not available/failed: $p"
    done
  }
}

enable_service() {
  local svc="$1"
  local src="/etc/sv/$svc"
  local dst="/var/service/$svc"
  if [[ ! -d "$src" ]]; then
    warn "Service not found, skipping: $svc ($src)"
    return 0
  fi
  if [[ -L "$dst" || -d "$dst" ]]; then
    log "Service already enabled: $svc"
  else
    log "Enabling service: $svc"
    run ln -s "$src" "$dst"
  fi
}

enable_services() {
  log "Enabling runit services"
  local services=(
    dbus
    elogind
    polkitd
    NetworkManager
    acpid
    chronyd
    keyd
    bluetoothd
    udevd
  )
  # enable whichever display manager exists (XFCE image may use lightdm)
  for dm in sddm lightdm gdm; do
    if [[ -d "/etc/sv/$dm" ]]; then
      services+=("$dm")
    fi
  done
  for svc in "${services[@]}"; do
    enable_service "$svc"
  done

  # avoid conflicting network stacks when using NetworkManager
  for svc in dhcpcd wpa_supplicant; do
    if [[ -e /var/service/$svc && ! -L /var/service/$svc ]]; then
      warn "Service /var/service/$svc is not a symlink; leaving it alone"
    elif [[ -L /var/service/$svc ]]; then
      log "Disabling conflicting network service: $svc"
      run rm -f "/var/service/$svc" || true
    fi
  done

  warn "sshd is NOT enabled by default. Enable manually if you want: sudo ln -s /etc/sv/sshd /var/service/"
}

install_keyd_system_conf() {
  log "Installing system keyd config"
  run mkdir -p /etc/keyd
  if [[ -f /etc/keyd/default.conf && "$DRY_RUN" -eq 0 ]]; then
    cp -a /etc/keyd/default.conf "/etc/keyd/default.conf.bak.$(date +%Y%m%d-%H%M%S)"
    log "Backed up existing /etc/keyd/default.conf"
  fi
  run install -m 0644 "$SCRIPT_DIR/configs/keyd-default.conf" /etc/keyd/default.conf
}

install_niri_session_fix() {
  log "Installing Void-safe niri session launcher (workaround for niri --session freeze on Void/elogind)"
  run install -d -m 0755 /usr/local/bin
  run install -m 0755 "$SCRIPT_DIR/configs/niri-session" /usr/local/bin/niri-session

  run install -d -m 0755 "$TARGET_HOME/bin"
  run install -m 0755 "$SCRIPT_DIR/configs/niri-session" "$TARGET_HOME/bin/niri-session"
  run chown "$TARGET_USER:$TARGET_USER" "$TARGET_HOME/bin/niri-session" || true

  # Also patch any lingering --session launcher in home
  for f in "$TARGET_HOME/bin/niri-session" "$TARGET_HOME/.local/bin/niri-session"; do
    if [[ -f "$f" ]] && grep -q -- '--session' "$f" && [[ "$DRY_RUN" -eq 0 ]]; then
      cp -a "$f" "$f.bak"
      install -m 0755 "$SCRIPT_DIR/configs/niri-session" "$f"
      chown "$TARGET_USER:$TARGET_USER" "$f" || true
    fi
  done

  # Install a Wayland session entry that uses the safe wrapper.
  # Packaged niri.desktop may use `niri --session`, which can freeze on Void.
  if [[ -d /usr/share/wayland-sessions ]] || [[ -d /usr/share/niri ]]; then
    run mkdir -p /usr/share/wayland-sessions
    if [[ -f /usr/share/wayland-sessions/niri.desktop && ! -f /usr/share/wayland-sessions/niri.desktop.pkg && "$DRY_RUN" -eq 0 ]]; then
      cp -a /usr/share/wayland-sessions/niri.desktop /usr/share/wayland-sessions/niri.desktop.pkg
    fi
    if [[ "$DRY_RUN" -eq 1 ]]; then
      echo "[dry-run] write /usr/share/wayland-sessions/niri.desktop (Exec=/usr/local/bin/niri-session)"
    else
      cat > /usr/share/wayland-sessions/niri.desktop <<'DESK'
[Desktop Entry]
Name=Niri (Void-safe)
Comment=A scrollable-tiling Wayland compositor (dbus-run-session, no --session)
Exec=/usr/local/bin/niri-session
Type=Application
DesktopNames=niri
DESK
    fi
  elif [[ "$DRY_RUN" -eq 1 ]]; then
    echo "[dry-run] would install /usr/share/wayland-sessions/niri.desktop if present"
  else
    warn "No /usr/share/wayland-sessions found; skipping .desktop install (run after niri package is installed)"
  fi

  # Safety: if any niri session file still contains --session, force-rewrite it.
  if [[ "$DRY_RUN" -eq 0 ]]; then
    for d in /usr/share/wayland-sessions /usr/local/share/wayland-sessions; do
      [[ -d "$d" ]] || continue
      for f in "$d"/niri*.desktop; do
        [[ -f "$f" ]] || continue
        if grep -q -- '--session' "$f" 2>/dev/null; then
          cp -a "$f" "$f.bak-voidfix" 2>/dev/null || true
          cat > "$f" <<'DESK'
[Desktop Entry]
Name=Niri (Void-safe)
Comment=A scrollable-tiling Wayland compositor (dbus-run-session, no --session)
Exec=/usr/local/bin/niri-session
Type=Application
DesktopNames=niri
DESK
        fi
      done
    done
  fi

  # Do not start/validate niri here; on Void it may try to open a TTY session.
  # Config comes from the known-good snapshot; verify session files instead.
  if grep -R -- '--session' /usr/share/wayland-sessions/niri*.desktop /usr/local/share/wayland-sessions/niri*.desktop >/dev/null 2>&1; then
    warn "A niri desktop entry still contains --session; login may freeze on Void."
  fi
}

ensure_groups() {
  log "Ensuring $TARGET_USER is in common desktop groups"
  local groups=(wheel audio video input network bluetooth storage lp scanner)
  for g in "${groups[@]}"; do
    if getent group "$g" >/dev/null 2>&1; then
      if id -nG "$TARGET_USER" | tr ' ' '\n' | grep -qx "$g"; then
        :
      else
        log "Adding $TARGET_USER to group: $g"
        run usermod -aG "$g" "$TARGET_USER" || true
      fi
    fi
  done
}

reassemble_chunks() {
  local prefix="$1" # e.g. payload/chunks/config-all.tar.gz.part-
  local out="$2"
  local first="${prefix}000"
  if [[ ! -f "$first" ]]; then
    return 1
  fi
  log "Reassembling $(basename "$out") from chunks"
  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "[dry-run] cat ${prefix}* > $out"
  else
    cat "${prefix}"* > "$out"
  fi
  return 0
}

download_payload_release() {
  local payload_dir="$SCRIPT_DIR/payload"
  local chunks_dir="$payload_dir/chunks"
  local marker="$payload_dir/.release-$PAYLOAD_RELEASE.ok"

  # already present
  if [[ -f "$chunks_dir/config-all.tar.gz.part-000" && -f "$chunks_dir/helium.AppImage.part-000" && -f "$payload_dir/nvim-config.tar.gz" ]]; then
    return 0
  fi
  [[ -f "$marker" ]] && return 0

  if ! have gh; then
    warn "gh (GitHub CLI) not found; cannot download payload release automatically"
    warn "Install github-cli or place payload in $payload_dir"
    return 1
  fi

  log "Downloading payload release $PAYLOAD_RELEASE from $PAYLOAD_REPO"
  run mkdir -p "$chunks_dir"
  local dl_dir="/tmp/void-setup-payload-dl"
  run rm -rf "$dl_dir"
  run mkdir -p "$dl_dir"

  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "[dry-run] sudo -u $TARGET_USER env HOME=$TARGET_HOME gh release download $PAYLOAD_RELEASE -R $PAYLOAD_REPO -D $dl_dir --clobber -p 'void-payload.tar.gz.part-*'"
    echo "[dry-run] reassemble and extract payload"
    return 0
  fi

  # Private repo: authenticate first as target user: gh auth login
  if ! sudo -u "$TARGET_USER" -H env HOME="$TARGET_HOME" gh auth status >/dev/null 2>&1; then
    warn "gh is not authenticated for $TARGET_USER. Run: gh auth login"
  fi
  if ! sudo -u "$TARGET_USER" -H env HOME="$TARGET_HOME" gh release download "$PAYLOAD_RELEASE" -R "$PAYLOAD_REPO" -D "$dl_dir" --clobber -p 'void-payload.tar.gz.part-*'; then
    err "Failed to download payload release. Make sure $TARGET_USER ran: gh auth login"
    rm -rf "$dl_dir"
    return 1
  fi

  local first="$dl_dir/void-payload.tar.gz.part-00"
  if [[ ! -f "$first" ]]; then
    # maybe single asset
    first="$dl_dir/void-payload.tar.gz"
    if [[ -f "$first" ]]; then
      log "Extracting payload archive"
      tar -xzf "$first" -C "$SCRIPT_DIR"
      touch "$marker"
      rm -rf "$dl_dir"
      return 0
    fi
    err "Payload download did not produce expected files in $dl_dir"
    return 1
  fi

  log "Reassembling payload archive"
  cat "$dl_dir"/void-payload.tar.gz.part-* > "$dl_dir/void-payload.tar.gz"
  log "Extracting payload archive"
  tar -xzf "$dl_dir/void-payload.tar.gz" -C "$SCRIPT_DIR"
  rm -rf "$dl_dir"
  touch "$marker"
}

restore_payload() {
  log "Restoring payload (config, bin scripts, local apps)"
  local payload="$SCRIPT_DIR/payload"

  if ! download_payload_release; then
    if [[ "$DO_PAYLOAD" -eq 1 ]]; then
      die "Payload download/extract failed. Run 'gh auth login' as $TARGET_USER, then rerun. Or use --no-payload."
    fi
  fi


  # Ensure dirs
  as_user mkdir -p "$TARGET_HOME/bin" "$TARGET_HOME/.local/bin" "$TARGET_HOME/.local/share" "$TARGET_HOME/.local/opt" "$TARGET_HOME/.config" "$TARGET_HOME/Pictures/Screenshots" "$TARGET_HOME/Projects"

  # Bin scripts
  if [[ -d "$payload/home/bin" ]]; then
    log "Copying ~/bin scripts"
    run cp -a "$payload/home/bin/." "$TARGET_HOME/bin/"
  fi
  if [[ -d "$payload/home/.local/bin" ]]; then
    log "Copying ~/.local/bin tools"
    run cp -a "$payload/home/.local/bin/." "$TARGET_HOME/.local/bin/"
  fi

  # Config archive (full, trimmed)
  local cfg_all_tmp="/tmp/void-setup-config-all.tar.gz"
  local cfg_desktop="$payload/config-desktop.tar.gz"
  if reassemble_chunks "$payload/chunks/config-all.tar.gz.part-" "$cfg_all_tmp"; then
    log "Extracting full config archive to $TARGET_HOME"
    if [[ "$DRY_RUN" -eq 0 ]]; then
      tar --no-same-owner --no-same-permissions -xzf "$cfg_all_tmp" -C "$TARGET_HOME"
      rm -f "$cfg_all_tmp"
    else
      echo "[dry-run] tar --no-same-owner --no-same-permissions -xzf $cfg_all_tmp -C $TARGET_HOME"
    fi
  elif [[ -f "$cfg_desktop" ]]; then
    log "Extracting desktop config archive to $TARGET_HOME"
    run tar --no-same-owner --no-same-permissions -xzf "$cfg_desktop" -C "$TARGET_HOME"
  else
    warn "No config archive found in payload (did payload download/extract succeed?)"
  fi

  # Never restore secret host tokens by accident
  if [[ -f "$TARGET_HOME/.config/opencode/service.json" ]]; then
    warn "opencode/service.json was present in payload; removing (contains secret) - recreate manually"
    run rm -f "$TARGET_HOME/.config/opencode/service.json"
  fi
  if [[ -f "$TARGET_HOME/.config/gh/hosts.yml" ]]; then
    warn "gh/hosts.yml was present; removing (may contain auth) - run 'gh auth login' instead"
    run rm -f "$TARGET_HOME/.config/gh/hosts.yml"
  fi

  # Nvim config (exact worktree snapshot) - overlay after config restore
  if [[ -f "$payload/nvim-config.tar.gz" ]]; then
    log "Restoring nvim config snapshot"
    as_user mkdir -p "$TARGET_HOME/.config/nvim"
    run tar --no-same-owner --no-same-permissions -xzf "$payload/nvim-config.tar.gz" -C "$TARGET_HOME/.config/nvim"
  fi

  # Local apps from chunks
  local helium_tmp="/tmp/void-setup-helium.AppImage"
  local herdr_tmp="/tmp/void-setup-herdr-app"
  local llama_cli_tmp="/tmp/void-setup-llama-cli"
  local llama_srv_tmp="/tmp/void-setup-llama-server"

  if reassemble_chunks "$payload/chunks/helium.AppImage.part-" "$helium_tmp"; then
    log "Installing Helium AppImage"
    run mkdir -p "$TARGET_HOME/.local/opt/helium"
    run install -m 0755 "$helium_tmp" "$TARGET_HOME/.local/opt/helium/helium.AppImage"
    [[ "$DRY_RUN" -eq 0 ]] && rm -f "$helium_tmp"
  fi

  if reassemble_chunks "$payload/chunks/herdr-app.part-" "$herdr_tmp"; then
    log "Installing herdr-app binary"
    run mkdir -p "$TARGET_HOME/.local/share/herdr-app"
    run install -m 0755 "$herdr_tmp" "$TARGET_HOME/.local/share/herdr-app/herdr-app"
    [[ "$DRY_RUN" -eq 0 ]] && rm -f "$herdr_tmp"
  fi

  if reassemble_chunks "$payload/chunks/llama-cli.part-" "$llama_cli_tmp"; then
    log "Installing llama-cli"
    run mkdir -p "$TARGET_HOME/.local/share/llama.cpp"
    run install -m 0755 "$llama_cli_tmp" "$TARGET_HOME/.local/share/llama.cpp/llama-cli"
    [[ "$DRY_RUN" -eq 0 ]] && rm -f "$llama_cli_tmp"
  fi
  # llama-server may be a small separate file/chunk
  if [[ -f "$payload/apps/llama-server" ]]; then
    run mkdir -p "$TARGET_HOME/.local/share/llama.cpp"
    run install -m 0755 "$payload/apps/llama-server" "$TARGET_HOME/.local/share/llama.cpp/llama-server"
  fi

  # Fix ownership
  log "Fixing ownership under $TARGET_HOME for restored files"
  run chown -R "$TARGET_USER:$TARGET_USER" "$TARGET_HOME/bin" "$TARGET_HOME/.local" "$TARGET_HOME/.config" || true

  # Recreate common local-bin symlinks for bundled apps
  as_user mkdir -p "$TARGET_HOME/.local/bin"
  [[ -x "$TARGET_HOME/.local/opt/helium/helium.AppImage" ]] && run ln -sfn "$TARGET_HOME/.local/opt/helium/helium.AppImage" "$TARGET_HOME/.local/bin/helium" || true
  [[ -x "$TARGET_HOME/.local/share/herdr-app/herdr-app" ]] && run ln -sfn "$TARGET_HOME/.local/share/herdr-app/herdr-app" "$TARGET_HOME/.local/bin/herdr-app" || true
  [[ -x "$TARGET_HOME/.local/share/llama.cpp/llama-cli" ]] && run ln -sfn "$TARGET_HOME/.local/share/llama.cpp/llama-cli" "$TARGET_HOME/.local/bin/llama-cli" || true
  [[ -x "$TARGET_HOME/.local/share/llama.cpp/llama-server" ]] && run ln -sfn "$TARGET_HOME/.local/share/llama.cpp/llama-server" "$TARGET_HOME/.local/bin/llama-server" || true
  [[ -x "$TARGET_HOME/.local/bin/herdr-core" ]] && run ln -sfn herdr-core "$TARGET_HOME/.local/bin/hc" || true

  # Ensure executables
  run chmod +x "$TARGET_HOME/bin/niri-session" "$TARGET_HOME/bin/tmux-sessionizer" 2>/dev/null || true
  for f in bt-classic-pair music-now music-tui obsidian t3 yt2mp3 gh uv uvx llama herdr-core; do
    [[ -f "$TARGET_HOME/.local/bin/$f" ]] && run chmod +x "$TARGET_HOME/.local/bin/$f" || true
  done
}

restore_dotfiles() {
  log "Restoring dotfiles bare repo (exact snapshot from payload if available)"
  local dotdir="$TARGET_HOME/.dotfiles"
  local payload_tar="$SCRIPT_DIR/payload/dotfiles.git.tar.gz"

  if [[ -d "$dotdir" ]]; then
    log "Dotfiles repo already exists at $dotdir"
  elif [[ -f "$payload_tar" ]]; then
    log "Extracting dotfiles bare repo from payload"
    if [[ "$DRY_RUN" -eq 0 ]]; then
      tar --no-same-owner -xzf "$payload_tar" -C "$TARGET_HOME"
    else
      echo "[dry-run] tar --no-same-owner -xzf $payload_tar -C $TARGET_HOME"
    fi
  else
    log "Cloning dotfiles from GitHub"
    as_user git clone --bare "$REPO_URL_DOTFILES" "$dotdir"
  fi

  local dotfiles_cmd=(git --git-dir="$dotdir" --work-tree="$TARGET_HOME")

  # Backup conflicts then checkout
  if [[ "$DRY_RUN" -eq 1 ]]; then
    as_user "${dotfiles_cmd[@]}" checkout || true
  else
    if as_user "${dotfiles_cmd[@]}" checkout 2>/tmp/dotfiles-checkout.err; then
      log "Dotfiles checkout complete"
    else
      warn "Dotfiles checkout had conflicts; backing up and retrying"
      local backup="$TARGET_HOME/dotfiles-backup-$(date +%Y%m%d-%H%M%S)"
      as_user mkdir -p "$backup"
      while IFS= read -r f; do
        [[ -z "$f" ]] && continue
        if as_user test -e "$TARGET_HOME/$f" || as_user test -L "$TARGET_HOME/$f"; then
          as_user mkdir -p "$backup/$(dirname "$f")"
          as_user mv "$TARGET_HOME/$f" "$backup/$f" || true
        fi
      done < <(awk '/^[[:space:]]/{gsub(/^[[:space:]]+/,""); print}' /tmp/dotfiles-checkout.err | grep -v '^$' || true)
      as_user "${dotfiles_cmd[@]}" checkout
      log "Conflicting files moved to $backup"
    fi
  fi

  as_user "${dotfiles_cmd[@]}" config --local status.showUntrackedFiles no || true
  as_user "${dotfiles_cmd[@]}" config --local remote.origin.url "$REPO_URL_DOTFILES" || true
}

restore_nvim_repo() {
  # optional: also make ~/.config/nvim a git repo pointing to origin (payload overlay gave exact files)
  local nvim_dir="$TARGET_HOME/.config/nvim"
  if [[ -d "$nvim_dir/.git" ]]; then
    log "nvim repo already exists"
    return 0
  fi
  if [[ -d "$nvim_dir" ]]; then
    log "Initializing nvim repo metadata (keeping existing files)"
    if [[ "$DRY_RUN" -eq 0 ]]; then
      as_user git -C "$nvim_dir" init >/dev/null 2>&1 || true
      as_user git -C "$nvim_dir" remote add origin "$REPO_URL_NVIM" 2>/dev/null || true
      as_user git -C "$nvim_dir" fetch origin main 2>/dev/null || true
      as_user git -C "$nvim_dir" branch -M main 2>/dev/null || true
      as_user git -C "$nvim_dir" reset --mixed origin/main 2>/dev/null || true
      # leave local files as-is (they are the exact snapshot)
    fi
  else
    as_user git clone "$REPO_URL_NVIM" "$nvim_dir" || true
  fi
}

install_themes_icons() {
  log "Installing bundled themes and cursor icons"
  run mkdir -p "$TARGET_HOME/.themes" "$TARGET_HOME/.icons"
  if [[ -d "$SCRIPT_DIR/assets/themes/Vague" && ! -d "$TARGET_HOME/.themes/Vague" ]]; then
    run cp -a "$SCRIPT_DIR/assets/themes/Vague" "$TARGET_HOME/.themes/Vague"
  fi
  for icon in everforest-cursors everforest-cursors-light; do
    if [[ -d "$SCRIPT_DIR/assets/icons/$icon" && ! -d "$TARGET_HOME/.icons/$icon" ]]; then
      run cp -a "$SCRIPT_DIR/assets/icons/$icon" "$TARGET_HOME/.icons/$icon"
    fi
  done
  run chown -R "$TARGET_USER:$TARGET_USER" "$TARGET_HOME/.themes" "$TARGET_HOME/.icons" || true
}

set_default_shell() {
  local zsh_path
  zsh_path="$(command -v zsh || true)"
  if [[ -z "$zsh_path" && -x /usr/bin/zsh ]]; then zsh_path=/usr/bin/zsh; fi
  [[ -z "$zsh_path" ]] && { warn "zsh not found"; return 0; }

  # ensure login shell is allowed (Void/sshd/login reject shells not in /etc/shells)
  if [[ -f /etc/shells ]] && ! grep -qxF "$zsh_path" /etc/shells; then
    log "Adding $zsh_path to /etc/shells"
    if [[ "$DRY_RUN" -eq 0 ]]; then
      echo "$zsh_path" >> /etc/shells
    else
      echo "[dry-run] echo $zsh_path >> /etc/shells"
    fi
  fi
  # common alternate path
  if [[ -x /usr/bin/zsh && -f /etc/shells ]] && ! grep -qxF /usr/bin/zsh /etc/shells && [[ "$DRY_RUN" -eq 0 ]]; then
    echo /usr/bin/zsh >> /etc/shells
  fi

  local current_shell
  current_shell="$(getent passwd "$TARGET_USER" | cut -d: -f7)"
  if [[ "$current_shell" == "$zsh_path" ]]; then
    log "Default shell already zsh for $TARGET_USER"
  else
    log "Setting default shell to zsh for $TARGET_USER"
    run chsh -s "$zsh_path" "$TARGET_USER" || warn "Could not change shell automatically"
  fi
}

setup_flatpak() {
  if have flatpak; then
    log "Adding Flathub remote (if missing)"
    run flatpak remote-add --if-not-exists flathub https://flathub.org/repo/flathub.flatpakrepo || true
  fi
}

configure_thinkpad_audio() {
  [[ "$DO_THINKPAD" -eq 1 ]] || return 0
  log "Configuring ThinkPad audio keys (ALSA) and Waybar volume module"

  # ThinkPad F1=mute, F2=volume down, F3=volume up, F4=mic mute.
  # PipeWire has no ALSA sink on this machine, so use ALSA directly.
  local niri_cfg="$TARGET_HOME/.config/niri/config.kdl"
  if [[ -f "$niri_cfg" && "$DRY_RUN" -eq 0 ]]; then
    python3 - "$niri_cfg" <<'PY'
import re, sys
p = sys.argv[1]
s = open(p).read()
binds = [
    ('F1', 'amixer -c 0 sset Master toggle'),
    ('F2', 'amixer -c 0 sset Master 5%-'),
    ('F3', 'amixer -c 0 sset Master 5%+'),
    ('F4', 'amixer -c 0 sset Capture toggle'),
]
for key, _ in binds:
    s = re.sub(r'^    ' + key + r'\s+allow-when-locked=true \{ spawn-sh "[^"]+"; \}\n', '', s, flags=re.M)
block = ''.join('    %-20s allow-when-locked=true { spawn-sh "%s"; }\n' % (k, v) for k, v in binds)
if '    XF86AudioMute' in s:
    s = s.replace('    XF86AudioMute', block + '    XF86AudioMute', 1)
else:
    s += '\n' + block
open(p, 'w').write(s)
PY
  fi

  local wb_cfg="$TARGET_HOME/.config/waybar/config.jsonc"
  if [[ -f "$wb_cfg" && "$DRY_RUN" -eq 0 ]]; then
    run install -m 0755 "$SCRIPT_DIR/configs/waybar-volume" "$TARGET_HOME/.local/bin/waybar-volume"
    run chown "$TARGET_USER:$TARGET_USER" "$TARGET_HOME/.local/bin/waybar-volume" || true
    python3 - "$wb_cfg" "$TARGET_HOME/.config/waybar/style.css" <<'PY'
import sys
cfg, css = sys.argv[1], sys.argv[2]
s = open(cfg).read()
s = s.replace('"modules-right": ["pulseaudio",', '"modules-right": ["custom/volume",', 1)
if '"custom/volume"' not in s:
    old = '''  "pulseaudio": {
    "format": "vol {volume}%",
    "format-muted": "muted",
    "tooltip-format": "{desc}"
  },'''
    new = '''  "custom/volume": {
    "format": "{text}",
    "tooltip-format": "{tooltip}",
    "return-type": "json",
    "interval": 2,
    "exec": "/home/leo/.local/bin/waybar-volume",
    "on-click": "/home/leo/.local/bin/waybar-volume toggle",
    "on-scroll-up": "/home/leo/.local/bin/waybar-volume up",
    "on-scroll-down": "/home/leo/.local/bin/waybar-volume down"
  },'''
    if old in s:
        s = s.replace(old, new, 1)
open(cfg, 'w').write(s)
c = open(css).read().replace('#pulseaudio', '#custom-volume')
open(css, 'w').write(c)
PY
  fi

  # pi wrapper must be a symlink so it resolves ~/.pi/agent correctly.
  if [[ -f "$TARGET_HOME/.pi/agent/bin/pi" && "$DRY_RUN" -eq 0 ]]; then
    run ln -sfn "$TARGET_HOME/.pi/agent/bin/pi" "$TARGET_HOME/.local/bin/pi"
  fi

  # Local llama.cpp server as a runit service (Void has no systemd).
  if [[ -d /etc/sv && -f "$TARGET_HOME/.local/bin/llama-server" && "$DRY_RUN" -eq 0 ]]; then
    run mkdir -p /etc/sv/llama-server
    run install -m 0755 "$SCRIPT_DIR/configs/llama-server-runit" /etc/sv/llama-server/run
    run ln -sfn /etc/sv/llama-server /etc/runit/runsvdir/default/llama-server
  fi
}

thinkpad_tweaks() {
  [[ "$DO_THINKPAD" -eq 1 ]] || { warn "Skipping ThinkPad tweaks"; return 0; }
  log "Applying ThinkPad-friendly tweaks"
  # TLP for battery life
  if [[ -d /etc/sv/tlp ]]; then
    enable_service tlp
  fi
  # Common ThinkPad modules/services are fine with defaults on Void; firmware already installed.
  # Fix niri output config reminder only (don't auto-edit blindly).
  warn "Remember to edit ~/.config/niri/config.kdl output block for the ThinkPad display (current config has old monitor names)."
}

make_xdg_runtime_note() {
  # Void uses elogind; make sure it's enabled (done above). Also ensure XDG_RUNTIME_DIR behavior is sane.
  :
}

post_install_notes() {
  cat <<EOF

========================================
 Setup finished
========================================

What was restored:
  - packages (xbps) + services (runit)
  - system keyd config (/etc/keyd/default.conf)
  - full ~/.config snapshot (caches/secrets excluded) including nvim config
  - dotfiles bare repo (~/.dotfiles) restored and checked out
  - ~/bin and ~/.local/bin scripts/binaries from this repo
  - Helium/herdr-app/llama local app payloads
  - Vague theme + Everforest cursors

IMPORTANT manual steps:
  1. Reboot.
  2. Log in via SDDM and choose the **Niri (Void-safe)** session (or run ~/bin/niri-session from a TTY).
  3. Wi-Fi: nmtui
  4. Audio: F1 mute, F2 volume down, F3 volume up, F4 mic mute (ALSA);
     Waybar shows the same volume. PipeWire ALSA sink is unavailable here.
  5. Edit ~/.config/niri/config.kdl output names/positions for the ThinkPad screen.
  6. If brightness/media keys behave oddly on ThinkPad, check /sys/class/backlight and adjust niri binds.

If niri freezes on login (Void bug): make sure you are NOT using `niri --session`.
This setup installs /usr/local/bin/niri-session (dbus-run-session wrapper) and a matching Wayland session entry.

Secrets / auth (not stored in repo):
  - Recreate ~/.config/opencode/service.json manually if needed.
  - Run: gh auth login
  - Copy SSH/GPG keys if you use them (~/.ssh, ~/.gnupg).

Optional:
  - sudo ln -s /etc/sv/sshd /var/service/
  - flatpak install flathub md.obsidian.Obsidian
  - Reinstall any extra local tools not included in payload (t3 uses ~/.t3 runtime; pi uses ~/.pi).

Repo: $SCRIPT_DIR
EOF
}

main() {
  if [[ "$DO_PACKAGES" -eq 1 ]]; then install_packages; else warn "Skipping packages"; fi
  if [[ "$DO_SERVICES" -eq 1 ]]; then enable_services; install_keyd_system_conf; else warn "Skipping services/keyd"; fi
  ensure_groups
  setup_flatpak
  # Restore dotfiles repo first, then payload config (payload contains exact current files)
  if [[ "$DO_DOTFILES" -eq 1 ]]; then restore_dotfiles; else warn "Skipping dotfiles repo setup"; fi
  if [[ "$DO_PAYLOAD" -eq 1 ]]; then restore_payload; else warn "Skipping payload restore"; fi
  if [[ "$DO_DOTFILES" -eq 1 ]]; then restore_nvim_repo; fi
  install_themes_icons
  set_default_shell
  install_niri_session_fix
  configure_thinkpad_audio
  thinkpad_tweaks
  post_install_notes
}

main "$@"
