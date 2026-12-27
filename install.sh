#!/usr/bin/env bash
#
# router-installer: otomatisasi pemasangan OpenWrt custom pada router
# Qualcomm IPQ50xx (Ruijie RG-MA3063 dan model lain yang punya profil).
#
# Alur kerja (mengikuti proses manual yang sudah terbukti):
#   1. Login SSH ke firmware stock (via mode pabrik + password SSH tersembunyi)
#   2. Backup seluruh flash (17 partisi MTD) ke PC
#   3. Tulis U-Boot custom (IPQ50XX-Uboot) ke slot APPSBL
#   4. Tulis firmware OpenWrt (factory.ubi) ke slot rootfs yang tidak dipakai
#   5. Patch BOOTCONFIG agar boot dari slot yang baru diflash
#   6. Reboot + verifikasi OpenWrt hidup
#
# Pemakaian:
#   ./install.sh --profile rg-ma3063 --host 192.168.10.1
#   ./install.sh --list
#
# Semua aksi destruktif meminta konfirmasi. Backup wajib sebelum flash.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROFILES_DIR="$SCRIPT_DIR/profiles"
WORKDIR="${ROUTER_INSTALLER_DIR:-$SCRIPT_DIR/work}"

# ---------------------------------------------------------------------------
# Utilitas
# ---------------------------------------------------------------------------

log()  { printf '\033[1;34m[info]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[warn]\033[0m %s\n' "$*"; }
err()  { printf '\033[1;31m[error]\033[0m %s\n' "$*" >&2; }
die()  { err "$*"; exit 1; }

have() { command -v "$1" >/dev/null 2>&1; }

require_tools() {
    local missing=0
    for t in ssh scp curl sha256sum python3; do
        have "$t" || { err "tool '$t' tidak ditemukan"; missing=1; }
    done
    [ "$missing" -eq 0 ] || die "install tool yang hilang dulu"
}

# SSH helper: jalankan perintah di router sebagai root.
# Memakai SSH_ASKPASS agar bisa non-interaktif.
ROUTER_USER="root"
ROUTER_HOST=""
ROUTER_PASS=""

ssh_router() {
    local askpass="$WORKDIR/.askpass"
    printf '#!/bin/sh\necho "%s"\n' "$ROUTER_PASS" > "$askpass"
    chmod 700 "$askpass"
    SSH_ASKPASS="$askpass" SSH_ASKPASS_REQUIRE=force DISPLAY=:0 \
    ssh -o ConnectTimeout=10 -o StrictHostKeyChecking=no \
        -o PreferredAuthentications=password -o PubkeyAuthentication=no \
        -o NumberOfPasswordPrompts=1 \
        "$ROUTER_USER@$ROUTER_HOST" "$@"
}

scp_from_router() {
    local askpass="$WORKDIR/.askpass"
    printf '#!/bin/sh\necho "%s"\n' "$ROUTER_PASS" > "$askpass"
    chmod 700 "$askpass"
    SSH_ASKPASS="$askpass" SSH_ASKPASS_REQUIRE=force DISPLAY=:0 \
    scp -o ConnectTimeout=10 -o StrictHostKeyChecking=no \
        -o PreferredAuthentications=password -o PubkeyAuthentication=no \
        "$ROUTER_USER@$ROUTER_HOST:$1" "$2"
}

# Konfirmasi: ketik "yes" untuk lanjut
confirm() {
    local prompt="$1"
    if [ "${ASSUME_YES:-0}" = "1" ]; then
        log "Lewati konfirmasi (ASSUME_YES=1): $prompt"
        return 0
    fi
    printf '\033[1;33m[konfirmasi]\033[0m %s\n' "$prompt"
    printf 'Ketik "yes" untuk lanjut, apa pun untuk batal: '
    read -r ans
    [ "$ans" = "yes" ] || die "Dibatalkan user"
}

usage() {
    sed -n '2,25p' "$0" | sed 's/^# \{0,1\}//'
    exit 0
}

# ---------------------------------------------------------------------------
# Load profile
# ---------------------------------------------------------------------------

