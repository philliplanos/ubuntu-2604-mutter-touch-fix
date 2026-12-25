# Ubuntu 26.04 Mutter touchscreen crash fix

Unofficial, reproducible rebuild of Ubuntu 26.04 LTS (Resolute) **Mutter 50.1**
with the upstream GNOME fix for a GNOME Shell crash triggered by touch input.

This is a temporary workaround until Ubuntu ships the fix in an official
stable-release update (SRU). It is not an Ubuntu or GNOME release.

## The bug

On Ubuntu 26.04 with GNOME Shell 50.1 on Wayland, certain touch interactions
make `gnome-shell` crash with a `SIGSEGV`. The session ends and you are dropped
back to the login screen.

The crash is a NULL-pointer dereference in `touch_can_grab_surface()`
(`src/wayland/meta-wayland-touch.c`, around line 659). That function reads
`touch_info->focus_surface->surface` without checking whether
`touch_info->focus_surface` is NULL.

One way to hit it on a touchscreen is dragging a window by its titlebar with a
finger. The Launchpad report also describes it during touch tab drag-and-drop
in browsers (`xdg-toplevel-drag`) and during touch-initiated window activation.

## The fix (upstream)

The fix is a one-line NULL check by Alessandro Astone:

```c
if (!touch_info->focus_surface)
  return FALSE;
```

- Upstream bug: [GNOME mutter#4871](https://gitlab.gnome.org/GNOME/mutter/-/work_items/4871)
- Upstream merge request: [GNOME mutter!5375](https://gitlab.gnome.org/GNOME/mutter/-/merge_requests/5375), "wayland/touch: Do not crash on empty focus surface"
- Upstream commit: [`13ed6cae`](https://gitlab.gnome.org/GNOME/mutter/-/commit/13ed6caed4580d6d1ee8812a4d180ea8b5035ddc), released in Mutter 51.2
- Ubuntu bug: [Launchpad #2169630](https://bugs.launchpad.net/ubuntu/+source/mutter/+bug/2169630). As of 2026-12-24, the Resolute (26.04) task is still Triaged, and the newest 26.04 package, `50.1-0ubuntu2.6`, does not contain the fix.

`patches/mr5375-13ed6cae.patch` is an unmodified copy of that upstream commit.

## Tested on

| | |
|---|---|
| Device | Microsoft Surface Pro 6 (Intel Core i5-8250U) |
| OS | Ubuntu 26.04.1 LTS (Resolute), GNOME Shell 50.1, Wayland |
| Kernel | linux-surface `7.3.10-1-surface` |
| Touch daemon | iptsd 3.1.2 |
| Base package | `mutter 50.1-0ubuntu2.6` |
| Result | After installing the patched packages and logging out and back in, touch no longer crashes the session, including dragging a window by its titlebar with a finger. |

The crash is in Mutter, not in the linux-surface kernel or iptsd.

## Build

You need Podman or Docker and a network connection. The build runs entirely
inside an `ubuntu:26.04` container and does not install anything on the host.

```bash
git clone <this-repository-url>
cd ubuntu-2604-mutter-touch-fix
bash build.sh
```

`build.sh`:

1. starts an `ubuntu:26.04` container (Podman if installed, otherwise Docker);
2. enables `deb-src` and downloads the Ubuntu source package `mutter=50.1-0ubuntu2.6`;
3. adds `patches/mr5375-13ed6cae.patch` to `debian/patches/series` and adds a changelog entry for `50.1-0ubuntu2.6+touchfix1`;
4. builds the binary packages with `dpkg-buildpackage -b` (tests skipped);
5. copies the `.deb` files and a `SHA256SUMS` file to `./dist`.

Optional environment variables:

| Variable | Default | Meaning |
|---|---|---|
| `ENGINE` | `podman`, else `docker` | Container engine to use |
| `IMAGE` | `docker.io/library/ubuntu:26.04` | Build image |
| `MUTTER_VERSION` | `50.1-0ubuntu2.6` | Ubuntu source version to patch |
| `LOCAL_SUFFIX` | `touchfix1` | Local version suffix |
| `OUT_DIR` | `./dist` | Output directory |
| `JOBS` | container CPU count | Parallel build jobs |
| `ALLOW_OTHER_VERSION=1` | unset | Build the newest archive version if `MUTTER_VERSION` is no longer available |

The build stops if the downloaded source already contains the fix.

## Install

On the Ubuntu 26.04 machine:

```bash
sudo bash install.sh
```

`install.sh` installs the patched runtime packages from `./dist`
(`libmutter-18-0`, `gir1.2-mutter-18`, `mutter-common`, `mutter-common-bin`,
and `mutter` if it is installed). It first checks `SHA256SUMS` and saves the
currently installed versions under `/var/lib/mutter-touchfix/`.

Then **log out and back in**, or power off, wait about 30 seconds, and power
on, so the session loads the patched Mutter.

Check the installed version:

```bash
dpkg-query -W -f='${Package} ${Version}\n' libmutter-18-0
# libmutter-18-0 50.1-0ubuntu2.6+touchfix1
```

## Revert

```bash
sudo bash revert.sh
```

`revert.sh` reinstalls Ubuntu's own packages: the previously recorded version
if the archive still offers it, otherwise the newest version in the Ubuntu
archive. If Ubuntu has already published a newer update, that newer version is
installed instead. Log out and back in afterwards.

## Versioning and future Ubuntu updates

The patched packages are versioned `50.1-0ubuntu2.6+touchfix1`:

- `50.1-0ubuntu2.6+touchfix1` is **newer** than `50.1-0ubuntu2.6`, so the patched packages stay installed across ordinary updates that do not include a new Mutter.
- Any later Ubuntu Mutter upload, such as `50.1-0ubuntu2.7`, is **newer** than `50.1-0ubuntu2.6+touchfix1`, so `apt upgrade` replaces the patched packages automatically. No package hold is needed, and nothing has to be removed by hand.

You can check this yourself:

```bash
dpkg --compare-versions 50.1-0ubuntu2.6+touchfix1 gt 50.1-0ubuntu2.6 && echo newer than 2.6
dpkg --compare-versions 50.1-0ubuntu2.7 gt 50.1-0ubuntu2.6+touchfix1 && echo older than 2.7
```

Once Ubuntu publishes the SRU for Launchpad #2169630, a normal system update
moves you to the official fixed packages.

## Files

| File | Purpose |
|---|---|
| `build.sh` | Builds the patched .deb packages in an Ubuntu 26.04 container |
| `install.sh` | Installs the patched packages and records the previous versions |
| `revert.sh` | Returns to Ubuntu's packages |
| `patches/mr5375-13ed6cae.patch` | Unmodified upstream fix |

## License

The build and helper scripts and this documentation are under the [MIT License](LICENSE).

The patch is upstream GNOME Mutter code and remains under Mutter's license,
GPL-2.0-or-later. Packages built from it are rebuilt Ubuntu Mutter packages and
are GPL-2.0-or-later as well.
