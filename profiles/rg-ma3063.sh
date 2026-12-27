# desc: Ruijie RG-MA3063 (CMCC variant, hardware 1.00, machid 0x8040000, AP-MP02.1)
# Hardware: IPQ5018 + QCN6122 + QCA8337, 128 MiB SPI-NAND (Macronix MX35UF1GE4AC), 256 MB RAM
# Sumber: https://github.com/REITZG1/openwrt-ruijie-rg-ma3063

PROFILE_HOST_DEFAULT="192.168.10.1"
PROFILE_OPENWRT_HOST="192.168.1.1"

# Slot rootfs yang dituju (slot 1 = rootfs_1, mtd16)
PROFILE_ROOTFS_TARGET_MTD="16"
PROFILE_ROOTFS_TARGET_NAME="rootfs_1"

# U-Boot custom IPQ50XX-Uboot v0.3.0 (shellinstall-test.6)
UBOOT_URL="https://github.com/FlyFish-go/IPQ50XX-Uboot/releases/download/v0.3.0/IPQ50XX-Uboot-v0.3.0-shellinstall-test.6.zip"
# CATATAN: file di atas adalah ZIP berisi 16 partisi boot-critical.
# Ekstrak biner U-Boot-nya sebelum dipakai; install.sh mengharapkan .bin mentah.
UBOOT_SHA256=""

# OpenWrt REITZG1 r3 (OpenWrt 25.12.5, kernel 6.12.94)
FW_URL="https://github.com/REITZG1/openwrt-ruijie-rg-ma3063/releases/download/v25.12.5-ma3063-r3/openwrt-qualcommax-ipq50xx-ruijie_rg-ma3063-squashfs-factory.ubi"
FW_SHA256="d2953504120d42fcd7d856175d236a7ce9ece981607882d59201eff3e2e2a622"

# Login stock: aktifkan dulu mode pabrik
#   curl "http://192.168.10.1/__factory_verify_mode__"
# lalu SSH: admin / wifi@cmcc (uid=0 root)
# Setelah jadi OpenWrt: root / <password yang kamu set>
