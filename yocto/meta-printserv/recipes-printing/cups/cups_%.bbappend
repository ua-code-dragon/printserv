# printserv: network-shared CUPS configuration
FILESEXTRAPATHS:prepend := "${THISDIR}/files:"
SRC_URI += "file://cupsd.conf file://printserv-raw.convs file://cups.init"

# CUPS 2.4 installs no SysV init script -> provide one. Start before Samba (S20), which
# reads the printer list from CUPS; avahi (S21) may come later, cupsd waits for it.
inherit update-rc.d
INITSCRIPT_NAME = "cups"
INITSCRIPT_PARAMS = "start 19 2 3 4 5 . stop 81 0 1 6 ."

do_install:append() {
    install -m 0640 ${WORKDIR}/cupsd.conf ${D}${sysconfdir}/cups/cupsd.conf
    install -m 0644 ${WORKDIR}/cupsd.conf ${D}${sysconfdir}/cups/cupsd.conf.default
    # Allow raw (client side rendered) jobs from Windows drivers
    install -m 0644 ${WORKDIR}/printserv-raw.convs ${D}${sysconfdir}/cups/printserv-raw.convs
    chgrp lp ${D}${sysconfdir}/cups/cupsd.conf
    install -D -m 0755 ${WORKDIR}/cups.init ${D}${sysconfdir}/init.d/cups
}
