# printserv: fstab (noatime, no boot-time fsck of the mounted root), motd and login banner
FILESEXTRAPATHS:prepend := "${THISDIR}/files:"
SRC_URI += "file://printserv-issue"

do_install_basefilesissue:append() {
    cat ${WORKDIR}/printserv-issue >> ${D}${sysconfdir}/issue
}
