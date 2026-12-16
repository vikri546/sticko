#!/usr/bin/env bash
set -e

cd "$(dirname "$0")"
PORT="${PORT:-3100}"

log() {
  local lvl="$1"; shift
  local ts c
  ts=$(date +%H:%M:%S)
  if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
    case "$lvl" in
      warn)  c="\033[33m" ;;
      error) c="\033[31m" ;;
      *)     c="\033[36m" ;;
    esac
    printf "\033[2m[%s]\033[0m ${c}%-5s\033[0m \033[2m|\033[0m %s\n" "$ts" "$lvl" "$*"
  else
    printf "[%s] %-5s | %s\n" "$ts" "$lvl" "$*"
  fi
}

# 1. Hentikan proses bot lama terlebih dahulu agar tidak konflik sesi (kode 440) atau melepas wake-lock baru
if [ -f .bot.pid ]; then
  OLD_PID=$(cat .bot.pid 2>/dev/null || true)
  if [ -n "$OLD_PID" ] && kill -0 "$OLD_PID" 2>/dev/null; then
    log info "Menghentikan proses bot sebelumnya (PID $OLD_PID) agar tidak konflik sesi"
    kill "$OLD_PID" >/dev/null 2>&1 || true
    for _ in 1 2 3 4 5 6; do
      kill -0 "$OLD_PID" 2>/dev/null || break
      sleep 0.5
    done
  fi
  rm -f .bot.pid
fi

# 2. Cegah Android mematikan proses Termux saat layar HP mati
if command -v termux-wake-lock >/dev/null 2>&1; then
  termux-wake-lock || true
  log info "Termux wake-lock aktif (tetap jalan saat layar mati)"
  log info "Setup always-on Android (sekali saja): bash setup-android-always-on.sh"
fi

# 3. Pastikan DNS resolver tersedia untuk cloudflared di Android Termux
if [ -n "${PREFIX:-}" ] && [ -d "$PREFIX/etc" ] && [ ! -s "$PREFIX/etc/resolv.conf" ]; then
  printf "nameserver 1.1.1.1\nnameserver 8.8.8.8\n" > "$PREFIX/etc/resolv.conf" 2>/dev/null || true
fi

# 4. Auto-install package Node jika pertama kali dijalankan di Termux
if [ ! -d "node_modules" ]; then
  log info "Menginstal dependensi bot pertama kali..."
  npm install --no-audit --no-fund
fi

TUNNEL_PID=""
WATCHER_PID=""
STOP_REQUESTED=0
cleanup() {
  STOP_REQUESTED=1
  if [ -n "$WATCHER_PID" ]; then
    kill "$WATCHER_PID" >/dev/null 2>&1 || true
  fi
  if [ -n "$TUNNEL_PID" ]; then
    kill "$TUNNEL_PID" >/dev/null 2>&1 || true
  fi
  pkill -f "cloudflared tunnel.*127.0.0.1:${PORT}" >/dev/null 2>&1 || true
  if command -v termux-wake-unlock >/dev/null 2>&1; then
    termux-wake-unlock || true
  fi
}
trap 'STOP_REQUESTED=1; exit 0' INT TERM
trap cleanup EXIT

# 5. Jalankan Cloudflare Tunnel dengan HTTP/2 + IPv4 + auto-restart jika putus saat sleep
if command -v cloudflared >/dev/null 2>&1; then
  pkill -f "cloudflared tunnel.*127.0.0.1:${PORT}" >/dev/null 2>&1 || true
  rm -f .cloudflared.log .public_url.txt
  (
    FIRST_RUN=1
    CF_CHILD_PID=""
    stop_cf_child() {
      if [ -n "$CF_CHILD_PID" ]; then
        kill "$CF_CHILD_PID" 2>/dev/null || true
      fi
    }
    trap 'stop_cf_child; exit 0' INT TERM
    trap stop_cf_child EXIT
    while true; do
      : > .cloudflared.log
      cloudflared tunnel --protocol http2 --edge-ip-version 4 --no-autoupdate --url "http://127.0.0.1:${PORT}" > .cloudflared.log 2>&1 &
      CF_CHILD_PID=$!
      if [ "$FIRST_RUN" -eq 0 ]; then
        for _ in $(seq 1 30); do
          kill -0 "$CF_CHILD_PID" 2>/dev/null || break
          sleep 1
          NEW_URL=$(grep -oE 'https://[-a-zA-Z0-9]+\.trycloudflare\.com' .cloudflared.log 2>/dev/null | head -n 1 || true)
          if [ -n "$NEW_URL" ]; then
            printf "%s\n" "$NEW_URL" > .public_url.txt
            log info "Cloudflare Tunnel pulih dengan URL baru: $NEW_URL"
            log info "Sinkronisasi APK: bash sync-github-url.sh"
            break
          fi
        done
      fi
      wait "$CF_CHILD_PID" 2>/dev/null || true
      CF_CHILD_PID=""
      FIRST_RUN=0
      sleep 5
    done
  ) &
  TUNNEL_PID=$!
  log info "Menyiapkan URL publik Cloudflare Tunnel..."

  for _ in $(seq 1 20); do
    sleep 1
    PUBLIC_URL=$(grep -oE 'https://[-a-zA-Z0-9]+\.trycloudflare\.com' .cloudflared.log 2>/dev/null | head -n 1 || true)
    if [ -n "$PUBLIC_URL" ]; then
      printf "%s\n" "$PUBLIC_URL" > .public_url.txt
      log info "URL publik bot: $PUBLIC_URL"
      log info "Sinkronisasi APK (sesi ke-2): bash sync-github-url.sh"
      break
    fi
  done

  # Jika jaringan seluler lambat (>20 detik), lanjutkan pantau di latar belakang
  if [ ! -s .public_url.txt ]; then
    (
      for _ in $(seq 1 45); do
        sleep 2
        URL_BG=$(grep -oE 'https://[-a-zA-Z0-9]+\.trycloudflare\.com' .cloudflared.log 2>/dev/null | head -n 1 || true)
        if [ -n "$URL_BG" ]; then
          printf "%s\n" "$URL_BG" > .public_url.txt
          log info "URL publik bot aktif: $URL_BG"
          log info "Sinkronisasi APK (sesi ke-2): bash sync-github-url.sh"
          break
        fi
      done
    ) &
    WATCHER_PID=$!
  fi
else
  log warn "cloudflared belum terpasang; jalankan: pkg install cloudflared resolv-conf -y"
fi

# 6. Jalankan Bot dengan Auto-Restart (tetap hidup jika crash/dihentikan Android saat sleep)
while [ "$STOP_REQUESTED" -eq 0 ]; do
  set +e
  node index.js
  BOT_EXIT=$?
  set -e
  if [ "$STOP_REQUESTED" -ne 0 ] || [ "$BOT_EXIT" -eq 0 ] || [ "$BOT_EXIT" -eq 130 ] || [ "$BOT_EXIT" -eq 143 ]; then
    break
  fi
  log warn "Proses bot berhenti tak terduga (kode=$BOT_EXIT); menyalakan ulang dalam 3s"
  if command -v termux-wake-lock >/dev/null 2>&1; then
    termux-wake-lock || true
  fi
  sleep 3
done
