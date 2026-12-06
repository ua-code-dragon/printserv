SUMMARY = "printserv management: web interface, printer auto-setup, test page"
DESCRIPTION = "printserv-web (status of server/printers/queue, cancel jobs, reset printer, \
print test page), printserv-printer-setup (default HP LaserJet 1022 queue, USB printer \
auto-detection) and printserv-testpage."
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

SRC_URI = "file://printserv_common.py \
           file://printserv-web \
           file://printserv-printer-setup \
           file://printserv-testpage \
           file://printserv-web.init \
           file://printserv-printers.init \
           file://70-printserv-printer.rules"
S = "${WORKDIR}"

inherit update-rc.d

INITSCRIPT_PACKAGES = "${PN}"
INITSCRIPT_NAME:${PN} = "printserv-web"
INITSCRIPT_PARAMS:${PN} = "start 90 2 3 4 5 . stop 10 0 1 6 ."

do_install() {
    install -D -m 0644 ${WORKDIR}/printserv_common.py ${D}${libdir}/printserv/printserv_common.py
    install -D -m 0755 ${WORKDIR}/printserv-web ${D}${sbindir}/printserv-web
    install -D -m 0755 ${WORKDIR}/printserv-printer-setup ${D}${sbindir}/printserv-printer-setup
    install -D -m 0755 ${WORKDIR}/printserv-testpage ${D}${bindir}/printserv-testpage
    install -D -m 0755 ${WORKDIR}/printserv-web.init ${D}${sysconfdir}/init.d/printserv-web
    install -D -m 0755 ${WORKDIR}/printserv-printers.init ${D}${sysconfdir}/init.d/printserv-printers
    install -D -m 0644 ${WORKDIR}/70-printserv-printer.rules ${D}${sysconfdir}/udev/rules.d/70-printserv-printer.rules
    # second init script (update-rc.d class handles one name per package)
    install -d ${D}${sysconfdir}/rc2.d ${D}${sysconfdir}/rc3.d ${D}${sysconfdir}/rc4.d ${D}${sysconfdir}/rc5.d
    for r in 2 3 4 5; do
        ln -sf ../init.d/printserv-printers ${D}${sysconfdir}/rc$r.d/S82printserv-printers
    done
}

FILES:${PN} += "${libdir}/printserv"

RDEPENDS:${PN} = "python3-core python3-netserver python3-netclient python3-json python3-ctypes \
                  python3-threading python3-compression python3-syslog python3-shell \
                  python3-crypt python3-html python3-io \
                  cups cups-filters foo2zjs iproute2-ip wpa-supplicant-cli"
