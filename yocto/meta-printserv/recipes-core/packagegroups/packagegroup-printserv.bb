SUMMARY = "printserv: everything the print server needs on top of packagegroup-core-boot"
PACKAGE_ARCH = "${MACHINE_ARCH}"
inherit packagegroup

RDEPENDS:${PN} = "\
    netbase init-ifupdown busybox-syslog \
    printserv-base \
    printserv-network \
    printserv-manager \
    cups cups-webif cups-filters ghostscript foo2zjs \
    ttf-dejavu-sans-mono fontconfig-utils \
    avahi-daemon dbus \
    samba \
    wsdd \
    sudo openssh-sftp-server \
    e2fsprogs-resize2fs e2fsprogs-e2fsck \
    iw \
    ${MACHINE_EXTRA_RRECOMMENDS} \
"
