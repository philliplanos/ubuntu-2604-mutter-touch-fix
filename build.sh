#!/usr/bin/env bash
# Build Ubuntu 26.04 (Resolute) Mutter packages with the upstream GNOME fix for
# the touchscreen NULL-dereference crash (GNOME mutter#4871, MR !5375, commit 13ed6cae).
#
# The build runs inside an ubuntu:26.04 container (Podman or Docker), so nothing
# is installed on the host except the container engine. Output .debs and
# SHA256SUMS are written to ./dist next to this script.
#
# Usage:
#   ./build.sh
#
# Environment variables (all optional):
#   ENGINE          podman or docker (default: whichever is installed, podman first)
#   IMAGE           container image (default: docker.io/library/ubuntu:26.04)
#   MUTTER_VERSION  Ubuntu source version to patch (default: 50.1-0ubuntu2.6)
#   LOCAL_SUFFIX    local version suffix (default: touchfix1 -> 50.1-0ubuntu2.6+touchfix1)
#   OUT_DIR         where to put the .debs (default: ./dist)
#   JOBS            parallel build jobs (default: container's CPU count)
#   ALLOW_OTHER_VERSION=1  build even if the archive no longer offers MUTTER_VERSION
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PATCH="$HERE/patches/mr5375-13ed6cae.patch"
IMAGE="${IMAGE:-docker.io/library/ubuntu:26.04}"
MUTTER_VERSION="${MUTTER_VERSION:-50.1-0ubuntu2.6}"
LOCAL_SUFFIX="${LOCAL_SUFFIX:-touchfix1}"
OUT_DIR="${OUT_DIR:-$HERE/dist}"

die() { echo "error: $*" >&2; exit 1; }

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
  sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'
  exit 0
fi

if [ -n "${ENGINE:-}" ]; then
  command -v "$ENGINE" >/dev/null 2>&1 || die "ENGINE=$ENGINE not found"
elif command -v podman >/dev/null 2>&1; then
  ENGINE=podman
elif command -v docker >/dev/null 2>&1; then
  ENGINE=docker
else
  die "neither podman nor docker found; install one, or set ENGINE"
fi

[ -f "$PATCH" ] || die "missing $PATCH"
[[ "$LOCAL_SUFFIX" =~ ^[a-z0-9.+~]+$ ]] || die "LOCAL_SUFFIX may only contain a-z 0-9 . + ~"
case "$MUTTER_VERSION" in
  *+*) die "MUTTER_VERSION must be a plain Ubuntu version without a local suffix" ;;
esac

mkdir -p "$OUT_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"

echo "== Engine:  $ENGINE"
echo "== Image:   $IMAGE"
echo "== Source:  mutter $MUTTER_VERSION"
echo "== Output:  $MUTTER_VERSION+$LOCAL_SUFFIX -> $OUT_DIR"

"$ENGINE" run --rm -i \
  -v "$HERE:/src:ro" \
  -v "$OUT_DIR:/out" \
  -e MUTTER_VERSION="$MUTTER_VERSION" \
  -e LOCAL_SUFFIX="$LOCAL_SUFFIX" \
  -e JOBS="${JOBS:-}" \
  -e ALLOW_OTHER_VERSION="${ALLOW_OTHER_VERSION:-0}" \
  "$IMAGE" bash -s <<'CONTAINER_SCRIPT'
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

echo "== Enabling deb-src and installing build tools"
sed -i -E 's/^Types:[[:space:]]*deb[[:space:]]*$/Types: deb deb-src/' /etc/apt/sources.list.d/ubuntu.sources
if [ -f /etc/apt/sources.list ]; then
  sed -i -E 's/^deb /deb-src /' /etc/apt/sources.list || true
fi
apt-get update -qq
apt-get install -y -qq --no-install-recommends \
  build-essential dpkg-dev devscripts quilt fakeroot ca-certificates >/dev/null

avail="$(apt-cache madison mutter | awk -v v="$MUTTER_VERSION" '$3 == v {print $3; exit}')"
if [ -z "$avail" ]; then
  echo "mutter $MUTTER_VERSION is not available from the archive. Available:" >&2
  apt-cache madison mutter >&2 || true
  if [ "$ALLOW_OTHER_VERSION" != 1 ]; then
    echo "Refusing to build a different version. Set ALLOW_OTHER_VERSION=1 to build the newest available instead." >&2
    exit 1
  fi
  MUTTER_VERSION="$(apt-cache madison mutter | awk 'NR==1 {print $3}')"
  echo "ALLOW_OTHER_VERSION=1: building mutter $MUTTER_VERSION instead" >&2
fi

work="$(mktemp -d)"
cd "$work"
echo "== Downloading mutter $MUTTER_VERSION source"
apt-get source --download-only "mutter=$MUTTER_VERSION" >/dev/null
apt-get build-dep -y -qq "mutter=$MUTTER_VERSION" >/dev/null
apt-get source "mutter=$MUTTER_VERSION" >/dev/null

srcdir="$(find "$work" -maxdepth 1 -type d -name 'mutter-*' | head -1)"
[ -n "$srcdir" ] || { echo "source directory not found" >&2; exit 1; }
cd "$srcdir"

if grep -q 'Do-not-crash-on-empty-focus-surface' debian/patches/series || \
   awk '/^touch_can_grab_surface \(/ {f=1} f && /!touch_info->focus_surface/ {found=1} f && /^}/ {f=0} END {exit !found}' src/wayland/meta-wayland-touch.c; then
  echo "mutter $MUTTER_VERSION already contains the fix; nothing to patch." >&2
  exit 2
fi

echo "== Adding upstream patch"
pname="wayland-touch-Do-not-crash-on-empty-focus-surface.patch"
cp /src/patches/mr5375-13ed6cae.patch "debian/patches/$pname"
echo "$pname" >> debian/patches/series

newver="$MUTTER_VERSION+$LOCAL_SUFFIX"
# Prepend a changelog entry by hand: dch prompts on warnings and would read
# the rest of this script from stdin.
changelog_entry="$(mktemp)"
{
  echo "mutter ($newver) resolute; urgency=medium"
  echo
  echo "  * Apply upstream fix for the touchscreen NULL focus surface crash"
  echo "    (GNOME mutter#4871 / MR !5375, commit 13ed6cae; Ubuntu LP #2169630)."
  echo
  echo " -- Ubuntu 26.04 Mutter touch fix <noreply@localhost>  $(date -R)"
  echo
  cat debian/changelog
} > "$changelog_entry"
mv "$changelog_entry" debian/changelog
head -5 debian/changelog

echo "== Building"
export DEB_BUILD_OPTIONS="nocheck${JOBS:+ parallel=$JOBS}"
dpkg-buildpackage -b -uc -us

echo "== Collecting runtime packages"
arch="$(dpkg-architecture -qDEB_HOST_ARCH)"
rm -f /out/*"+$LOCAL_SUFFIX"*.deb /out/*"+$LOCAL_SUFFIX"*.ddeb /out/SHA256SUMS
cp -v "$work"/*"+$LOCAL_SUFFIX"_*.deb /out/ 2>/dev/null || true
rm -f /out/*dbgsym*.ddeb
cd /out
sha256sum ./*"+$LOCAL_SUFFIX"_*.deb > SHA256SUMS
echo "== Built packages ($arch):"
cat SHA256SUMS
CONTAINER_SCRIPT

echo
echo "Done. Packages are in $OUT_DIR"
echo "Install with: sudo bash $HERE/install.sh"
