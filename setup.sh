#!/usr/bin/env bash
set -euo pipefail

# Void ThinkPad bootstrap (Leo)
# Usage: sudo ./setup.sh --user <name> [--no-packages] [--no-services] [--no-dotfiles] [--dry-run]

REPO_URL_DOTFILES="https://github.com/LeoVera-dev/dotfiles.git"
REPO_URL_NVIM="https://github.com/LeoVera-dev/nvim"

TARGET_USER=""
DO_PACKAGES=1
DO_SERVICES=1
DO_DOTFILES=1
DRY_RUN=0

log()  { printf "\033[1;32m==>\033[0m %s\n" "$*"; }
warn() { printf "\033[1;33m[warn]\033[0m %s\n" "$*"; }
err()  { printf "\033[1;31m[err]\033[0m %s\n" "$*" >&2; }
die()  { err "$*"; exit 1; }

run() {
  if [[ "$DRY_RUN" -eq 1 ]]; then
    printf "[dry-run]"
    printf " %q" "$@"
    printf "\n"
  else
    "$@"
  fi
}

as_user() {
  if [[ "$DRY_RUN" -eq 1 ]]; then
    printf "[dry-run] as %s:" "$TARGET_USER"
    printf " %q" "$@"
    printf "\n"
  else
    sudo -u "$TARGET_USER" -H "$@"
  fi
}

usage() {
  cat <<'USAGE'
Usage: sudo ./setup.sh --user <name> [options]

Options:
  --user <name>     Target desktop user (required)
  --no-packages     Skip package installation
  --no-services     Skip runit service enabling
  --no-dotfiles     Skip dotfiles/nvim/theme restore
  --dry-run         Show actions without making changes
  -h, --help        Show this help
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --user) TARGET_USER="${2:-}"; shift 2 ;;
    --no-packages) DO_PACKAGES=0; shift ;;
    --no-services) DO_SERVICES=0; shift ;;
    --no-dotfiles) DO_DOTFILES=0; shift ;;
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
  # Install in one go; missing package names will be reported by xbps.
  run xbps-install -Sy "${pkgs[@]}"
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
    NetworkManager
    acpid
    chronyd
    keyd
    bluetoothd
    udevd
    sddm
  )
  for svc in "${services[@]}"; do
    enable_service "$svc"
  done

  # polkit agent is launched by niri (see config); no separate service needed.
  # tlp is installed but left for the user to enable deliberately.
  warn "Not enabling tlp automatically. Enable if you want: sudo ln -s /etc/sv/tlp /var/service/"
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

ensure_groups() {
  log "Ensuring $TARGET_USER is in common desktop groups"
  local groups=(wheel audio video input network bluetooth)
  for g in "${groups[@]}"; do
    if getent group "$g" >/dev/null 2>&1; then
      if id -nG "$TARGET_USER" | tr ' ' '\n' | grep -qx "$g"; then
        :
      else
        log "Adding $TARGET_USER to group: $g"
        run usermod -aG "$g" "$TARGET_USER"
      fi
    fi
  done
}

