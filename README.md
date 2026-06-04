# Farewell Party — Catatan Pengerjaan Saya (Praktikum SISOP Modul 5)

Di sini aku menuliskan alur pengerjaan yang aku lakukan untuk menyelesaikan Soal 1. Aku menulis dari sudut pandangku, menjelaskan bagaimana aku membangun artefak, apa yang aku cek, dan bagaimana aku menjalankan hasilnya ketika menguji di mesin pengembangan.

## Ringkasan singkat

Intinya aku membuat sebuah lingkungan bootable sederhana dinamakan Farewell Party. Komponen yang kubuat adalah:
- kernel Linux (6.1.1) -> `osboot/bzImage`
- initramfs single-user -> `osboot/single.gz`
- initramfs multi-user -> `osboot/multi.gz`
- ISO bootable dengan GRUB -> `osboot/farewell.iso`
- skrip pembantu: `qemu.sh`, `backup.sh`, `kernel.sh`, `single.sh`, `multi.sh`, `iso.sh`

Semua artefak tersebut kubangun menggunakan skrip di folder `soal_1/` agar proses bisa diulang.

## Struktur singkat repo yang kupakai

- `.config` (fragmen konfigurasi kernel yang kupakai saat build)
- `kernel.sh` (membangun `bzImage`)
- `single.sh` (membangun single-user initramfs)
- `multi.sh` (membangun multi-user initramfs)
- `iso.sh` (membuat ISO dengan GRUB)
- `qemu.sh` (menjalankan QEMU dalam mode single/multi/all)
- `backup.sh` (mengarsip hasil build ke osboot/)
- `osboot/` (tempat keluaran: `bzImage`, `single.gz`, `multi.gz`, `farewell.iso`)

## Alur pengerjaan yang aku jalani

1) Aku mulai dari kernel: menjalankan `./kernel.sh` untuk mengunduh sumber Linux 6.1.1 (jika belum ada), menerapkan fragment `.config`, lalu menjalankan `make bzImage`. Outputnya kubiarkan di `osboot/bzImage`.

2) Untuk userland, aku memilih Alpine minirootfs sebagai basis karena ringkas dan mudah dikustom. `single.sh` kubuat untuk single-user minimal, memastikan ada `inittab`, `rcS` dan getty serial supaya aku bisa login lewat `ttyS0` di QEMU.

3) `multi.sh` kubuat untuk environment multi-user. Aku membuat user `henn`, `hann`, `viii`, `kids` sesuai soal, menaruh password terenkripsi di `/etc/shadow`, menyiapkan `party` (wrapper ke `apk`) dan menaruh demo FUSE di `/root/fuse3_demo.sh`.

4) Setelah kedua initramfs tersedia, aku menjalankan `iso.sh` untuk membuat `osboot/farewell.iso` yang memuat menu GRUB sederhana: pilihan boot single atau multi.

5) Untuk pengujian aku menggunakan `qemu.sh`. Script ini menerima `--single`, `--multi`, dan `--all` (boot dari ISO). QEMU dijalankan dengan jaringan user-mode (`-nic user,model=virtio-net-pci`) — DHCP via `udhcpc` dipanggil di `rcS` guest.

6) Selama pengujian aku menambahkan skrip verifikasi singkat yang berjalan otomatis di boot (hanya sementara) untuk mengecek: apakah DHCP berhasil, apakah `wget` bisa mengambil `example.com`, apakah `party` ada dan apakah user yang dibuat muncul. Ini membantu mempercepat debugging.

## Cara aku menjalankan dan menguji (alur yang kubagikan)

Berikut adalah alur perintah yang kubiasakan ketika ingin membangun dan menguji dari awal (dari folder `soal_1`):

1) Build kernel & artefak (urut):

```bash
./kernel.sh        # hasil: osboot/bzImage
./single.sh        # hasil: osboot/single.gz
./multi.sh         # hasil: osboot/multi.gz
./iso.sh           # hasil: osboot/farewell.iso
```

Catatan: `kernel.sh` sengaja dibuat supaya melewati build jika `osboot/bzImage` sudah ada — gunakan `./kernel.sh --force` bila ingin memaksa rebuild.

2) Boot cepat untuk cek manual (aku biasanya mulai dari multi):

```bash
./qemu.sh --multi
# atau single ketika ingin akses root langsung
./qemu.sh --single
```

Di konsol serial (ttyS0) nanti muncul prompt login. Contoh credential yang kubuat untuk pengujian:

- root / root123
- henn / henn123
- hann / hann123
- viii / viii123
- kids / kids123

3) Hal-hal yang kusaring saat masuk ke guest:
- Cek banner dan prompt serial (pastikan `getty` berjalan di `ttyS0`).
- Cek alamat DHCP yang didapat (`udhcpc` akan menampilkan lease jika sukses).
- Cek apakah `wget http://example.com` berhasil (HTTP biasanya oke, ICMP/ping kadang terblokir oleh SLIRP).
- Periksa `party --version` atau `apk --version` untuk memastikan wrapper ada.

4) Jika ingin otomatisasi singkat, aku menambahkan skrip `etc/verify.sh` di initramfs yang mencetak hasil pengecekan jaringan, HTTP, dan apakah `party` tersedia. Itu kubaca dari output serial ketika QEMU boot.

5) Untuk FUSE demo (opsional): aku menaruh `/root/fuse3_demo.sh` yang akan meng-install dependensi via `party` (jika paket tersedia), mengkompilasi program FUSE kecil, lalu mount dan baca file contoh. Untuk menjalankan manual di guest:

```sh
party update
party add --no-cache fuse3 fuse3-dev gcc musl-dev make
/root/fuse3_demo.sh
```

6) Backup hasil build:

```bash
./backup.sh
# menghasilkan file osboot/farewell_backup_[STAMP].zip
```

## Apa yang perlu diperhatikan (catatan pengujian yang kutemukan)

- DHCP lewat QEMU user-mode sudah kuberhasilkan pada beberapa run, tapi kadang `udhcpc` sempat melaporkan "Network is down" jika interface belum hadir — oleh karena itu di `rcS` aku menambahkan loop tunggu interface dan pengecekan carrier sebelum memanggil `udhcpc`.
- `ping` ke alamat publik sering kali gagal (100% packet loss) karena keterbatasan SLIRP terhadap ICMP; namun `wget` (HTTP) biasanya berhasil — jadi untuk verifikasi koneksi aku mengandalkan `wget`.
- Jangan jalankan host `setfacl` agar mencoba mencocokkan user guest: ACL harus diterapkan di dalam guest pada waktu boot, bukan di host.
- Jika ingin percepatan build kernel, bisa gunakan cache hasil build atau tidak membangun kernel setiap kali (cara ini kubuat di `kernel.sh`).

## Artefak yang kubangun

- osboot/bzImage
- osboot/single.gz
- osboot/multi.gz
- osboot/farewell.iso
- osboot/farewell_backup_[DDMMYYYY-HHMMSS].zip

Jika kamu ingin, aku bisa mengeksekusi satu run pengujian lagi (mis. boot `--multi` dan menjalankan demo FUSE otomatis), lalu mengunggah potongan log hasil boot untuk bukti verifikasi. Mau aku jalankan sekarang? 
