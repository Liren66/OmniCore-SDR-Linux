#!/usr/bin/env bash
# Writes OmniCore-SDR version information into a root filesystem.
#   version-files.sh <rootfs>   (OMNICORE_VERSION, FIRMWARE_REV, BUILD_DATE from build-all.sh)
set -euo pipefail

R=$1
[ -n "$R" ] && [ -d "$R/usr/lib" ] || { echo "version-files.sh: bad rootfs '$R'" >&2; exit 1; }
B=/work/build
W=$(cd "$(dirname "$0")/.." && pwd)
NAME_VER="OmniCore-SDR Linux ${OMNICORE_VERSION}"
KREL=$(ls "$B/modules/lib/modules" | head -1)

cat > "$R/etc/omnicore-sdr-release" <<END_RELEASE
NAME="OmniCore-SDR Linux"
VERSION="${OMNICORE_VERSION}"
BUILD_DATE="${BUILD_DATE}"
FIRMWARE_REPO="https://github.com/Liren66/OmniCore-SDR-Firmware"
FIRMWARE_REV="${FIRMWARE_REV}"
FIRMWARE_LOCK="${FIRMWARE_LOCK}"
BITSTREAM="system_top.bit"
BITSTREAM_SHA256="${BITSTREAM_SHA256}"
FPGA_ID="${FPGA_ID}"
KERNEL="${KREL}"
UBOOT="U-Boot 2024.01-OmniCore-SDR"
BASE="Debian GNU/Linux 12 (bookworm)"
END_RELEASE

# libiio context attributes read by local_create_context() in libiio.so.0 (iiod).
# libiio DNS-SD formats scan entries as "<ip> (<hw_model>), serial=<hw_serial>",
# matching SDR++ (plutosdr_source), SoapyPlutoSDR, IIO Oscilloscope and pyadi-iio.
# omnicore-firstboot replaces OMNICORE00000000 with a persistent per-card serial.
cat > "$R/etc/libiio.ini" <<END_LIBIIO
[Context Attributes]
hw_model = OmniCore SDR
hw_serial = OMNICORE00000000
fw_version = v${OMNICORE_VERSION}
END_LIBIIO

# /etc/os-release is a symlink into base-files; replace it with a branded copy
# (ID=debian is kept so apt and tools still recognise the base system).
sed -e "s|^PRETTY_NAME=.*|PRETTY_NAME=\"${NAME_VER} (Debian 12 bookworm)\"|" \
    "$R/usr/lib/os-release" > "$R/etc/os-release.new"
cat >> "$R/etc/os-release.new" <<END_OSREL
VARIANT="OmniCore-SDR Linux"
VARIANT_ID=omnicore-sdr
IMAGE_VERSION="${OMNICORE_VERSION}"
BUILD_ID="${BUILD_DATE}-fw${FIRMWARE_REV}"
END_OSREL
rm -f "$R/etc/os-release"
mv "$R/etc/os-release.new" "$R/etc/os-release"

# agetty interprets backslash escapes in /etc/issue; SSH displays literal text.
sed 's/\\/\\\\/g' "$W/configs/banner.txt" > "$R/etc/issue"
printf '%s \\n \\l (kernel \\r)\n\n' "$NAME_VER" >> "$R/etc/issue"
# SSH: Linux/macOS OpenSSH clients escape control characters in the
# pre-authentication banner, so it stays one plain line. The wordmark is
# printed after login from /etc/motd (pam_motd, raw), in bright blue.
printf '\n  OmniCore SDR  |  %s\n\n' "$NAME_VER" > "$R/etc/issue.net"
{
    printf '\033[1;94m'
    cat "$W/configs/banner.txt"
    printf '\033[0m'
} > "$R/etc/motd"
cat >> "$R/etc/motd" <<END_MOTD

${NAME_VER}  (build ${BUILD_DATE}, firmware ${FIRMWARE_REV}, ${FPGA_ID}, kernel ${KREL})
  USB3/OCH and libiio share the AD9361; 'journalctl -u omnicored' shows the owner.
  Release details: /etc/omnicore-sdr-release

END_MOTD
