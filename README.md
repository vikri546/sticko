<div align="center">

<img src="lib/images/sticko-app-v2.png" width="88" alt="Sticko 2.0 Logo" />

<h1>Sticko</h1>

<p>Custom WhatsApp sticker maker, curated pack hub, and audio-sticker companion for Android, built with Flutter and a native Kotlin bridge.</p>

<p>
  <a href="https://github.com/vikri546/sticko/releases/latest"><img src="https://img.shields.io/github/v/release/vikri546/sticko?include_prereleases&style=flat-square&label=Release&color=111827" alt="Latest Release" /></a>
  <a href="https://github.com/vikri546/sticko/releases"><img src="https://img.shields.io/github/downloads/vikri546/sticko/total?style=flat-square&label=Downloads&color=374151" alt="Total Downloads" /></a>
  <a href="https://www.android.com"><img src="https://img.shields.io/badge/Platform-Android-3DDC84?style=flat-square&logo=android&logoColor=white" alt="Platform Android" /></a>
  <a href="https://flutter.dev"><img src="https://img.shields.io/badge/Flutter-Framework-02569B?style=flat-square&logo=flutter&logoColor=white" alt="Flutter" /></a>
  <a href="https://dart.dev"><img src="https://img.shields.io/badge/Dart-%3E%3D3.11.0-0175C2?style=flat-square&logo=dart&logoColor=white" alt="Dart >= 3.11.0" /></a>
  <a href="https://kotlinlang.org"><img src="https://img.shields.io/badge/Kotlin-Native%20Bridge-7F52FF?style=flat-square&logo=kotlin&logoColor=white" alt="Kotlin" /></a>
</p>

<p>
  <a href="#download">Download</a> &middot;
  <a href="#whats-new-in-v203">What's New</a> &middot;
  <a href="#features">Features</a> &middot;
  <a href="#preview">Preview</a> &middot;
  <a href="#whatsapp-chatbot">WhatsApp Bot</a> &middot;
  <a href="#tech-stack">Tech Stack</a> &middot;
  <a href="#getting-started">Getting Started</a> &middot;
  <a href="#project-structure">Structure</a>
</p>

</div>

---

## Download

