#!/usr/bin/env bash
# Remove the locally patched Mutter and go back to Ubuntu's packages.
# Restores the versions recorded by install.sh when they are still available;
# otherwise installs the version currently offered by the Ubuntu archive.
# Does not restart the session.
#
# Usage: sudo bash revert.sh
set -euo pipefail

STATE_DIR=/var/lib/mutter-touchfix
RUNTIME_PKGS=(libmutter-18-0 gir1.2-mutter-18 mutter-common mutter-common-bin mutter)

die() { echo "error: $*" >&2; exit 1; }

if [ "$(id -u)" -ne 0 ]; then
  die "please run as root: sudo bash $0"
fi

apt-get update -qq || echo "warning: apt-get update failed; using cached package lists" >&2

# Newest version offered by the configured apt sources. Unlike the "Candidate"
# line of apt-cache policy, this ignores a locally installed version that is
# newer than anything in the archive (which is exactly our patched build).
candidate() { apt-cache madison "$1" | awk 'NR == 1 {print $3}'; }

ARGS=()
for p in "${RUNTIME_PKGS[@]}"; do
  st="$(dpkg-query -W -f='${db:Status-Status}' "$p" 2>/dev/null || true)"
  [ "$st" = "installed" ] || continue
  cur="$(dpkg-query -W -f='${Version}' "$p")"
  cand="$(candidate "$p")"
  prev=""
  if [ -f "$STATE_DIR/previous-versions.txt" ]; then
    prev="$(awk -v p="$p" '$1 == p {print $2}' "$STATE_DIR/previous-versions.txt")"
  fi

  target=""
  # If Ubuntu now offers something newer than what is installed, take that.
  if [ -n "$cand" ] && dpkg --compare-versions "$cand" gt "$cur"; then
    target="$cand"
  elif [ -n "$prev" ] && apt-cache madison "$p" | awk '{print $3}' | grep -qx "$prev"; then
    target="$prev"
  elif [ -n "$cand" ] && [ "$cand" != "(none)" ]; then
    target="$cand"
  fi
  [ -n "$target" ] || die "cannot find an Ubuntu version of $p to restore"
  echo "$p: $cur -> $target"
  ARGS+=("$p=$target")
done

[ "${#ARGS[@]}" -gt 0 ] || die "none of the Mutter runtime packages are installed"

DEBIAN_FRONTEND=noninteractive apt-get install -y --allow-downgrades "${ARGS[@]}"

echo "== Installed versions"
for p in "${RUNTIME_PKGS[@]}"; do
  st="$(dpkg-query -W -f='${db:Status-Status}' "$p" 2>/dev/null || true)"
  [ "$st" = "installed" ] || continue
  echo "$p $(dpkg-query -W -f='${Version}' "$p")"
done
rm -f "$STATE_DIR/previous-versions.txt"
rmdir "$STATE_DIR" 2>/dev/null || true

echo
echo "Done. Log out and back in, or power off, wait ~30 seconds, and power on."