PROFILE=""
LIST_ONLY=0

while [ $# -gt 0 ]; do
    case "$1" in
        --profile) PROFILE="$2"; shift 2 ;;
        --host)    ROUTER_HOST="$2"; shift 2 ;;
        --pass)    ROUTER_PASS="$2"; shift 2 ;;
        --user)    ROUTER_USER="$2"; shift 2 ;;
        --yes)     ASSUME_YES=1; shift ;;
        --list)    LIST_ONLY=1; shift ;;
        -h|--help) usage ;;
        *) die "Argumen tidak dikenal: $1 (lihat --help)" ;;
    esac
done

if [ "$LIST_ONLY" = "1" ]; then
    echo "Profil tersedia:"
    for f in "$PROFILES_DIR"/*.sh; do
        [ -e "$f" ] || continue
        name=$(basename "$f" .sh)
        desc=$(grep -m1 '^# desc:' "$f" | sed 's/^# desc: *//')
        printf '  %-20s %s\n' "$name" "$desc"
    done
    exit 0
fi

[ -n "$PROFILE" ] || { usage; }
[ -f "$PROFILES_DIR/$PROFILE.sh" ] || die "Profil '$PROFILE' tidak ada di $PROFILES_DIR/"
# shellcheck disable=SC1090
source "$PROFILES_DIR/$PROFILE.sh"

ROUTER_HOST="${ROUTER_HOST:-$PROFILE_HOST_DEFAULT}"
[ -n "$ROUTER_HOST" ] || die "Host router belum diset (--host)"
[ -n "$ROUTER_PASS" ] || { printf 'Password SSH root router [%s]: ' "$ROUTER_HOST"; read -rs ROUTER_PASS; echo; }

mkdir -p "$WORKDIR/$PROFILE"
BACKUP_DIR="$WORKDIR/$PROFILE/backup"
mkdir -p "$BACKUP_DIR"

# ---------------------------------------------------------------------------
# Langkah 1: login & identifikasi
# ---------------------------------------------------------------------------

log "Profil   : $PROFILE"
log "Router   : $ROUTER_USER@$ROUTER_HOST"
log "Backup ke: $BACKUP_DIR"
echo

log "Langkah 1/6: test login SSH ke firmware stock..."
if ! ssh_router 'echo login-ok' 2>/dev/null | grep -q login-ok; then
    die "Login SSH gagal. Pastikan: (1) mode pabrik diaktifkan via http://$ROUTER_HOST/__factory_verify_mode__, (2) password SSH benar (stock: wifi@cmcc), (3) PC satu subnet dengan router."
fi
log "Login OK."

# ---------------------------------------------------------------------------
# Langkah 2: backup flash
# ---------------------------------------------------------------------------

log "Langkah 2/6: backup flash (bisa 10-30 menit)..."
confirm "Backup seluruh flash sebelum apa pun ditulis?"

MTDS=$(ssh_router 'cat /proc/mtd | tail -n +2 | cut -d: -f1' | tr -d '\r')
[ -n "$MTDS" ] || die "Gagal baca /proc/mtd"

: > "$BACKUP_DIR/SHA256SUMS"
for mtd in $MTDS; do
    name=$(ssh_router "cat /proc/mtd | grep \"^mtd$mtd\" | cut -d\\\" -f2" | tr -d '\r')
    out="$BACKUP_DIR/mtd$mtd.bin"
    if [ -s "$out" ] && [ -f "$BACKUP_DIR/.done-mtd$mtd" ]; then
        log "  mtd$mtd ($name) sudah ada, skip"
        continue
    fi
    log "  backup mtd$mtd ($name)..."
    ssh_router "dd if=/dev/mtd$mtdro bs=4096 2>/dev/null" > "$out"
    # hitung sha256 di router (lebih cepat daripada kirim balik)
    sha=$(ssh_router "dd if=/dev/mtd$mtdro bs=4096 2>/dev/null | sha256sum" | awk '{print $1}' | tr -d '\r')
    echo "$sha  mtd$mtd.bin" >> "$BACKUP_DIR/SHA256SUMS"
    touch "$BACKUP_DIR/.done-mtd$mtd"
