SUMMARY = "printserv – headless network print server image for the Orange Pi 3G-IoT-B"
LICENSE = "MIT"

# Dropbear instead of OpenSSH: OpenSSH 9.6's pre-authentication child is aborted (SIGABRT)
# on the 3.4 vendor kernel right before KEXINIT ("Connection reset"); Dropbear has no
# privilege-separation chroot and falls back to /dev/urandom without getrandom().
IMAGE_FEATURES += "ssh-server-dropbear"
IMAGE_INSTALL = "packagegroup-core-boot packagegroup-printserv ${CORE_IMAGE_EXTRA_INSTALL}"
IMAGE_LINGUAS = ""

inherit core-image extrausers

# Free space in the generated ext4 image (KiB). The file system is NOT grown to the card size
# at first boot by default: the online resize of the 3.4 kernel corrupted the free block
# counter on the real board (FIRSTBOOT_RESIZE in printserv.conf). 512 MB is plenty for a
# print server (logs in RAM, print jobs of a few MB).
IMAGE_ROOTFS_EXTRA_SPACE = "524288"

# Predefined users (values from local.conf):
#  * ${PRINTSERV_ADMIN_USER}: SSH login, sudo, CUPS + web interface administration
#  * print: Samba account for Windows clients (password set on first boot)
# The root account stays locked; use sudo.
EXTRA_USERS_PARAMS = "\
    useradd -m -s /bin/sh -c 'printserv administrator' -G sudo,lpadmin \
        -p '${PRINTSERV_ADMIN_PASSWORD_HASH}' ${PRINTSERV_ADMIN_USER}; \
    useradd -r -M -d /nonexistent -s /bin/false -c 'SMB print account' print; \
"

# Bake an optional WiFi network into the image (PRINTSERV_WIFI_SSID / _PSK in local.conf)
# – done by the printserv-network recipe.

ROOTFS_POSTPROCESS_COMMAND += "printserv_rootfs_info; "
printserv_rootfs_info() {
    echo "${DISTRO_NAME} ${DISTRO_VERSION} for ${MACHINE}, image ${IMAGE_NAME}" \
        > ${IMAGE_ROOTFS}${sysconfdir}/printserv-image
}
