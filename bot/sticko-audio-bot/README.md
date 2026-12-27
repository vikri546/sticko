# Sticko Bot — WhatsApp Sticker & Media Studio

A self-hosted WhatsApp chatbot and HTTP media bridge for the **Sticko** Android app. Built with **Node.js**, **Baileys**, and **FFmpeg**, it performs all media conversion locally on Android Termux (or any Linux/macOS host) with zero external conversion APIs and authenticates via an **8-digit Pairing Code** (no QR scan required).

---

## Key Capabilities

- **Audio Stickers (`!sa`):** Converts voiced videos up to **30 seconds** into WhatsApp sound stickers (`512x512` animated WebP + 48 kbps Ogg Opus audio) with locked A/V timeline synchronization and trailing silence cushioning.
- **Animated & Static Stickers (`!s`):** Converts images, GIFs, and videos up to **15 seconds** into `512x512` WebP stickers (`<= 100 KB` static, `<= 500 KB` animated) with adaptive FPS and accurate BT.709 color preservation.
- **Media Studio Tools:** Sticker watermark editing (`!wm`), reverse conversion (`!toimg`, `!tovid`, `!togif`), audio extraction (`!tomp3`, `!tovn`), meme stickers (`!smeme`), and brat-style text stickers (`!brat`).
- **Sticko App HTTP Bridge:** Exposes `/api/status` and `/api/send-audio-sticker` over Cloudflare Tunnel so Sticko Android users can dispatch sound stickers directly to WhatsApp.
- **Termux Always-On Reliability:** Includes WebSocket and Wi-Fi/tunnel keep-alive heartbeats, automatic crash recovery for both `node` and `cloudflared`, structured `[HH:MM:SS] level | message` terminal logging, and an Android Doze/Phantom Process setup script.

---

## Commands

All chat commands require the **`!`** prefix so regular private and group messages are ignored.

### Sticker & Media Studio

| Command | Aliases | Description |
| :--- | :--- | :--- |
| `!sa [Pack\|Author]` | `!stikeraudio`, `!audio` | Convert a video with audio (`<= 30s`) into a WhatsApp sound sticker |
| `!s [Pack\|Author]` | `!stiker`, `!sticker` | Convert an image, GIF, or video (`<= 15s`) into a static or animated sticker |
| `!wm Pack\|Author` | `!take`, `!steal` | Update the EXIF pack name and author metadata on a replied sticker |
| `!toimg` | `!toimage` | Convert a replied sticker back to a PNG image |
| `!tovid` / `!togif` | `!tovideo`, `!tomp4` | Convert a replied animated sticker to MP4 (`!togif` loops as GIF) |
| `!tomp3` | `!toaudio` | Extract MP3 audio from a video or voice note |
| `!tovn` | `!toptt` | Convert a video or audio clip into a WhatsApp Voice Note (PTT) with waveform |
| `!smeme Top\|Bottom` | `!stickermeme` | Create a meme sticker with top and bottom text from an image or sticker |
| `!brat Text` | `!stikerbrat`, `!sbrat` | Generate a brat-style text sticker (supports `-hitam` and `-hijau` themes) |

### System & Info

| Command | Aliases | Description |
| :--- | :--- | :--- |
| `!menu` | `!help`, `!start` | Display bot status, active hours, and available commands |
| `!status` | `!ping`, `!runtime` | Inspect response latency, uptime, memory usage, queue state, and bridge status |
| `!sticko` | `!apk` | Display instructions for connecting the Sticko Android app |

*Admin-only channel publishing commands (`!setch`, `!postch`) and 24/7 operating-hours bypass are restricted to phone numbers configured locally in `.env` (`BOT_ADMIN_NUMBERS`).*

---

## Project Structure

```text
bot/sticko-audio-bot/
├── index.js                     # Baileys socket, E2EE session handling, HTTP bridge server
├── assets/
│   └── sticko-banner.webp       # 4K 16:9 header banner for !menu and !sticko cards
├── commands/
│   ├── index.js                 # Prefix `!` router, menu builder, schedule guard, media queue
│   ├── media-studio.js          # Core sticker and media studio commands
│   └── channel-studio.js        # Admin-only WhatsApp Channel (!setch, !postch) commands
├── lib/
│   ├── env.js                   # Zero-dependency local .env loader
│   ├── logger.js                # Structured [HH:MM:SS] level | message terminal logger
│   ├── media.js                 # Local FFmpeg converters (WebP, Opus, MP3, MP4, PNG, Meme, Brat)
│   ├── wa-connection.js         # WA Web version resolver, disconnect classifier, keep-alive probe
│   ├── wa-media.js              # Atomic media uploader, bad-request recovery, sound sticker proto
│   └── webp-exif.js             # Pure Node.js RIFF WebP parser and WhatsApp EXIF injector
├── test/                        # Automated Node.js test suite (`npm test`)
├── .env.example                 # Environment variable template (copy to gitignored `.env`)
├── start-termux.sh              # Termux launcher with wake-lock, Cloudflare Tunnel, and auto-restart
├── sync-github-url.sh           # Syncs the active tunnel URL to `audio_bot_server.json`
└── setup-android-always-on.sh   # One-time Android battery and Phantom Process Killer helper
```

