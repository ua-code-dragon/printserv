#!/bin/bash
# Set WiFi, host name, passwords and an SSH key in a printserv image file
# before writing it to the SD card (or the eMMC rootfs.img). The image is
# modified in place; nothing is mounted (debugfs inside the build container).
#
#   scripts/configure-image.sh [options] IMAGE
#
#   --wifi SSID              WiFi network name
#   --wifi-password PW       WiFi password (omit for an open network)
#   --country CC             WiFi country code (default DE)
#   --hostname NAME          host / Windows name (default printserv)
#   --admin-password PW      password of the SSH/sudo user "admin"
#   --ssh-key FILE           add a public key (e.g. ~/.ssh/id_ed25519.pub) for "admin"
#   --smb-password PW        password of the Windows printer account "print"
#
# Example:
#   scripts/configure-image.sh --wifi "HomeNet" --wifi-password "secret123" \
#       --admin-password "NewPass" --ssh-key ~/.ssh/id_ed25519.pub \
#       output/release/printserv-1.0/sdcard/printserv-sd.img
set -euo pipefail
cd "$(dirname "$0")/.."
PROJ=$(pwd)

usage() { sed -n '2,20s/^# \{0,1\}//p' "$0"; exit 1; }
ENVS=()
while [ $# -gt 1 ]; do
    case "$1" in
        --wifi)           ENVS+=(-e "PS_WIFI_SSID=$2") ;;
        --wifi-password)  ENVS+=(-e "PS_WIFI_PASSWORD=$2") ;;
        --country)        ENVS+=(-e "PS_WIFI_COUNTRY=$2") ;;
        --hostname)       ENVS+=(-e "PS_HOSTNAME=$2") ;;
        --admin-password) ENVS+=(-e "PS_ADMIN_PASSWORD=$2") ;;
        --ssh-key)        ENVS+=(-e "PS_SSH_KEY=$(cat "$2")") ;;
        --smb-password)   ENVS+=(-e "PS_SMB_PASSWORD=$2") ;;
        *) usage ;;
    esac
    shift 2
done
[ $# -eq 1 ] && [ -f "$1" ] || usage
IMG_DIR=$(cd "$(dirname "$1")" && pwd)
IMG_NAME=$(basename "$1")

docker run --rm -u "$(id -u):$(id -g)" \
    -v "$IMG_DIR":/img -v "$PROJ/scripts/tools":/tools:ro \
    -e PS_IMAGE="/img/$IMG_NAME" ${ENVS[@]+"${ENVS[@]}"} \
    printserv/yocto-builder python3 /tools/configure-image.py
