#!/usr/bin/env bash
# Download Ubuntu mainline kernel packages for one exact version and verify them.
# Usage: scripts/fetch-kernel.sh <version> [destdir]
# Example: scripts/fetch-kernel.sh 6.12.124 .cache/kernels/6.12.124
set -euo pipefail

VERSION="${1:?kernel version required, e.g. 6.12.124}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="${2:-$ROOT/.cache/kernels/$VERSION}"
BASE="https://kernel.ubuntu.com/mainline/v${VERSION}/amd64"
KEY="$ROOT/keys/ubuntu-kernel-ppa.asc"
EXPECTED_FPR="60AA7B6F30434AE68E569963E50C6A0917C622B0"

mkdir -p "$DEST"
cd "$DEST"

echo "Fetching CHECKSUMS for kernel ${VERSION}"
curl -fsSL -o CHECKSUMS "${BASE}/CHECKSUMS"
curl -fsSL -o CHECKSUMS.gpg "${BASE}/CHECKSUMS.gpg"

GNUPGHOME="$(mktemp -d)"
export GNUPGHOME
chmod 700 "$GNUPGHOME"
cleanup() { rm -rf "$GNUPGHOME"; }
trap cleanup EXIT

gpg --batch --import "$KEY" >/dev/null
actual_fpr="$(gpg --batch --with-colons --fingerprint "$EXPECTED_FPR" | awk -F: '/^fpr:/{print $10; exit}')"
if [[ "$actual_fpr" != "$EXPECTED_FPR" ]]; then
	echo "unexpected signing key fingerprint: ${actual_fpr}" >&2
	exit 1
fi
gpg --batch --verify CHECKSUMS.gpg CHECKSUMS

pick_deb() {
	local pattern="$1"
	local match
	match="$(grep -E "^[0-9a-f]{64}  ${pattern}$" CHECKSUMS | awk '{print $2}')"
	if [[ -z "$match" || "$(printf '%s\n' "$match" | wc -l)" -ne 1 ]]; then
		echo "could not uniquely match ${pattern} in CHECKSUMS" >&2
		exit 1
	fi
	printf '%s\n' "$match"
}

headers_all="$(pick_deb 'linux-headers-.*_all\.deb')"
headers_generic="$(pick_deb 'linux-headers-.*-generic_.*_amd64\.deb')"
image="$(pick_deb 'linux-image-unsigned-.*-generic_.*_amd64\.deb')"

for deb in "$headers_all" "$headers_generic" "$image"; do
	echo "Downloading ${deb}"
	curl -fsSL -o "$deb" "${BASE}/${deb}"
	grep -E "^[0-9a-f]{64}  ${deb}$" CHECKSUMS | sha256sum -c -
done

# Record the selected package names for the test script.
printf '%s\n' "$headers_all" > headers-all.deb.name
printf '%s\n' "$headers_generic" > headers-generic.deb.name
printf '%s\n' "$image" > image.deb.name

echo "Verified kernel packages for ${VERSION} in ${DEST}"