restore_dotfiles() {
  log "Restoring dotfiles bare repo"
  local dotdir="$TARGET_HOME/.dotfiles"
  local dotfiles_cmd=(git --git-dir="$dotdir" --work-tree="$TARGET_HOME")

  if [[ ! -d "$dotdir" ]]; then
    as_user git clone --bare "$REPO_URL_DOTFILES" "$dotdir"
  else
    log "Dotfiles repo already exists at $dotdir"
  fi

  # Try checkout; if it fails due to existing files, back them up and retry.
  if [[ "$DRY_RUN" -eq 1 ]]; then
    as_user "${dotfiles_cmd[@]}" checkout || true
  else
    if as_user "${dotfiles_cmd[@]}" checkout 2>/tmp/dotfiles-checkout.err; then
      log "Dotfiles checkout complete"
    else
      warn "Dotfiles checkout reported conflicts; backing up existing files and retrying"
      local backup="$TARGET_HOME/dotfiles-backup-$(date +%Y%m%d-%H%M%S)"
      as_user mkdir -p "$backup"
      # Extract conflicting file list from git checkout error
      while IFS= read -r f; do
        [[ -z "$f" ]] && continue
        # only keep paths that look like files/dirs in home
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

restore_nvim() {
  log "Restoring nvim config"
  local nvim_dir="$TARGET_HOME/.config/nvim"
  if [[ -d "$nvim_dir/.git" ]]; then
    log "nvim repo already exists at $nvim_dir"
  elif [[ -e "$nvim_dir" ]]; then
    warn "$nvim_dir exists but is not a git repo; leaving it alone"
  else
    as_user mkdir -p "$TARGET_HOME/.config"
    as_user git clone "$REPO_URL_NVIM" "$nvim_dir"
  fi
}

install_themes_icons() {
  log "Installing bundled themes and cursor icons"
  run mkdir -p "$TARGET_HOME/.themes" "$TARGET_HOME/.icons"

  # Vague GTK theme
  if [[ -d "$TARGET_HOME/.themes/Vague" ]]; then
    log "Theme already present: Vague"
  else
    run cp -a "$SCRIPT_DIR/assets/themes/Vague" "$TARGET_HOME/.themes/Vague"
  fi

  # Everforest cursors
  for icon in everforest-cursors everforest-cursors-light; do
    if [[ -d "$TARGET_HOME/.icons/$icon" ]]; then
      log "Icon theme already present: $icon"
    else
      run cp -a "$SCRIPT_DIR/assets/icons/$icon" "$TARGET_HOME/.icons/$icon"
    fi
  done

  run chown -R "$TARGET_USER:$TARGET_USER" "$TARGET_HOME/.themes" "$TARGET_HOME/.icons"
}

ensure_user_dirs() {
  log "Ensuring common user directories"
  as_user mkdir -p "$TARGET_HOME/Pictures/Screenshots" "$TARGET_HOME/Projects" "$TARGET_HOME/bin" "$TARGET_HOME/.local/bin"
  # make tracked bin scripts executable if present
  if [[ -f "$TARGET_HOME/bin/niri-session" ]]; then run chmod +x "$TARGET_HOME/bin/niri-session"; fi
  if [[ -f "$TARGET_HOME/bin/tmux-sessionizer" ]]; then run chmod +x "$TARGET_HOME/bin/tmux-sessionizer"; fi
}

set_default_shell() {
  local zsh_path
  zsh_path="$(command -v zsh || true)"
  if [[ -z "$zsh_path" ]]; then
    warn "zsh not found; skipping default shell change"
    return 0
  fi
  local current_shell
  current_shell="$(getent passwd "$TARGET_USER" | cut -d: -f7)"
  if [[ "$current_shell" == "$zsh_path" ]]; then
    log "Default shell already zsh for $TARGET_USER"
  else
    log "Setting default shell to zsh for $TARGET_USER"
    run chsh -s "$zsh_path" "$TARGET_USER" || warn "Could not change shell automatically; run: chsh -s $zsh_path $TARGET_USER"
  fi
}

post_install_notes() {
  cat <<EOF

========================================
 Setup finished (mostly)
========================================

Next steps (manual / important):
  1. Reboot.
  2. Log in via SDDM and pick the niri session (or run ~/bin/niri-session from a TTY).
  3. Connect Wi-Fi: nmtui
  4. Check audio: wpctl status    (PipeWire is spawned by niri config)
  5. Check brightness/bluetooth/touchpad on the ThinkPad.

Secrets & personal data (copy securely, NOT in git):
  - ~/.ssh/
  - ~/.gnupg/
  - ~/.config/opencode/service.json   (contains password; intentionally not tracked)

Personal tools to reinstall (were in ~/.local/bin):
  - t3, gh, uv/uvx, pi, herdr-app/herdr-core, helium, etc.

Niri/monitor note:
  - Edit ~/.config/niri/config.kdl output names/positions for the ThinkPad display.
  - The config currently references the old monitor/laptop output IDs.

Optional:
  - Enable TLP for battery: sudo ln -s /etc/sv/tlp /var/service/
  - Flatpak: flatpak remote-add --if-not-exists flathub https://flathub.org/repo/flathub.flatpakrepo
  - Obsidian: flatpak install flathub md.obsidian.Obsidian

If dotfiles checkout conflicted, backups were moved to:
  $TARGET_HOME/dotfiles-backup-<timestamp>/
EOF
}

main() {
  if [[ "$DO_PACKAGES" -eq 1 ]]; then install_packages; else warn "Skipping packages"; fi
  if [[ "$DO_SERVICES" -eq 1 ]]; then enable_services; install_keyd_system_conf; else warn "Skipping services/keyd"; fi
  ensure_groups
  if [[ "$DO_DOTFILES" -eq 1 ]]; then
    restore_dotfiles
    restore_nvim
    install_themes_icons
    ensure_user_dirs
    set_default_shell
  else
    warn "Skipping dotfiles/nvim/themes"
  fi
  post_install_notes
}

main "$@"
