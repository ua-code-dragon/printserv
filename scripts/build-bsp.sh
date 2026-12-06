#!/bin/bash
# Host wrapper: fetch the Orange Pi 3G-IoT BSP into a Docker volume and build
# bootloaders + kernel in the amd64 Ubuntu 14.04 container.
#
#   scripts/build-bsp.sh [all|bootloader|kernel|flashfiles]
#
# Results: output/bsp/  (boot-sd.img, boot-emmc.img, flash/*, logs)
set -euo pipefail
cd "$(dirname "$0")/.."
PROJ=$(pwd)
STEP=${1:-all}
VOL=printserv-bsp
mkdir -p output/bsp/logs

docker build -q -t printserv/kernel-builder docker/kernel-builder >/dev/null
docker volume create $VOL >/dev/null

# 1) Fetch sources (pinned revisions) with a native git container
docker run --rm -u 0 -v $VOL:/work alpine sh -c 'chown 1000:1000 /work'
docker run --rm -u 1000 -v $VOL:/work -v "$PROJ/scripts/bsp":/bsp:ro -w /work \
    printserv/yocto-builder bash /bsp/fetch-bsp-sources.sh

# 2) Build (x86_64 toolchain -> linux/amd64 container, Rosetta/QEMU on Apple Silicon)
docker run --rm \
    -v $VOL:/work -v "$PROJ/output/bsp":/out -v "$PROJ/scripts/tools":/tools:ro \
    -v "$PROJ/scripts/bsp":/bsp:ro -e JOBS="${JOBS:-8}" \
    printserv/kernel-builder bash /bsp/build-bsp-in-container.sh "$STEP" 2>&1 \
    | tee "output/bsp/logs/build-bsp-$STEP-$(date +%Y%m%d-%H%M%S).log"
