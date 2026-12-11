# Sticko Bot — Stiker & Media Studio (Khusus Termux HP • Pairing Code Tanpa QR)

Server Chatbot WhatsApp & HTTP Bridge terpusat untuk aplikasi **Sticko** (Opsi 1): berjalan ringan di **Termux HP Android** menggunakan **Node.js + Baileys + FFmpeg** (100% lokal tanpa API eksternal) dengan login **8-digit Pairing Code (tanpa QR)**.

---

## 1. Fitur Aktif (Komunikasi Wajib Menggunakan Prefix `!`)

Seluruh interaksi chat dengan bot selalu diawali prefix **`!`**. Pesan biasa tanpa `!` tidak akan memicu bot agar chat pribadi maupun grup tetap rapi.

### Stiker & Media Studio
| Perintah | Alias | Cara Pakai & Fungsi |
| :--- | :--- | :--- |
| `!sa [Paket\|Author]` | `!stikeraudio`, `!audio` | Kirim/balas video bersuara (≤ 15 dtk) → **Stiker Audio bersuara** |
| `!s [Paket\|Author]` | `!stiker`, `!sticker` | Kirim/balas foto, GIF, atau video (≤ 15 dtk) → **Stiker WA statis/animasi** |
| `!wm Paket\|Author` | `!take`, `!steal` | Balas stiker → **Ubah watermark nama paket & author EXIF** |
| `!toimg` | `!toimage` | Balas stiker → **Konversi balik ke gambar PNG** |
| `!tovid` / `!togif` | `!tovideo`, `!tomp4` | Balas stiker → **Konversi ke video MP4** (`!togif` sebagai GIF loop) |
| `!tomp3` | `!toaudio` | Kirim/balas video atau voice note → **Ekstrak audio MP3** |
| `!tovn` | `!toptt` | Kirim/balas video atau audio → **Ubah menjadi Voice Note (PTT)** dengan gelombang suara |
| `!smeme Atas\|Bawah` | `!stickermeme` | Kirim/balas foto atau stiker → **Buat stiker meme** dengan teks atas & bawah |
| `!brat Teks` | `!stikerbrat`, `!sbrat` | Kirim/balas teks → **Buat stiker teks gaya brat** (opsi `-hitam`, `-hijau`) |

### Info & Sistem
| Perintah | Alias | Fungsi |
| :--- | :--- | :--- |
| `!menu` | `!help`, `!start` | Menampilkan info bot, status aktif, & seluruh daftar perintah |
| `!status` | `!ping`, `!runtime` | Cek latensi respon, uptime, memori RAM, antrean media, & status Bridge Sticko |
| `!sticko` | `!apk` | Panduan menghubungkan aplikasi Android Sticko ke bot |

---

## 2. Struktur Modular Kode

```text
bot/sticko-audio-bot/
├── index.js                 # Socket Baileys, sesi E2EE aman, HTTP Bridge APK Sticko
├── assets/
│   └── sticko-banner.webp   # Banner header Sticko 4K 16:9 (3840x2160) untuk pesan !menu & !sticko
├── commands/
│   ├── index.js             # Router prefix `!`, menu dinamis `!menu`, cooldown & antrean media
│   └── media-studio.js      # Modul Stiker & Media Studio (!sa, !s, !wm, !toimg, !tovid, !tomp3, !tovn, !smeme, !brat)
├── lib/
│   ├── webp-exif.js         # Parser RIFF WebP & injektor EXIF WhatsApp murni Node.js (0 dependensi)
│   ├── media.js             # Konverter lokal FFmpeg (WebP, Opus, MP3, MP4, PNG, Meme, Waveform)
│   └── wa-media.js          # Uploader media atomik (anti-truncate Termux) & proto stiker audio
├── test/
│   └── media-studio.test.js # Pengujian otomatis seluruh konverter & router (`npm test`)
├── start-termux.sh          # Skrip start otomatis Termux + Cloudflare Tunnel
└── sync-github-url.sh       # Sinkronisasi URL tunnel ke `audio_bot_server.json`
```

---

## 3. Instalasi Awal di Termux HP Android

Gunakan **Termux versi F-Droid / GitHub** (bukan versi lawas Play Store), lalu jalankan:

```bash
pkg update && pkg upgrade -y
pkg install nodejs-lts ffmpeg libwebp git cloudflared resolv-conf -y
git clone https://github.com/vikri546/sticko.git
cd sticko/bot/sticko-audio-bot
npm install
```

*(Paket `libwebp` bersifat opsional, tetapi disarankan di Termux lawas agar `!tovid` pada stiker animasi tetap mulus di semua versi FFmpeg.)*

Jika sudah pernah clone sebelumnya, cukup perbarui kode di Termux:

```bash
cd ~/sticko
git pull --rebase origin main
cd bot/sticko-audio-bot
npm test
```

---

## 4. Menjalankan Bot dengan Pairing Code (Tanpa Scan QR)

```bash
bash start-termux.sh
```

1. Skrip otomatis mengaktifkan `termux-wake-lock` dan membuka URL publik **Cloudflare Tunnel** (`https://xxxx.trycloudflare.com`).
2. Saat diminta nomor WhatsApp bot: ketik format `08xxx` atau `628xxx`, lalu tekan **Enter**.
3. Masukkan **8-digit Kode Pairing** di WhatsApp HP bot: **Titik Tiga** → **Perangkat Tertaut** → **Tautkan Perangkat** → **Tautkan dengan nomor telepon saja**.
4. Setelah terhubung, kirim `!menu` ke nomor bot untuk memverifikasi seluruh perintah aktif.

---

## 5. Sinkronisasi URL ke Semua Pengguna APK Sticko

Di sesi Termux ke-2 (geser dari kiri → **New Session**), jalankan:

```bash
cd ~/sticko/bot/sticko-audio-bot
bash sync-github-url.sh
```

Skrip otomatis memperbarui `audio_bot_server.json` di GitHub sehingga pengguna APK Sticko langsung terhubung tanpa rebuild APK.
