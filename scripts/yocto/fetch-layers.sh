#!/bin/bash
# Clone the Yocto layers (pinned revisions) into /yocto/layers.
# Runs inside the printserv/yocto-builder container (volume printserv-yocto at /yocto).
set -euo pipefail
mkdir -p /yocto/layers && cd /yocto/layers

# name                url                                              branch     revision
LAYERS="
bitbake             https://git.openembedded.org/bitbake             2.8        6b443060ee96a62efb94723c97f22b51c9b20507
openembedded-core   https://git.openembedded.org/openembedded-core   scarthgap  f8a0c99b3a8130d2ce60ecdec01f0b6c4b79b305
meta-openembedded   https://git.openembedded.org/meta-openembedded   scarthgap  96c2c78e13ff1b954715ff3c6d26bddd50a02509
"
echo "$LAYERS" | while read -r name url branch rev; do
    [ -n "$name" ] || continue
    if [ ! -d "$name/.git" ]; then
        echo "== cloning $name ($branch)"
        git clone --branch "$branch" --single-branch "$url" "$name"
    fi
    if ! git -C "$name" cat-file -e "$rev^{commit}" 2>/dev/null; then
        git -C "$name" fetch origin "$branch"
    fi
    git -C "$name" -c advice.detachedHead=false checkout -q "$rev"
    echo "== $name at $(git -C "$name" rev-parse --short HEAD)"
done
