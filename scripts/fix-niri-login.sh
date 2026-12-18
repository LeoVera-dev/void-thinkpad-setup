#!/usr/bin/env bash
set -euo pipefail
# Run as root from a TTY if SDDM login hangs/freezes after selecting Niri on Void.
# Fixes the known Void issue: niri --session can freeze with elogind/no systemd.

if [[ $EUID -ne 0 ]]; then
  echo "Run as root: sudo ./scripts/fix-niri-login.sh" >&2
  exit 1
fi

install -d -m 0755 /usr/local/bin
cat > /usr/local/bin/niri-session <<'SH'
#!/bin/sh
export XCURSOR_THEME="${XCURSOR_THEME:-everforest-cursors}"
export XCURSOR_SIZE="${XCURSOR_SIZE:-24}"
export XDG_SESSION_TYPE=wayland
export XDG_CURRENT_DESKTOP=niri
export XDG_SESSION_DESKTOP=niri
exec dbus-run-session -- /usr/bin/niri "$@"
SH
chmod 755 /usr/local/bin/niri-session

install -d -m 0755 /usr/share/wayland-sessions
if [[ -f /usr/share/wayland-sessions/niri.desktop && ! -f /usr/share/wayland-sessions/niri.desktop.pkg ]]; then
  cp -a /usr/share/wayland-sessions/niri.desktop /usr/share/wayland-sessions/niri.desktop.pkg
fi
cat > /usr/share/wayland-sessions/niri.desktop <<'DESK'
[Desktop Entry]
Name=Niri (Void-safe)
Comment=A scrollable-tiling Wayland compositor (dbus-run-session, no --session)
Exec=/usr/local/bin/niri-session
Type=Application
DesktopNames=niri
DESK

# also patch any other niri*.desktop files containing --session
for d in /usr/share/wayland-sessions /usr/local/share/wayland-sessions; do
  [ -d "$d" ] || continue
  for f in "$d"/niri*.desktop; do
    [ -f "$f" ] || continue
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

# enable core services if present
for svc in dbus elogind NetworkManager sddm lightdm gdm; do
  if [ -d "/etc/sv/$svc" ]; then
    ln -sf "/etc/sv/$svc" "/var/service/$svc" || true
  fi
done

echo "Installed /usr/local/bin/niri-session and patched niri session desktop entries"
echo "Enabled (if present): dbus elogind NetworkManager and your display manager"
echo "Reboot recommended. Or restart your display manager service."
