SUMMARY = "MT6572 CONSYS WiFi firmware and MediaTek WMT user space helpers (Orange Pi 3G-IoT)"
DESCRIPTION = "Firmware and the two closed-source helpers (wmt_loader, 6620_launcher) needed \
by the vendor Linux 3.4 kernel to power up the MT6572 connectivity subsystem (CONSYS) and \
create the wlan0 interface. Taken unmodified from the Orange Pi 3G-IoT BSP."
LICENSE = "CLOSED"

# Orange Pi 3G-IoT BSP "external" repository, pinned revision
OPI_EXT_REV = "b8a66e9bde91d75a8535dc6342d668efb6ab14ee"
OPI_EXT = "https://raw.githubusercontent.com/orangepi-xunlong/OrangePi3G-iot_external/${OPI_EXT_REV}"

SRC_URI = " \
    ${OPI_EXT}/firmware/WMT_SOC.cfg;name=wmtcfg;downloadfilename=opi3g-${OPI_EXT_REV}-WMT_SOC.cfg \
    ${OPI_EXT}/firmware/mt6572_82_patch_e1_0_hdr.bin;name=patch0;downloadfilename=opi3g-${OPI_EXT_REV}-mt6572_82_patch_e1_0_hdr.bin \
    ${OPI_EXT}/firmware/mt6572_82_patch_e1_1_hdr.bin;name=patch1;downloadfilename=opi3g-${OPI_EXT_REV}-mt6572_82_patch_e1_1_hdr.bin \
    ${OPI_EXT}/firmware/WIFI_RAM_CODE_SOC;name=ramsoc;downloadfilename=opi3g-${OPI_EXT_REV}-WIFI_RAM_CODE_SOC \
    ${OPI_EXT}/firmware/WIFI_RAM_CODE;name=ram;downloadfilename=opi3g-${OPI_EXT_REV}-WIFI_RAM_CODE \
    ${OPI_EXT}/wmt_loader;name=loader;downloadfilename=opi3g-${OPI_EXT_REV}-wmt_loader \
    ${OPI_EXT}/6620_launcher;name=launcher;downloadfilename=opi3g-${OPI_EXT_REV}-6620_launcher \
    file://mt6572-wifi.init \
    file://mt6572-wifi-nvram \
    file://WIFI.default \
"
SRC_URI[wmtcfg.sha256sum]   = "cea0a94b8a88e9c24e6835446ebc3106d7b100c3709ea98e8bb7368689c8a2b5"
SRC_URI[patch0.sha256sum]   = "ecc816195dc58ec5bbe5f5d8901edbc5fd8ffd3e2114cdcb4fcf822ac436cb99"
SRC_URI[patch1.sha256sum]   = "5e9e45c95c9a219d2565a7eb2dff6535c184b314be7e05e92e6483cb7356b116"
SRC_URI[ramsoc.sha256sum]   = "f90f7d4a56b970a3dca31585c50be621a657b63cec6578c84380519e2b0a46f8"
SRC_URI[ram.sha256sum]      = "9a891c135505ea588ad5b1660e1d4dc64e91aa9ca0a6c6975c12de0ca5259fdb"
SRC_URI[loader.sha256sum]   = "25d3e837617aef60c5ff268305de2f1ce94e2f1a4df4ba80a716f3b0e0f122db"
SRC_URI[launcher.sha256sum] = "c7d62e72a290de8c63ba537247b2192b190a5823cb9d6283840998c1f7375c4d"

S = "${WORKDIR}"

COMPATIBLE_MACHINE = "orangepi-3giot-b"

inherit update-rc.d

INITSCRIPT_NAME = "mt6572-wifi"
INITSCRIPT_PARAMS = "start 05 2 3 4 5 . stop 90 0 1 6 ."

do_install() {
    # The vendor kernel reads WMT_SOC.cfg from /system/etc/firmware and the
    # WiFi RAM code from /etc/firmware (hard coded filp_open() paths).
    install -d ${D}/system/etc/firmware
    for f in WMT_SOC.cfg mt6572_82_patch_e1_0_hdr.bin mt6572_82_patch_e1_1_hdr.bin \
             WIFI_RAM_CODE_SOC WIFI_RAM_CODE; do
        install -m 0644 ${WORKDIR}/opi3g-${OPI_EXT_REV}-$f ${D}/system/etc/firmware/$f
    done
    install -d ${D}${sysconfdir}
    ln -sf /system/etc/firmware ${D}${sysconfdir}/firmware

    # Pre-built helpers (ARM EABI5 hard-float, glibc, only need libc.so.6)
    install -d ${D}${sbindir}
    install -m 0755 ${WORKDIR}/opi3g-${OPI_EXT_REV}-wmt_loader ${D}${sbindir}/wmt_loader
    install -m 0755 ${WORKDIR}/opi3g-${OPI_EXT_REV}-6620_launcher ${D}${sbindir}/6620_launcher

    install -d ${D}${sysconfdir}/init.d
    install -m 0755 ${WORKDIR}/mt6572-wifi.init ${D}${sysconfdir}/init.d/mt6572-wifi

    # WiFi NVRAM (MAC address, calibration): helper + MediaTek default (512 bytes,
    # WIFI_CFG_PARAM_STRUCT compiled from the BSP's CFG_WIFI_Default.h, see BUILD_GUIDE)
    install -m 0755 ${WORKDIR}/mt6572-wifi-nvram ${D}${sbindir}/mt6572-wifi-nvram
    install -D -m 0644 ${WORKDIR}/WIFI.default ${D}${datadir}/mt6572-wifi/WIFI.default
}

FILES:${PN} = "/system ${sysconfdir}/firmware ${sbindir} ${sysconfdir}/init.d ${datadir}/mt6572-wifi"
RDEPENDS:${PN} = "python3-core python3-crypt"

# Prebuilt binaries: skip QA checks that only make sense for code we compile
# prebuilt vendor binaries (2016, 32-bit time_t ABI) - cannot be rebuilt
INSANE_SKIP:${PN} = "already-stripped ldflags arch"
# (the 32bit-time check reads the recipe-level variable)
INSANE_SKIP += "32bit-time"
INHIBIT_PACKAGE_STRIP = "1"
INHIBIT_SYSROOT_STRIP = "1"
