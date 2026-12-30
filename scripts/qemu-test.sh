#!/usr/bin/env bash
# Build hello.ko against one mainline kernel, boot it in QEMU, and check
# that load/unload messages appear in the guest kernel log.
# Usage: scripts/qemu-test.sh <kernel-version>
# Example: scripts/qemu-test.sh 6.12.124
set -euo pipefail

VERSION="${1:?kernel version required, e.g. 6.12.124}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CACHE="$ROOT/.cache/kernels/$VERSION"
WORKDIR="$ROOT/.cache/qemu/$VERSION"
OUTDIR="$ROOT/out"
LOAD_MSG="hello: module loaded"
UNLOAD_MSG="hello: module unloaded"

need() {
	command -v "$1" >/dev/null 2>&1 || {
		echo "missing required tool: $1" >&2
		exit 1
	}
}

need curl
need gpg
need sha256sum
need dpkg-deb
need make
need qemu-system-x86_64
need cpio
need gzip
need timeout
need ldd

pick_cc() {
	local candidate major
	for candidate in gcc-15 gcc-14 gcc; do
		if command -v "$candidate" >/dev/null 2>&1; then
			major="$("$candidate" -dumpversion | cut -d. -f1)"
			if [[ "$major" -ge 14 ]]; then
				printf '%s\n' "$candidate"
				return 0
			fi
		fi
	done
	echo "no suitable gcc found (need gcc-14 or newer for current mainline kernels)" >&2
	exit 1
}

pick_static_busybox() {
	local candidate
	for candidate in /bin/busybox /usr/bin/busybox; do
		ldd_out="$(ldd "$candidate" 2>&1 || true)"
		if [[ -x "$candidate" && "$ldd_out" == *"not a dynamic executable"* ]]; then
			printf '%s\n' "$candidate"
			return 0
		fi
	done
	echo "static busybox not found; install busybox-static" >&2
	exit 1
}

CC_BIN="$(pick_cc)"
BUSYBOX_BIN="$(pick_static_busybox)"

"$ROOT/scripts/fetch-kernel.sh" "$VERSION" "$CACHE"

rm -rf "$WORKDIR"
mkdir -p "$WORKDIR/headers" "$WORKDIR/image" "$WORKDIR/initramfs"/{bin,dev,proc,sys} "$OUTDIR"

headers_all="$(cat "$CACHE/headers-all.deb.name")"
headers_generic="$(cat "$CACHE/headers-generic.deb.name")"
image_deb="$(cat "$CACHE/image.deb.name")"

dpkg-deb -x "$CACHE/$headers_all" "$WORKDIR/headers"
dpkg-deb -x "$CACHE/$headers_generic" "$WORKDIR/headers"
dpkg-deb -x "$CACHE/$image_deb" "$WORKDIR/image"

kdir="$(find "$WORKDIR/headers/usr/src" -mindepth 1 -maxdepth 1 -type d -name 'linux-headers-*-generic' -print -quit)"
vmlinuz="$(find "$WORKDIR/image/boot" -type f -name 'vmlinuz-*' -print -quit)"
if [[ -z "$kdir" || -z "$vmlinuz" ]]; then
	echo "failed to locate kernel headers or vmlinuz" >&2
	exit 1
fi

echo "Building hello.ko against ${kdir} with ${CC_BIN}"
make -C "$ROOT" clean KDIR="$kdir"
make -C "$ROOT" KDIR="$kdir" CC="$CC_BIN"
cp "$ROOT/hello.ko" "$OUTDIR/hello-${VERSION}.ko"
cp "$ROOT/hello.ko" "$WORKDIR/initramfs/hello.ko"

cp "$BUSYBOX_BIN" "$WORKDIR/initramfs/bin/busybox"
chmod 755 "$WORKDIR/initramfs/bin/busybox"

cat > "$WORKDIR/initramfs/init" <<'EOF'
#!/bin/busybox sh
set -eu
export PATH=/bin
/bin/busybox --install -s /bin
mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t devtmpfs devtmpfs /dev

fail() {
	echo "HELLO_TEST_FAIL: $*"
	poweroff -f
}

echo "HELLO_TEST_START kernel=$(uname -r)"
insmod /hello.ko || fail "insmod failed"
dmesg | grep -F "hello: module loaded" >/dev/null || fail "load message missing"
rmmod hello || fail "rmmod failed"
dmesg | grep -F "hello: module unloaded" >/dev/null || fail "unload message missing"
echo "HELLO_TEST_PASS"
poweroff -f
EOF
chmod 755 "$WORKDIR/initramfs/init"

(
	cd "$WORKDIR/initramfs"
	find . -print0 | cpio --null -o -H newc
) | gzip -9 > "$WORKDIR/initramfs.cpio.gz"

qemu_args=(
	-m 512
	-smp 1
	-nographic
	-no-reboot
	-nic none
	-kernel "$vmlinuz"
	-initrd "$WORKDIR/initramfs.cpio.gz"
	-append "console=ttyS0 rdinit=/init panic=-1"
)
if [[ -w /dev/kvm ]]; then
	echo "Using KVM acceleration"
	qemu_args+=(-enable-kvm -cpu host)
else
	echo "KVM not available; falling back to TCG"
	qemu_args+=(-cpu qemu64)
fi

log="$WORKDIR/qemu.log"
echo "Booting QEMU with kernel ${VERSION}"
set +e
timeout 300 qemu-system-x86_64 "${qemu_args[@]}" >"$log" 2>&1
qemu_rc=$?
set -e

echo "----- QEMU serial log -----"
cat "$log"
echo "----- end QEMU serial log -----"

if [[ "$qemu_rc" -eq 124 ]]; then
	echo "QEMU timed out" >&2
	exit 1
fi
if [[ "$qemu_rc" -ne 0 ]]; then
	echo "QEMU exited with status ${qemu_rc}" >&2
	exit 1
fi

if ! grep -F "$LOAD_MSG" "$log" >/dev/null; then
	echo "kernel log missing load message: ${LOAD_MSG}" >&2
	exit 1
fi
if ! grep -F "$UNLOAD_MSG" "$log" >/dev/null; then
	echo "kernel log missing unload message: ${UNLOAD_MSG}" >&2
	exit 1
fi
if ! grep -F "HELLO_TEST_PASS" "$log" >/dev/null; then
	echo "guest test did not report HELLO_TEST_PASS" >&2
	exit 1
fi
if grep -F "HELLO_TEST_FAIL" "$log" >/dev/null; then
	echo "guest test reported failure" >&2
	exit 1
fi

echo "QEMU test passed for kernel ${VERSION}"
