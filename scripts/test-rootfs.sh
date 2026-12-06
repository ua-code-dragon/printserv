#!/bin/bash
# Run the printserv root file system in an ARMv7 Docker container (QEMU user
# emulation) and test it:
#   1. scripts/test/rootfs-tests.sh inside the rootfs container: system, CUPS + HP
#      LaserJet 1022 filter chain (printer replaced by a capture backend), web
#      interface and all its actions, Samba, wsdd
#   2. scripts/test/smb-client-test.sh in a second container: SMB3 share listing,
#      logins and printing like a Windows client
#   3. check that the SMB jobs reached the printer backend unchanged
# Usage: scripts/test-rootfs.sh [rootfs.tar.gz]
set -uo pipefail
cd "$(dirname "$0")/.."
TARBALL=${1:-output/yocto/images/printserv-rootfs.tar.gz}
NET=printserv-test-net
CT=printserv-test
WORK=$PWD/output/test/work
LOG=output/test/rootfs-tests-$(date +%Y%m%d-%H%M%S).log
mkdir -p output/test; rm -rf "$WORK"; mkdir -p "$WORK"

cleanup() { docker rm -f $CT >/dev/null 2>&1; docker network rm $NET >/dev/null 2>&1; }
cleanup
docker import --platform linux/arm/v7 "$TARBALL" printserv/rootfs:test >/dev/null
docker network create $NET >/dev/null
docker run -d --name $CT --platform linux/arm/v7 --hostname printserv \
    --network $NET --network-alias printserv \
    -v "$PWD/scripts/test":/tests:ro -v "$WORK":/work \
    printserv/rootfs:test /bin/sleep 100000 >/dev/null

{
    docker exec $CT /bin/sh /tests/rootfs-tests.sh; R1=$?
    ls "$WORK/capture" > "$WORK/before-smb.txt"
    echo "=== SMB client tests (second container)"
    docker run --rm --network $NET -u 0 -v "$PWD/scripts/test":/tests:ro -v "$WORK":/work \
        printserv/yocto-builder bash /tests/smb-client-test.sh; R2=$?
    for i in $(seq 1 100); do   # wait (max ~5 min) until CUPS has processed the SMB jobs
        sleep 3; [ -z "$(docker exec $CT lpstat -o 2>/dev/null)" ] && break
    done
    echo "=== jobs received over SMB"
    R3=1; TXT=1
    for f in $(ls "$WORK/capture" | grep -vxF -f "$WORK/before-smb.txt"); do
        if cmp -s "$WORK/capture/$f" "$WORK/zjs-driver-stream.bin"; then
            echo "PASS: SMB driver stream reached the printer unchanged ($f)"; R3=0
        elif grep -q JZJZ "$WORK/capture/$f"; then
            echo "PASS: SMB text job rendered by foo2zjs ($f, $(wc -c < "$WORK/capture/$f") bytes)"; TXT=0
        fi
    done
    [ $R3 = 0 ] || echo "FAIL: SMB driver stream not received unchanged"
    [ $TXT = 0 ] || echo "FAIL: SMB text job not rendered"
    R3=$((R3 + TXT))
    echo "=== result: rootfs-tests=$R1 smb-client=$R2 smb-jobs=$R3 (0 = no failures)"
} 2>&1 | tee "$LOG"
cleanup
echo "log: $LOG"
