#!/bin/bash
# Build the printserv root file system with bitbake.
# Runs inside the printserv/yocto-builder container:
#   /yocto                      Docker volume (layers, build dir, downloads, sstate cache)
#   /yocto/layers/meta-printserv  bind mount of <project>/yocto/meta-printserv
#   /out                        <project>/output/yocto (results)
# Usage: build-in-container.sh [bitbake target/args...]   (default: printserv-image)
set -euo pipefail
JOBS=${JOBS:-4}
BB_THREADS=${BB_THREADS:-3}
TARGET=${*:-printserv-image}

cd /yocto
export TEMPLATECONF=/yocto/layers/meta-printserv/conf/templates/default
# oe-init-build-env is not "set -u" clean
set +u
source /yocto/layers/openembedded-core/oe-init-build-env /yocto/build >/dev/null
set -u

# Settings generated per run (parsed before local.conf, which only uses ?=)
cat > conf/auto.conf <<EOC
BB_NUMBER_THREADS = "${BB_THREADS}"
PARALLEL_MAKE = "-j ${JOBS}"
EOC
# Optional user settings from the project (output/yocto/printserv-site.conf on the host)
if [ -f /out/printserv-site.conf ]; then
    cp /out/printserv-site.conf conf/site.conf
else
    rm -f conf/site.conf
fi

echo "=== $(date '+%H:%M:%S') bitbake $TARGET (BB_NUMBER_THREADS=$BB_THREADS, -j$JOBS)"
bitbake $TARGET

if [ "$TARGET" = "printserv-image" ]; then
    D=$(ls -d tmp*/deploy/images/orangepi-3giot-b | head -1)
    mkdir -p /out/images
    cp -L $D/printserv-image-orangepi-3giot-b.rootfs.ext4 /out/images/printserv-rootfs.ext4
    cp -L $D/printserv-image-orangepi-3giot-b.rootfs.tar.gz /out/images/printserv-rootfs.tar.gz
    cp -L $D/printserv-image-orangepi-3giot-b.rootfs.manifest /out/images/printserv-rootfs.manifest
    for d in bitbake openembedded-core meta-openembedded; do
        echo "$d $(git -C /yocto/layers/$d rev-parse HEAD)"
    done > /out/images/yocto-layer-revisions.txt
    ls -la /out/images
fi
echo "=== $(date '+%H:%M:%S') done"
