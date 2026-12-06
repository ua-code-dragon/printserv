SUMMARY = "printserv base settings: configuration file, first boot, zram swap, NTP, sudo rules"
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

SRC_URI = "file://printserv.conf \
           file://printserv-firstboot.init \
           file://zram-swap.init \
           file://ntpd.init \
           file://ntpd-sync-hwclock \
           file://sudoers-printserv \
           file://90-printserv.conf \
           file://sysctl.init"
S = "${WORKDIR}"

inherit update-rc.d

# update-rc.d handles one script per package -> one package per init script
PACKAGES =+ "${PN}-firstboot ${PN}-zram ${PN}-ntpd"
INITSCRIPT_PACKAGES = "${PN} ${PN}-firstboot ${PN}-zram ${PN}-ntpd"
INITSCRIPT_NAME:${PN} = "printserv-sysctl"
INITSCRIPT_PARAMS:${PN} = "start 30 S ."
INITSCRIPT_NAME:${PN}-firstboot = "printserv-firstboot"
INITSCRIPT_PARAMS:${PN}-firstboot = "start 03 2 3 4 5 ."
INITSCRIPT_NAME:${PN}-zram = "zram-swap"
INITSCRIPT_PARAMS:${PN}-zram = "start 04 2 3 4 5 . stop 95 0 1 6 ."
INITSCRIPT_NAME:${PN}-ntpd = "ntpd"
INITSCRIPT_PARAMS:${PN}-ntpd = "start 25 2 3 4 5 . stop 15 0 1 6 ."

do_install() {
    install -D -m 0644 ${WORKDIR}/printserv.conf ${D}${sysconfdir}/printserv/printserv.conf
    install -D -m 0755 ${WORKDIR}/sysctl.init ${D}${sysconfdir}/init.d/printserv-sysctl
    install -D -m 0644 ${WORKDIR}/90-printserv.conf ${D}${sysconfdir}/sysctl.d/90-printserv.conf
    install -D -m 0755 ${WORKDIR}/printserv-firstboot.init ${D}${sysconfdir}/init.d/printserv-firstboot
    install -D -m 0755 ${WORKDIR}/zram-swap.init ${D}${sysconfdir}/init.d/zram-swap
    install -D -m 0755 ${WORKDIR}/ntpd.init ${D}${sysconfdir}/init.d/ntpd
    install -D -m 0755 ${WORKDIR}/ntpd-sync-hwclock ${D}${sysconfdir}/init.d/ntpd-sync-hwclock
    install -D -m 0440 ${WORKDIR}/sudoers-printserv ${D}${sysconfdir}/sudoers.d/printserv
    install -d ${D}${localstatedir}/lib/printserv
    printf 'printserv %s (built %s)\n' "${DISTRO_VERSION}" "${DATETIME}" > ${D}${sysconfdir}/printserv-release
}
do_install[vardepsexclude] = "DATETIME"

CONFFILES:${PN} = "${sysconfdir}/printserv/printserv.conf"
FILES:${PN} = "${sysconfdir}/printserv ${sysconfdir}/printserv-release ${sysconfdir}/sudoers.d \
               ${sysconfdir}/sysctl.d ${sysconfdir}/init.d/printserv-sysctl ${localstatedir}/lib/printserv"
FILES:${PN}-firstboot = "${sysconfdir}/init.d/printserv-firstboot"
FILES:${PN}-zram = "${sysconfdir}/init.d/zram-swap"
FILES:${PN}-ntpd = "${sysconfdir}/init.d/ntpd ${sysconfdir}/init.d/ntpd-sync-hwclock"

RDEPENDS:${PN} = "${PN}-firstboot ${PN}-zram ${PN}-ntpd sudo"
RDEPENDS:${PN}-firstboot = "e2fsprogs-resize2fs"
RDEPENDS:${PN}-ntpd = "busybox"
