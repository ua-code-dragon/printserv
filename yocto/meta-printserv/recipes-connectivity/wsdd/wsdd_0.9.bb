SUMMARY = "Web Services Dynamic Discovery host daemon"
DESCRIPTION = "wsdd announces the host via WS-Discovery so that it shows up in the \
'Network' view of Windows 10/11 Explorer (SMB1/NetBIOS browsing is disabled there)."
HOMEPAGE = "https://github.com/christgau/wsdd"
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://LICENSE;md5=dd14379d22771c7b3b3ec0b494a04354"

SRC_URI = "git://github.com/christgau/wsdd.git;protocol=https;nobranch=1 \
           file://wsdd.init"
# tag v0.9
SRCREV = "e9325b5ce312423f9b83f7175949694097a161b2"

S = "${WORKDIR}/git"

inherit update-rc.d

INITSCRIPT_NAME = "wsdd"
INITSCRIPT_PARAMS = "defaults 85 15"

do_configure[noexec] = "1"
do_compile[noexec] = "1"

do_install() {
    install -D -m 0755 ${S}/src/wsdd.py ${D}${sbindir}/wsdd
    sed -i '1s|^#!.*|#!/usr/bin/env python3|' ${D}${sbindir}/wsdd
    install -D -m 0755 ${WORKDIR}/wsdd.init ${D}${sysconfdir}/init.d/wsdd
    install -D -m 0644 ${S}/man/wsdd.8 ${D}${mandir}/man8/wsdd.8
}

RDEPENDS:${PN} = "python3-core python3-asyncio python3-xml python3-netserver python3-netclient \
                  python3-logging python3-ctypes python3-datetime python3-math"
