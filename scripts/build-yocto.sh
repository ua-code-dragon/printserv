#!/bin/bash
# Host wrapper: build the printserv root file system with Yocto in Docker.
#
#   scripts/build-yocto.sh [bitbake args]        (default: printserv-image)
#
# Environment: JOBS (make -j, default 4), BB_THREADS (parallel bitbake tasks, default 3).
# With 4 GB RAM for Docker keep the defaults; with >= 12 GB use JOBS=8 BB_THREADS=8.
# Optional build settings (WiFi, host name, admin password hash ...):
#   output/yocto/printserv-site.conf  (copied to build/conf/site.conf)
# Results: output/yocto/images/
set -euo pipefail
cd "$(dirname "$0")/.."
PROJ=$(pwd)
VOL=printserv-yocto
mkdir -p output/yocto/logs

docker build -q -t printserv/yocto-builder docker/yocto-builder >/dev/null
docker volume create $VOL >/dev/null
docker run --rm -u 0 -v $VOL:/yocto printserv/yocto-builder chown 1000:1000 /yocto

# 1) layers (pinned revisions)
docker run --rm -v $VOL:/yocto -v "$PROJ/scripts/yocto":/scripts:ro \
    printserv/yocto-builder bash /scripts/fetch-layers.sh

# 2) bitbake
docker run --rm \
    -v $VOL:/yocto \
    -v "$PROJ/yocto/meta-printserv":/yocto/layers/meta-printserv \
    -v "$PROJ/output/yocto":/out \
    -v "$PROJ/scripts/yocto":/scripts:ro \
    -e JOBS="${JOBS:-4}" -e BB_THREADS="${BB_THREADS:-3}" \
    printserv/yocto-builder bash /scripts/build-in-container.sh "$@" 2>&1 \
    | tee "output/yocto/logs/build-yocto-$(date +%Y%m%d-%H%M%S).log"