done

log "Verifikasi backup..."
( cd "$BACKUP_DIR" && sha256sum -c SHA256SUMS --quiet ) \
    && log "Backup OK: $(ls "$BACKUP_DIR"/mtd*.bin | wc -l) partisi" \
    || die "Backup tidak cocok SHA256, JANGAN lanjut"

# ---------------------------------------------------------------------------
# Langkah 3: tulis U-Boot custom
# ---------------------------------------------------------------------------

log "Langkah 3/6: tulis U-Boot custom ke slot APPSBL (mtd11, mtd12)..."
UBOOT_BIN="$WORKDIR/$PROFILE/u-boot.bin"
if [ ! -s "$UBOOT_BIN" ]; then
    log "Download U-Boot: $UBOOT_URL"
    curl -sL -o "$UBOOT_BIN" "$UBOOT_URL"
fi
[ -s "$UBOOT_BIN" ] || die "U-Boot tidak ada: $UBOOT_BIN"
echo "$UBOOT_SHA256  $UBOOT_BIN" | sha256sum -c --quiet || die "SHA256 U-Boot salah"

confirm "Tulis U-Boot custom ke mtd11 + mtd12? (salah tulis = brick)"

scp_router "$UBOOT_BIN" /tmp/uboot.bin
for mtd in 11 12; do
    log "  flash_erase + nandwrite mtd$mtd..."
    ssh_router "flash_erase /dev/mtd$mtd 0 0 2>&1 | tail -1"
    ssh_router "nandwrite -p /dev/mtd$mtd /tmp/uboot.bin 2>&1 | tail -1"
done
ssh_router 'rm -f /tmp/uboot.bin'
log "U-Boot terpasang di kedua slot APPSBL."

# ---------------------------------------------------------------------------
# Langkah 4: tulis OpenWrt factory.ubi ke slot cadangan
# ---------------------------------------------------------------------------

log "Langkah 4/6: tulis OpenWrt ke slot rootfs cadangan..."
# Router ini boot dari rootfs (slot 0) secara default; kita tulis ke rootfs_1 (slot 1)
ROOTFS_TARGET_MTD="${PROFILE_ROOTFS_TARGET_MTD:-16}"
ROOTFS_TARGET_NAME="${PROFILE_ROOTFS_TARGET_NAME:-rootfs_1}"

FW_FILE="$WORKDIR/$PROFILE/openwrt-factory.ubi"
if [ ! -s "$FW_FILE" ]; then
    log "Download firmware: $FW_URL"
    curl -sL -o "$FW_FILE" "$FW_URL"
fi
[ -s "$FW_FILE" ] || die "Firmware tidak ada: $FW_FILE"
echo "$FW_SHA256  $FW_FILE" | sha256sum -c --quiet || die "SHA256 firmware salah"

confirm "Tulis firmware OpenWrt ke $ROOTFS_TARGET_NAME (mtd$ROOTFS_TARGET_MTD)? Slot lama tetap utuh."

scp_router "$FW_FILE" /tmp/fw.ubi
ssh_router "flash_erase /dev/mtd$ROOTFS_TARGET_MTD 0 0 2>&1 | tail -1"
ssh_router "nandwrite -p /dev/mtd$ROOTFS_TARGET_MTD /tmp/fw.ubi 2>&1 | tail -1"

log "Verifikasi tulis firmware (read-back)..."
fw_sha_local=$(sha256sum "$FW_FILE" | awk '{print $1}')
fw_sha_router=$(ssh_router "dd if=/dev/mtd${ROOTFS_TARGET_MTD}ro bs=4096 2>/dev/null | head -c $(stat -c%s "$FW_FILE") | sha256sum" | awk '{print $1}' | tr -d '\r')
[ "$fw_sha_local" = "$fw_sha_router" ] || die "Read-back firmware TIDAK cocok, jangan reboot"
log "Read-back cocok: $fw_sha_router"
ssh_router 'rm -f /tmp/fw.ubi'

