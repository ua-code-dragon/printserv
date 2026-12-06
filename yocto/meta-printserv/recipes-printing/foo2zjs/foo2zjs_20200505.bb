SUMMARY = "foo2zjs - printer drivers for ZjStream/host based printers (HP LaserJet 1018/1020/1022 ...)"
DESCRIPTION = "foo2zjs is an open source printer driver for printers that use the \
Zenographics ZjStream wire protocol (HP LaserJet 1000/1005/1018/1020/1022, P1005 ...), \
plus foo2hp, foo2xqx, foo2lava, foo2qpdl, foo2oak, foo2slx, foo2hiperc, foo2hbpl2, foo2ddst \
for many HP, Konica Minolta, Samsung, Xerox, Oki, Dell and Lexmark models. \
PPDs are installed for CUPS (foomatic-rip from cups-filters)."
HOMEPAGE = "https://github.com/koenkooi/foo2zjs"
SECTION = "console/utils"
LICENSE = "GPL-2.0-or-later"
LIC_FILES_CHKSUM = "file://COPYING;md5=be19cf052caabc57a8304c6dd90fc513"

# The original web site is gone; the Debian archive keeps the (DFSG-cleaned) release.
SRC_URI = "${DEBIAN_MIRROR}/main/f/foo2zjs/foo2zjs_${PV}dfsg0.orig.tar.xz"
SRC_URI[sha256sum] = "87465e6a31f8501b90508d50e97901d2cce8b5b3de5418cc156e66d5c500421b"

S = "${WORKDIR}/foo2zjs-${PV}dfsg0"

FOO2_PROGS = "foo2zjs zjsdecode arm2hpdl foo2hp foo2xqx xqxdecode foo2lava lavadecode \
              foo2qpdl qpdldecode opldecode foo2oak oakdecode foo2slx slxdecode \
              foo2hiperc hipercdecode foo2hbpl2 hbpldecode gipddecode foo2ddst ddstdecode"
FOO2_SHELLS = "foo2zjs-wrapper foo2oak-wrapper foo2hp2600-wrapper foo2xqx-wrapper \
               foo2lava-wrapper foo2qpdl-wrapper foo2slx-wrapper foo2hiperc-wrapper \
               foo2hbpl2-wrapper foo2ddst-wrapper"

do_configure[noexec] = "1"

do_compile() {
    # The Makefile links with $(CFLAGS) only, so pass LDFLAGS through CFLAGS.
    oe_runmake CC="${CC}" CFLAGS="${CFLAGS} ${LDFLAGS}" PREFIX=${prefix} \
        ${FOO2_PROGS} ${FOO2_SHELLS} usb_printerid
}

do_install() {
    install -d ${D}${bindir}
    for p in ${FOO2_PROGS} ${FOO2_SHELLS} usb_printerid; do
        install -m 0755 ${S}/$p ${D}${bindir}/$p
    done
    install -m 0755 ${S}/foo2zjs-pstops.sh ${D}${bindir}/foo2zjs-pstops

    for d in foo2zjs foo2oak foo2hp foo2xqx foo2lava foo2qpdl foo2slx foo2hiperc foo2hbpl foo2ddst; do
        install -d ${D}${datadir}/$d
    done
    install -m 0644 ${S}/gamma.ps ${S}/gamma-lookup.ps ${S}/testpage.ps ${D}${datadir}/foo2zjs/
    cp -R --no-preserve=ownership ${S}/crd ${D}${datadir}/foo2zjs/

    # PPDs for CUPS (cups-driverd scans /usr/share/ppd)
    install -d ${D}${datadir}/ppd/foo2zjs
    for ppd in ${S}/PPD/*.ppd; do
        gzip -9 -n -c "$ppd" > ${D}${datadir}/ppd/foo2zjs/$(basename "$ppd").gz
    done
    chmod 0644 ${D}${datadir}/ppd/foo2zjs/*
}

FILES:${PN} += "${datadir}/foo2* ${datadir}/ppd"

# foomatic-rip (cups-filters) runs the wrappers, which call ghostscript;
# 'dc' (from bc) is used for custom page sizes.
RDEPENDS:${PN} = "ghostscript cups-filters bc"
