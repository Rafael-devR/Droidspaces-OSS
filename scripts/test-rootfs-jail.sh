#!/bin/sh
set -eu

repo=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
busybox=${BUSYBOX_PATH:-/bin/busybox}
tmp=$(mktemp -d)
root=$tmp/rootfs
archive=$tmp/rootfs.tar
mounted=0
cleanup() {
    if [ "$mounted" -eq 1 ]; then
        umount "$root" || true
    fi
    rm -rf "$tmp"
}
trap cleanup EXIT HUP INT TERM

command -v unshare >/dev/null
"$busybox" --list | grep -qx readlink
"$busybox" --list | grep -qx grep
"$busybox" --list | grep -qx awk
"$busybox" --list | grep -qx mountpoint
"$busybox" --list | grep -qx chroot

mkdir -p "$root" "$tmp/input/etc"
printf 'jail extraction passed\n' > "$tmp/input/etc/jail-test"
tar -C "$tmp/input" -cpf "$archive" .
mount --bind "$root" "$root"
mounted=1

before=$(readlink /proc/self/ns/mnt)
grep -F " $root " /proc/self/mountinfo >/dev/null
mountpoint -q "$root"

cat "$archive" | BUSYBOX_PATH="$busybox" DS_UNSHARE_BIN="$(command -v unshare)" /bin/sh "$repo/Android/app/src/main/assets/rootfs_jail.sh" "$root" tar -xpf -

[ "$(cat "$root/etc/jail-test")" = 'jail extraction passed' ]
mountpoint -q "$root"
after=$(readlink /proc/self/ns/mnt)
[ "$before" = "$after" ]
umount "$root"
mounted=0
! mountpoint -q "$root"
echo "rootfs jail mount namespace and tar extraction: PASS ($before)"