---

## Installation (Android Termux)

Use **Termux from F-Droid or GitHub Releases** (the legacy Google Play build is unsupported):

```bash
pkg update && pkg upgrade -y
pkg install nodejs-lts ffmpeg libwebp git cloudflared resolv-conf -y
git clone https://github.com/vikri546/sticko.git
cd sticko/bot/sticko-audio-bot
npm install
```

*(Installing `libwebp` provides `img2webp` for smoother sub-frame 30-second audio stickers and `anim_dump` for reliable `!tovid` decoding.)*

To update an existing installation:

```bash
cd ~/sticko
git pull --rebase origin main
cd bot/sticko-audio-bot
npm test
```

---

## Configuration

Create a local `.env` file from the template (`.env` is gitignored and never pushed to GitHub):

```bash
cp .env.example .env
```

### Supported Environment Variables

| Variable | Default | Description |
| :--- | :--- | :--- |
| `BOT_ADMIN_NUMBERS` | *(empty)* | Comma-separated admin WhatsApp numbers (`628xxx` or `08xxx`) |
| `PORT` | `3100` | Local HTTP bridge listening port |
| `PAIRING_PHONE` | *(interactive)* | Pre-configured bot phone number for non-interactive pairing |
| `BOT_SCHEDULE_ENABLED` | `true` | Set to `false` to disable daily operating-hours restrictions |
| `WA_KEEP_ALIVE_MS` | `15000` | Baileys WebSocket keep-alive interval in ms (`10000`–`60000`) |
| `KEEP_ALIVE_PING_MS` | `45000` | Wi-Fi/tunnel heartbeat interval in ms (`0` to disable) |
| `STICKO_BOT_API_KEY` | *(optional)* | Shared API key required by `/api/send-audio-sticker` if set |

---

## Running the Bot

Start the bot and Cloudflare Tunnel:

```bash
bash start-termux.sh
```

1. The launcher acquires `termux-wake-lock`, starts an IPv4 HTTP/2 Cloudflare Quick Tunnel, and prints the public URL.
2. When prompted, enter the bot's WhatsApp phone number (`08xxx` or `628xxx`).
3. On the bot phone, open **WhatsApp** -> **Linked Devices** -> **Link a Device** -> **Link with phone number instead**, then enter the 8-digit pairing code shown in the terminal.
4. Send `!menu` to the bot number to verify all commands are active.

### Syncing the Bridge URL to Sticko APK Users

Open a second Termux session (**swipe from left edge** -> **New Session**) and run:

```bash
cd ~/sticko/bot/sticko-audio-bot
bash sync-github-url.sh
```

This updates `audio_bot_server.json` in GitHub so Sticko Android users automatically pick up the active bridge URL without rebuilding the APK.

---

## Always-On Mode in Termux (Screen-Off Stability)

To prevent Android from suspending Wi-Fi or terminating Termux child processes after ~30 minutes of screen-off sleep:

1. **Run the one-time Android optimization script:**
   - **From a PC/laptop with USB Debugging enabled (recommended for Android 12–15):**
     ```bash
     bash bot/sticko-audio-bot/setup-android-always-on.sh
     ```
     Automatically adds `com.termux` to the Android Doze whitelist and disables the Phantom Process Killer.
   - **Directly inside Termux (Android 14+ without a PC):**
     ```bash
     bash setup-android-always-on.sh
     ```
     Opens Termux battery settings and displays the short manual checklist.
2. **Lock Termux in Recent Apps** and confirm Termux battery usage is set to **Unrestricted**.
3. **Built-in resilience in `start-termux.sh` and `index.js`:**
   - 15-second WhatsApp WebSocket keep-alive plus 45-second Wi-Fi and tunnel heartbeats with automatic fast reconnect upon network recovery.
   - Automatic crash-recovery loops for both `node index.js` and `cloudflared` (press `Ctrl+C` to stop cleanly).

---

## Testing

Run the automated test suite (verifies converters, 30s audio stickers, 15s animated stickers, A/V sync, logger formatting, keep-alive probes, and command routing):

```bash
npm test
```
