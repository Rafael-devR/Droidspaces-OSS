#!/system/bin/sh
# rootfs_jail.sh - Run our own BusyBox inside a rootfs that nobody vouches for yet
# Copyright (c) 2026 ravindu644
#
# Usage: rootfs_jail.sh <rootfs> <applet> [args...]
#
# Runs "busybox <applet> [args...]" with <rootfs> as its root, stdin passed
# through: the tarball for tar, nothing for the post-extract fixes.
#
# An archive is anyone's, and it is unpacked and fixed up by this device's
# root. So nothing from it ever runs: the only program in here is our static
# BusyBox, copied in under a name the archive cannot guess. And none of its
# paths can lead out: chrooted, every path resolves inside the tree, its
# absolute symlinks included. That runs in a mount namespace of its own, where
# the tree is bound nodev and nosuid, so a device node from the archive cannot
# be opened even by us, and in a pid namespace of its own, where nothing can
# reach a process of this device. The app is only offered on kernels with both
# namespaces, and if either cannot be made this fails: there is no unjailed
# fallback.

set -e

BB="${BUSYBOX_PATH:-/data/local/Droidspaces/bin/busybox}"

if [ $# -lt 2 ] || [ ! -d "$1" ]; then
    echo "[JAIL-ERROR] Usage: rootfs_jail.sh <rootfs> <applet> [args...]" >&2
    exit 1
fi
ROOTFS=$("$BB" readlink -f "$1")
shift
if [ "$ROOTFS" = / ]; then
    echo "[JAIL-ERROR] Refusing / as a rootfs" >&2
    exit 1
fi

# Top level of the tree, which is ours: only a name inside it is the archive's,
# and rm takes a planted link away rather than following it.
JAIL=".ds-jail-$("$BB" cat /proc/sys/kernel/random/uuid)"
"$BB" rm -rf "$ROOTFS/$JAIL"
"$BB" mkdir -m 700 "$ROOTFS/$JAIL"
trap '"$BB" rm -rf "$ROOTFS/$JAIL"' EXIT
"$BB" cp "$BB" "$ROOTFS/$JAIL/busybox"

# Not exec: the trap above still has to clean up.
# PATH is the jail's own directory, where the only file is not named like any
# command: an empty PATH would mean the current directory, the rootfs's /.
run_unshare() {
    if [ -n "${DS_UNSHARE_BIN:-}" ]; then
        PATH="/$JAIL" BUSYBOX_PATH="/$JAIL/busybox" "$DS_UNSHARE_BIN" "$@"
    else
        PATH="/$JAIL" BUSYBOX_PATH="/$JAIL/busybox" "$BB" unshare "$@"
    fi
}

run_unshare -m -p -f -- "$BB" ash -c '
    bb=$1 root=$2 inside=$3
    shift 3
    mntns=$("$bb" readlink /proc/self/ns/mnt)
    "$bb" echo "[JAIL-TRACE] pid=$$ mntns=$mntns root=$root"
    "$bb" grep -F " $root " /proc/mounts || true
    "$bb" grep -F " $root " /proc/self/mountinfo || true
    "$bb" mountpoint "$root" || exit 1
    # Keep inherited host mounts out of the namespace and give the new PID
    # namespace a procfs whose mount table reflects this namespace.
    if ! "$bb" mount --make-rprivate /; then
        "$bb" echo "[JAIL-ERROR] make-rprivate failed pid=$$"
        exit 1
    fi
    if ! "$bb" mount -t proc -o nosuid,nodev,noexec proc /proc; then
        mntns=$("$bb" readlink /proc/self/ns/mnt)
        "$bb" echo "[JAIL-ERROR] proc mount failed pid=$$ mntns=$mntns"
        exit 1
    fi
    mntns=$("$bb" readlink /proc/self/ns/mnt)
    "$bb" echo "[JAIL-TRACE] after-proc pid=$$ mntns=$mntns"
    "$bb" grep -F " $root " /proc/mounts || true
    "$bb" grep -F " $root " /proc/self/mountinfo || true
    "$bb" mountpoint "$root" || exit 1
    "$bb" echo "[JAIL-TRACE] bind-start"
    if ! "$bb" mount --bind "$root" "$root"; then
        mntns=$("$bb" readlink /proc/self/ns/mnt)
        "$bb" echo "[JAIL-ERROR] bind failed pid=$$ mntns=$mntns"
        "$bb" grep -F " $root " /proc/self/mountinfo || true
        exit 1
    fi
    "$bb" echo "[JAIL-TRACE] bind-ok"
    "$bb" grep -F " $root " /proc/mounts || true
    "$bb" grep -F " $root " /proc/self/mountinfo || true
    # BusyBox mount requires both source and target for a bind remount on
    # Android. Toybox accepts the one-argument form, but BusyBox does not.
    if ! "$bb" mount -o remount,bind,nodev,nosuid "$root" "$root"; then
        mntns=$("$bb" readlink /proc/self/ns/mnt)
        "$bb" echo "[JAIL-ERROR] remount failed pid=$$ mntns=$mntns"
        "$bb" grep -F " $root " /proc/self/mountinfo || true
        exit 1
    fi
    "$bb" echo "[JAIL-TRACE] remount-ok"
    "$bb" grep -F " $root " /proc/mounts || true
    "$bb" grep -F " $root " /proc/self/mountinfo || true
    if ! "$bb" awk -v root="$root" '$5 == root && $6 ~ /nodev/ && $6 ~ /nosuid/ { ok = 1 } END { exit !ok }' /proc/self/mountinfo; then
        "$bb" echo "[JAIL-ERROR] remount options missing for $root"
        exit 1
    fi
    "$bb" mountpoint "$root"
    exec "$bb" chroot "$root" "$inside" "$@"
' jail "$BB" "$ROOTFS" "/$JAIL/busybox" "$@"
