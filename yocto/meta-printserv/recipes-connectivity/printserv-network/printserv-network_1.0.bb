SUMMARY = "printserv WiFi client: wpa_supplicant + DHCP on wlan0, printserv-wifi tool"
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

SRC_URI = "file://printserv-network.init \
           file://printserv-wifi \
           file://wpa_supplicant.conf.in"
S = "${WORKDIR}"

inherit update-rc.d

INITSCRIPT_NAME = "printserv-network"
INITSCRIPT_PARAMS = "start 06 2 3 4 5 . stop 89 0 1 6 ."

PRINTSERV_WIFI_SSID ??= ""
PRINTSERV_WIFI_PSK ??= ""
PRINTSERV_WIFI_COUNTRY ??= "DE"

do_install() {
    install -D -m 0755 ${WORKDIR}/printserv-network.init ${D}${sysconfdir}/init.d/printserv-network
    install -D -m 0755 ${WORKDIR}/printserv-wifi ${D}${sbindir}/printserv-wifi

    install -d ${D}${sysconfdir}
    sed -e 's|@COUNTRY@|${PRINTSERV_WIFI_COUNTRY}|' ${WORKDIR}/wpa_supplicant.conf.in \
        > ${D}${sysconfdir}/wpa_supplicant.conf
    if [ -n "${PRINTSERV_WIFI_SSID}" ]; then
        printf 'network={\n\tssid="%s"\n\tpsk="%s"\n\tkey_mgmt=WPA-PSK\n\tscan_ssid=1\n}\n' \
            "${PRINTSERV_WIFI_SSID}" "${PRINTSERV_WIFI_PSK}" >> ${D}${sysconfdir}/wpa_supplicant.conf
    fi
    chmod 0600 ${D}${sysconfdir}/wpa_supplicant.conf
}

CONFFILES:${PN} = "${sysconfdir}/wpa_supplicant.conf"
RDEPENDS:${PN} = "wpa-supplicant wpa-supplicant-cli wpa-supplicant-passphrase busybox-udhcpc iw"
