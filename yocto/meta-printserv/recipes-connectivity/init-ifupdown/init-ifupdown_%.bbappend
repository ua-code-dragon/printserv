# printserv: only the loopback interface is handled by ifupdown,
# wlan0 is managed by printserv-network (wpa_supplicant + udhcpc).
FILESEXTRAPATHS:prepend := "${THISDIR}/files:"
