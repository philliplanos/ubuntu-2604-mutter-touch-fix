#!/usr/bin/env bash
# Install the patched Mutter packages built by build.sh (default: ./dist).
# Records the versions installed beforehand in /var/lib/mutter-touchfix so
# revert.sh can restore exactly those. Does not restart the session.
#
# Usage: sudo bash install.sh [DEB_DIR]
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEB_DIR="${1:-${DEB_DIR:-$HERE/dist}}"
STATE_DIR=/var/lib/mutter-touchfix
RUNTIME_PKGS=(libmutter-18-0 gir1.2-mutter-18 mutter-common mutter-common-bin mutter)

die() { echo "error: $*" >&2; exit 1; }

if [ "$(id -u)" -ne 0 ]; then
  die "please run as root: sudo bash $0"
fi

[ -d "$DEB_DIR" ] || die "package directory not found: $DEB_DIR (run ./build.sh first)"
DEB_DIR="$(cd "$DEB_DIR" && pwd)"

. /etc/os-release
if [ "${ID:-}" != "ubuntu" ] || [ "${VERSION_ID:-}" != "26.04" ]; then
  die "these packages are built for Ubuntu 26.04 (found ${PRETTY_NAME:-unknown})"
fi

# Find the patched version from the libmutter package in DEB_DIR.
mapfile -t libdebs < <(find "$DEB_DIR" -maxdepth 1 -name 'libmutter-18-0_*+*_*.deb' | sort -u)
[ "${#libdebs[@]}" -ge 1 ] || die "no patched libmutter-18-0 .deb found in $DEB_DIR"
[ "${#libdebs[@]}" -eq 1 ] || die "more than one patched libmutter-18-0 .deb in $DEB_DIR; keep only one build there"
NEW_VER="$(dpkg-deb -f "${libdebs[0]}" Version)"
echo "== Patched version: $NEW_VER"

if [ -f "$DEB_DIR/SHA256SUMS" ]; then
  echo "== Checking SHA256SUMS"
  (cd "$DEB_DIR" && sha256sum -c --quiet SHA256SUMS)
fi

# Only touch runtime packages that are currently installed.
PKGS=()
DEBS=()
for p in "${RUNTIME_PKGS[@]}"; do
  st="$(dpkg-query -W -f='${db:Status-Status}' "$p" 2>/dev/null || true)"
  [ "$st" = "installed" ] || continue
  f="$(find "$DEB_DIR" -maxdepth 1 -name "${p}_${NEW_VER}_*.deb" | head -1)"
  [ -n "$f" ] || die "missing ${p}_${NEW_VER}_*.deb in $DEB_DIR"
  PKGS+=("$p")
  DEBS+=("$f")
done
[ "${#PKGS[@]}" -gt 0 ] || die "none of the Mutter runtime packages are installed"

cur="$(dpkg-query -W -f='${Version}' libmutter-18-0)"
if dpkg --compare-versions "$cur" ge "$NEW_VER"; then
  die "installed libmutter-18-0 $cur is already the same as or newer than $NEW_VER; nothing to do"
fi

mkdir -p "$STATE_DIR"
if [ ! -f "$STATE_DIR/previous-versions.txt" ]; then
  : > "$STATE_DIR/previous-versions.txt"
  for p in "${PKGS[@]}"; do
    echo "$p $(dpkg-query -W -f='${Version}' "$p")" >> "$STATE_DIR/previous-versions.txt"
  done
  echo "== Saved previous versions:"
  cat "$STATE_DIR/previous-versions.txt"
fi

echo "== Installing"
DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${DEBS[@]}"

echo "== Installed versions"
ok=1
for p in "${PKGS[@]}"; do
  v="$(dpkg-query -W -f='${Version}' "$p")"
  echo "$p $v"
  [ "$v" = "$NEW_VER" ] || ok=0
done
[ "$ok" -eq 1 ] || die "not all packages are at $NEW_VER"

echo
echo "Done. The running session still uses the old Mutter."
echo "Log out and back in, or power off, wait ~30 seconds, and power on."
echo "To undo: sudo bash $HERE/revert.sh"
