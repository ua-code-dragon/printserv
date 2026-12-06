# printserv: Samba is only used to share the CUPS printers with Windows clients.
FILESEXTRAPATHS:prepend := "${THISDIR}/files:"
# (smb.conf from this layer replaces the meta-networking one)
SRC_URI += "file://samba.init \
            file://0001-open_socket_in-SO_REUSEPORT-is-optional.patch"
# start after CUPS (S19); runlevels 2-5 (upstream: 3 and 5 only)
INITSCRIPT_PARAMS = "start 20 2 3 4 5 . stop 20 0 1 6 ."

do_install:append() {
    # spool directory for print jobs received from Windows (sticky, world writable)
    install -d -m 1777 ${D}${localstatedir}/spool/samba
    install -d -m 0775 ${D}${localstatedir}/lib/samba/printers
    install -m 0755 ${WORKDIR}/samba.init ${D}${sysconfdir}/init.d/samba
}
