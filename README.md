# router-installer

Installer OpenWrt otomatis untuk router Qualcomm IPQ50xx. Mengotomatiskan seluruh
proses yang dilakukan manual untuk Ruijie RG-MA3063 (CMCC variant): login SSH ke
firmware stock, backup flash, pasang U-Boot custom, tulis OpenWrt ke slot cadangan,
patch BOOTCONFIG, reboot, verifikasi.

## Cara pakai

```bash
# lihat daftar profil
./install.sh --list

# jalankan untuk RG-MA3063 (router di 192.168.10.1)
./install.sh --profile rg-ma3063 --host 192.168.10.1

# tanpa konfirmasi tiap langkah (hati-hati)
ASSUME_YES=1 ./install.sh --profile rg-ma3063
```

Script akan menanyakan password SSH root router saat dijalankan (atau pakai `--pass`).

## Yang dilakukan script (6 langkah)

1. **Login SSH** ke firmware stock. Untuk RG-MA3063: aktifkan dulu mode pabrik
   dengan membuka `http://192.168.10.1/__factory_verify_mode__` di browser, lalu
   login SSH `admin` / `wifi@cmcc` (di dalam dapat `uid=0` root).
2. **Backup seluruh flash**: 17+ partisi MTD di-`dd` satu per satu ke PC,
   diverifikasi SHA256. Folder backup wajib disimpan.
3. **Tulis U-Boot custom** (IPQ50XX-Uboot) ke slot APPSBL (`mtd11`, `mtd12`).
4. **Tulis firmware OpenWrt** (`factory.ubi`) ke slot rootfs cadangan
   (`rootfs_1` = mtd16). Slot lama (stock) dibiarkan utuh sebagai fallback.
5. **Patch BOOTCONFIG** (`mtd2`, `mtd3`): ubah selector rootfs di offset `0x80`
   dari `00 00 00 00` (slot 0) ke `01 00 00 00` (slot 1). Bootconfig asli
   di-backup dulu ke `work/<profil>/backup/bootconfig*.b64`.
6. **Reboot + verifikasi**: tunggu router hidup, cek LuCI di `http://192.168.1.1`.

## Menambah model router baru

Buat file baru `profiles/<nama-model>.sh`, copy dari profil yang mirip, lalu ubah:

```sh
# desc: <nama router + varian hardware>
PROFILE_HOST_DEFAULT="192.168.10.1"
PROFILE_OPENWRT_HOST="192.168.1.1"
PROFILE_ROOTFS_TARGET_MTD="16"     # nomor MTD slot rootfs cadangan
PROFILE_ROOTFS_TARGET_NAME="rootfs_1"
UBOOT_URL="..."                    # URL U-Boot custom untuk SoC ini
UBOOT_SHA256="..."                 # sha256 U-Boot
FW_URL="..."                       # URL factory.ubi OpenWrt
FW_SHA256="..."                    # sha256 factory.ubi
```

Syarat model didukung: SoC Qualcomm IPQ50xx, firmware stock punya celah SSH root
(mode pabrik), layout MTD punya dua slot rootfs (rootfs + rootfs_1), dan BOOTCONFIG
pakai selector di offset `0x80`. Kalau modelnya tidak punya dual-slot, langkah 5
(patch BOOTCONFIG) harus dilewati/diubah.

## Jangan

- Jangan jalankan tanpa backup. Backup di `work/<profil>/backup/` adalah satu-satunya
  jalan kembali ke stock.
- Jangan tulis partisi `SBL1`, `MIBIB`, `BOOTCONFIG/1` (kecuali lewat langkah 5),
  `QSEE`, `DEVCFG`, `CDT`, `APPSBLENV`, `ART`, `TRAINING`, `productinfo`, `data`.
- Jangan pakai `bootconfig set all` di mesin ini (QSEE/DEVCFG/CDT slot cadangan kosong).
- Jangan matikan router saat `nandwrite` berjalan.

## Kalau gagal boot setelah flash

Stock tetap utuh di slot satunya. Kembalikan BOOTCONFIG selector ke `00 00 00 00`
(restore dari `work/<profil>/backup/bootconfig*.b64`) lalu power cycle. Router ini
tidak punya auto-fallback di U-Boot custom.

## Kredit

- U-Boot: [FlyFish-go/IPQ50XX-Uboot](https://github.com/FlyFish-go/IPQ50XX-Uboot)
- Firmware RG-MA3063: [REITZG1/openwrt-ruijie-rg-ma3063](https://github.com/REITZG1/openwrt-ruijie-rg-ma3063)
- Alternatif NSS: [kuncy7/openwrt-nss-edma](https://github.com/kuncy7/openwrt-nss-edma),
  [FlyFish-go/H3C-Magic-NSS](https://github.com/FlyFish-go/H3C-Magic-NSS)