# ---------------------------------------------------------------------------
# Langkah 5: patch BOOTCONFIG agar boot ke slot baru
# ---------------------------------------------------------------------------

log "Langkah 5/6: patch BOOTCONFIG (selector rootfs -> slot 1)..."
confirm "Patch BOOTCONFIG (mtd2, mtd3) agar boot dari $ROOTFS_TARGET_NAME? Ini mengubah bootloader slot selector."

# Backup bootconfig dulu (b64 supaya aman lewat teks)
ssh_router 'dd if=/dev/mtd2ro bs=4096 count=1 2>/dev/null | base64 -w 120' > "$BACKUP_DIR/bootconfig.b64"
ssh_router 'dd if=/dev/mtd3ro bs=4096 count=1 2>/dev/null | base64 -w 120' > "$BACKUP_DIR/bootconfig1.b64"
log "  bootconfig asli dibackup ke $BACKUP_DIR/bootconfig*.b64"

# Offset 0x80 berisi selector slot rootfs (4 byte little-endian).
# 00 00 00 00 = slot 0 (rootfs), 01 00 00 00 = slot 1 (rootfs_1)
ssh_router 'dd if=/dev/mtd2ro bs=4096 count=1 2>/dev/null | dd of=/tmp/bc.bin bs=4096 conv=notrunc 2>/dev/null; printf "\x01\x00\x00\x00" | dd of=/tmp/bc.bin bs=1 seek=128 conv=notrunc 2>/dev/null; echo patched'
for mtd in 2 3; do
    ssh_router "flash_erase /dev/mtd$mtd 0 0 2>&1 | tail -1"
    ssh_router "nandwrite -p /dev/mtd$mtd /tmp/bc.bin 2>&1 | tail -1"
done
ssh_router 'rm -f /tmp/bc.bin'

# verifikasi
sel=$(ssh_router 'dd if=/dev/mtd2ro bs=4096 count=1 2>/dev/null | hexdump -C | grep "^00000080" | awk "{print \$2\$3\$4\$5}"' | tr -d '\r')
[ "$sel" = "01000000" ] || die "Selector BOOTCONFIG tidak terverifikasi: $sel"
log "BOOTCONFIG selector = 01 00 00 00 (slot 1) OK"

# ---------------------------------------------------------------------------
# Langkah 6: reboot & verifikasi
# ---------------------------------------------------------------------------

log "Langkah 6/6: reboot router..."
confirm "Reboot router sekarang? Router akan boot ke OpenWrt di slot $ROOTFS_TARGET_NAME."
ssh_router 'reboot' || true

log "Menunggu router hidup (60-180 detik)..."
sleep 60
for i in 1 2 3 4 5 6 7 8; do
    if ping -c 1 -W 2 "$ROUTER_HOST" >/dev/null 2>&1; then
        log "Router merespons ping setelah $((60 + i*15)) detik."
        break
    fi
    sleep 15
done

log "Verifikasi OpenWrt..."
# IP router bisa berubah (OpenWrt default 192.168.1.1)
NEW_HOST="${PROFILE_OPENWRT_HOST:-192.168.1.1}"
log "  Coba SSH ke $NEW_HOST (password default OpenWrt: kosong, atau yang kamu set)..."
if curl -s -m 8 "http://$NEW_HOST/" | grep -qi luci; then
    log "LuCI aktif di http://$NEW_HOST/ - SELESAI"
else
    warn "LuCI belum terdeteksi di http://$NEW_HOST/. Cek manual:"
    warn "  - PC dapat IP dari DHCP router baru? (default OpenWrt: 192.168.1.x)"
    warn "  - Kalau gagal boot: power cycle, stock masih utuh di slot lain."
    warn "  - Kembali ke stock: restore bootconfig dari $BACKUP_DIR/bootconfig*.b64"
fi

log "Selesai. Backup lengkap ada di: $BACKUP_DIR"
log "SIMPAN folder backup ini. Tanpa itu kamu tidak bisa kembali ke stock dengan mudah."
