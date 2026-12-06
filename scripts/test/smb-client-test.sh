#!/bin/bash
# Windows-client view of printserv: runs in an Ubuntu container on the same Docker
# network as the rootfs container (alias "printserv"), uses smbclient over SMB3.
#   /work  shared scratch directory (contains zjs-driver-stream.bin from rootfs-tests.sh)
FAIL=0
ok()  { echo "PASS: $*"; }
bad() { echo "FAIL: $*"; FAIL=$((FAIL+1)); }
apt-get -qq update >/dev/null && DEBIAN_FRONTEND=noninteractive apt-get -qq install -y smbclient >/dev/null 2>&1
smbclient --version

L=$(smbclient -N -L //printserv -m SMB3 2>&1)
echo "$L" | sed 's/^/      /'
echo "$L" | grep -qE "HP_LaserJet_1022 +Printer" && ok "SMB: printer listed (anonymous)" || bad "SMB: printer listed (anonymous)"
smbclient -L //printserv -U print%print -m SMB3 2>&1 | grep -qE "HP_LaserJet_1022 +Printer" \
    && ok "SMB: login as print/print (SMB3)" || bad "SMB: login as print/print (SMB3)"
smbclient -L //printserv -U print%wrong -m SMB3 2>&1 | grep -q "NT_STATUS_LOGON_FAILURE\|LOGON_FAILURE" \
    && ok "SMB: wrong password refused" || bad "SMB: wrong password refused"
smbclient //printserv/HP_LaserJet_1022 -U print%print -m SMB3 -c "print /work/zjs-driver-stream.bin" 2>&1 | tee /tmp/p1 | sed 's/^/      /'
grep -q "putting file" /tmp/p1 && ok "SMB: print driver data stream as user print" || bad "SMB: print driver data stream as user print"
smbclient //printserv/HP_LaserJet_1022 -N -m SMB3 -c "print /work/text.txt" 2>&1 | tee /tmp/p2 | sed 's/^/      /'
grep -q "putting file" /tmp/p2 && ok "SMB: print as guest" || bad "SMB: print as guest"
exit $FAIL