Download the latest APK (`v2.0.3+13` / `sticko-10`) directly from [GitHub Releases](https://github.com/vikri546/sticko/releases/latest), follow daily audio stickers and release announcements on the [Sticko WhatsApp Channel](https://whatsapp.com/channel/0029VbAljqF90x2s4eNaCk0A), or inspect release metadata in [`version.json`](version.json).

## What's New in v2.0.3

- **Automatic Seasonal Themes (Winter & New Year):** Sticko automatically activates a gentle falling-snow & snow-cap Winter theme (**Dec 24–27**) and a pure fireworks New Year theme without year text (**Dec 31–Jan 1**) across Home, Collection, Profile, and the Create Pack modal, calibrated for Light and Dark Mode and reverting automatically to the standard monochrome theme on all other dates.
- **Background Status Bar Notifications:** Native Android `JobScheduler` monitors both APK updates and Termux WhatsApp Chatbot status/actions automatically without opening Sticko, surviving reboots and respecting notification toggles and quiet hours.
- **30-Second Sound Stickers & Termux Always-On:** WhatsApp Chatbot supports sound stickers (`!sa` and `!postch`) up to 30 seconds with frame-accurate A/V sync, higher-quality adaptive WebP encoding, structured terminal logs, `.env` admin security, and auto-restarting Termux keep-alive scripts.
- **Sticko 2.0 Interface & Curated Developer Packs:** Monochrome editorial UI supporting **Static**, **Animated** (`GIF`), **Audio** (`MP4`), and **Brat** packs, on-demand curated packs (`Stiker-Kucing-1` through `Stiker-Gif-2`) with auto `1:1` crop, offline duplicate scanning, and an in-app launcher logo switcher.

## Features

- **Sticker Studio & Editor:** Framing modes (`Fit`, `Fill`, `Circle`), precision zoom, rotation, mirroring, draggable text overlays, and drag-and-drop pack ordering.
- **Smart Categories & Hashtags:** 16 built-in categories plus custom tags with pack-level tag syncing and instant filtering across Home and Collection.
- **Multi-Client WhatsApp Export:** Native Android chooser via [`StickerContentProvider`](android/app/src/main/kotlin/com/pkri/sticko/StickerContentProvider.kt) supporting WhatsApp, WhatsApp Business, Dual Apps, and cloned clients.
- **Audio Sticker & WhatsApp Services:** Built-in bridge to the self-hosted [Sticko WhatsApp Chatbot](bot/sticko-audio-bot/README.md) with automatic connection status notifications and direct access to the Sticko WhatsApp Channel.
- **Backup, Maintenance & OTA Updates:** Local ZIP archive backup/restore, cache cleanup, creator social/support hub, and status-bar APK downloads powered by [GitHub Releases](https://github.com/vikri546/sticko/releases).

## Preview

### Home, Curated Packs & Pack Details

| Home & Featured Slider | Curated Developer Packs | Developer Pack Sheet |
| :---: | :---: | :---: |
| <img src="lib/images/assets-2/IMG_20261216_132537.jpg" width="220" alt="Home and Featured Slider" /> | <img src="lib/images/assets-2/IMG_20261216_132601.jpg" width="220" alt="Curated Developer Packs" /> | <img src="lib/images/assets-2/IMG_20261216_132802.jpg" width="220" alt="Developer Pack Detail Sheet" /> |

### Collection, Pack Creation & Categories

| Collection Workspace | Create Pack Modal (4 Types) | All Categories & Custom Tags |
| :---: | :---: | :---: |
| <img src="lib/images/assets-2/IMG_20261216_132635.jpg" width="220" alt="Collection Workspace" /> | <img src="lib/images/assets-2/IMG_20261216_132919.jpg" width="220" alt="Create Pack Modal" /> | <img src="lib/images/assets-2/IMG_20261216_132858.jpg" width="220" alt="All Categories and Hashtags" /> |

### Category Gallery, WhatsApp Services & Personalization

| Category Sticker Feed | Profile & WhatsApp Services | Help Center & App Icon Switcher |
| :---: | :---: | :---: |
| <img src="lib/images/assets-2/IMG_20261216_133217.jpg" width="220" alt="Category Sticker Feed" /> | <img src="lib/images/assets-2/IMG_20261216_132655.jpg" width="220" alt="Profile and WhatsApp Services" /> | <img src="lib/images/assets-2/IMG_20261216_132709.jpg" width="220" alt="Help Center and App Logo Switcher" /> |

## WhatsApp Chatbot

Sticko includes an optional self-hosted WhatsApp sticker & media studio bot under [`bot/sticko-audio-bot/`](bot/sticko-audio-bot/README.md) (Node.js + Baileys + FFmpeg):

- Supports **sound stickers up to 30 seconds** (`!sa`), **static/animated stickers up to 15 seconds** (`!s`), brat text stickers (`!brat`), meme stickers (`!smeme`), watermark editing (`!wm`), and media conversion (`!toimg`, `!tovid`, `!togif`, `!tomp3`, `!tovn`).
- Pairs via an 8-digit Pairing Code (no QR required) and includes Termux Always-On keep-alive and auto-restart scripts.

## Tech Stack

| Layer | Technology |
| --- | --- |
| Framework | [Flutter](https://flutter.dev) ([Dart](https://dart.dev) `>=3.11.0`) |
| Native Android | [Kotlin](https://kotlinlang.org) (`MethodChannel`, [`MainActivity`](android/app/src/main/kotlin/com/pkri/sticko/MainActivity.kt), [`StickerContentProvider`](android/app/src/main/kotlin/com/pkri/sticko/StickerContentProvider.kt), [`BackgroundUpdateCheckJobService`](android/app/src/main/kotlin/com/pkri/sticko/BackgroundUpdateCheckJobService.kt)) |
| Media & Archives | [`image`](https://pub.dev/packages/image), [`image_picker`](https://pub.dev/packages/image_picker), [`file_picker`](https://pub.dev/packages/file_picker), [`archive`](https://pub.dev/packages/archive) |
| Utilities | [`permission_handler`](https://pub.dev/packages/permission_handler), [`open_filex`](https://pub.dev/packages/open_filex), [`url_launcher`](https://pub.dev/packages/url_launcher), [`crypto`](https://pub.dev/packages/crypto), [`winter_theme`](https://pub.dev/packages/winter_theme), [`workfire`](https://pub.dev/packages/workfire) |
| Companion Bot | [Node.js](https://nodejs.org) (`>=18`), [Baileys](https://github.com/WhiskeySockets/Baileys), [FFmpeg](https://ffmpeg.org) |

## Getting Started

### Prerequisites

- [Flutter SDK](https://docs.flutter.dev/get-started/install) (Dart `>=3.11.0`)
- [Android SDK](https://developer.android.com/studio) (`compileSdk 37`) and Java 17

### Setup

```bash
git clone https://github.com/vikri546/sticko.git
cd sticko

# Optional: configure creator social links (ignored by Git)
cp assets/config/social_links.json.example assets/config/social_links.json

flutter pub get
flutter run
```

### Verification & Build

```bash
flutter analyze
flutter test
flutter build apk --release
```

## Project Structure

```text
sticko/
├── android/app/src/main/kotlin/com/pkri/sticko/  # Native Kotlin bridge, ContentProvider & background update JobService
├── assets/config/                                 # Optional creator links template
├── bot/sticko-audio-bot/                          # Self-hosted WhatsApp Sticker & Audio Bot + HTTP bridge
├── lib/
│   ├── config/                                    # Curated developer packs & runtime configuration loaders
│   ├── images/                                    # App icons, templates & README showcase screenshots (assets-2)
│   ├── services/                                  # Pack management, WebP/Brat/duplicate processing, OTA updates
│   └── ui/                                        # Sticko 2.0 screens and reusable widgets
├── test/                                          # Flutter unit and widget tests
├── audio_bot_server.json                          # Active WhatsApp audio-bot bridge manifest
└── version.json                                   # Remote release & changelog manifest (v2.0.3+13)
```
