#!/usr/bin/env bash
set -euo pipefail

# Pengaturan sekali jalan agar Termux + Sticko Bot tetap aktif saat layar mati (sleep):
# 1) Unrestricted Battery / Whitelist Doze untuk com.termux
# 2) Nonaktifkan Android Phantom Process Killer (Android 12+)
#
# Cara pakai:
# - Dari PC (HP terhubung USB/Wireless Debugging): bash setup-android-always-on.sh
# - Dari Termux (tanpa PC):                        bash setup-android-always-on.sh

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

print_manual_checklist() {
  log info "Checklist always-on Termux (lakukan sekali di HP):"
  log info "1. Baterai Termux -> Tidak dibatasi (Unrestricted)"
  log info "2. Kunci (Lock) aplikasi Termux di Recent Apps"
  log info "3. Android 14+: Opsi Pengembang -> Disable child process restrictions"
  log info "4. Android 12-13: hubungkan USB Debugging ke PC lalu jalankan: bash bot/sticko-audio-bot/setup-android-always-on.sh"
  log info "5. Jalankan bot: bash start-termux.sh"
}

apply_via_adb() {
  local adb_cmd=("adb")
  if [ -n "${ADB_SERIAL:-}" ]; then
    adb_cmd+=("-s" "$ADB_SERIAL")
  fi

  local state
  state=$("${adb_cmd[@]}" get-state 2>/dev/null | tr -d '\r[:space:]' || true)
  if [ "$state" != "device" ]; then
    log error "Perangkat ADB tidak siap (status=${state:-tidak terhubung}); aktifkan & izinkan USB Debugging"
    exit 1
  fi

  local sdk
  sdk=$("${adb_cmd[@]}" shell getprop ro.build.version.sdk 2>/dev/null | tr -d '\r[:space:]' || true)
  log info "Perangkat Android terdeteksi via ADB (SDK=${sdk:-unknown})"

  log info "Mengatur Unrestricted Battery & izin latar belakang untuk com.termux"
  "${adb_cmd[@]}" shell cmd deviceidle whitelist +com.termux >/dev/null 2>&1 || \
    "${adb_cmd[@]}" shell dumpsys deviceidle whitelist +com.termux >/dev/null 2>&1 || true
  "${adb_cmd[@]}" shell cmd appops set com.termux RUN_IN_BACKGROUND allow >/dev/null 2>&1 || true
  if "${adb_cmd[@]}" shell pm path com.termux.api >/dev/null 2>&1; then
    "${adb_cmd[@]}" shell cmd deviceidle whitelist +com.termux.api >/dev/null 2>&1 || true
    "${adb_cmd[@]}" shell cmd appops set com.termux.api RUN_IN_BACKGROUND allow >/dev/null 2>&1 || true
  fi

  log info "Menonaktifkan Android Phantom Process Killer (Android 12+)"
  "${adb_cmd[@]}" shell "/system/bin/device_config set_sync_disabled_for_tests persistent" >/dev/null 2>&1 || true
  "${adb_cmd[@]}" shell "/system/bin/device_config put activity_manager max_phantom_processes 2147483647" >/dev/null 2>&1 || true
  "${adb_cmd[@]}" shell settings put global settings_enable_monitor_phantom_procs false >/dev/null 2>&1 || true

  local max_procs monitor_flag whitelist_raw in_whitelist
  max_procs=$("${adb_cmd[@]}" shell "/system/bin/device_config get activity_manager max_phantom_processes" 2>/dev/null | tr -d '\r[:space:]' || true)
  monitor_flag=$("${adb_cmd[@]}" shell settings get global settings_enable_monitor_phantom_procs 2>/dev/null | tr -d '\r[:space:]' || true)
  whitelist_raw=$("${adb_cmd[@]}" shell cmd deviceidle whitelist 2>/dev/null | tr -d '\r' || true)
  if [ -z "$whitelist_raw" ]; then
    whitelist_raw=$("${adb_cmd[@]}" shell dumpsys deviceidle whitelist 2>/dev/null | tr -d '\r' || true)
  fi
  in_whitelist=$(printf "%s\n" "$whitelist_raw" | grep -cE '(^|,)com\.termux(,|$)' || true)

  log info "Pengaturan ADB always-on selesai diterapkan"
  log info "Doze whitelist (com.termux): $([ "${in_whitelist:-0}" -gt 0 ] && echo 'AKTIF' || echo 'periksa manual')"
  log info "max_phantom_processes: ${max_procs:-tidak tersedia}"
  log info "settings_enable_monitor_phantom_procs: ${monitor_flag:-tidak tersedia}"
  log info "Langkah terakhir di HP: kunci (Lock) Termux di Recent Apps"
}

# 1. Jika ADB tersedia dan ada 1 perangkat aktif (atau ADB_SERIAL diset), terapkan otomatis!
if command -v adb >/dev/null 2>&1; then
  DEVICES=$(adb devices 2>/dev/null | awk 'NR>1 && $2=="device" {print $1}' || true)
  DEVICE_COUNT=$(printf "%s\n" "$DEVICES" | sed '/^$/d' | wc -l | tr -d '[:space:]')
  if [ -n "${ADB_SERIAL:-}" ] || [ "$DEVICE_COUNT" -eq 1 ]; then
    apply_via_adb
    exit 0
  elif [ "$DEVICE_COUNT" -gt 1 ]; then
    log warn "Terdeteksi lebih dari 1 perangkat ADB: $(printf '%s' "$DEVICES" | tr '\n' ' ')"
    log info "Pilih perangkat: ADB_SERIAL=<serial> bash setup-android-always-on.sh"
    exit 1
  fi
fi

# 2. Mode langsung di Termux (tanpa koneksi ADB aktif)
if [ -n "${TERMUX_VERSION:-}" ] || [ -d "/data/data/com.termux" ]; then
  if command -v termux-wake-lock >/dev/null 2>&1; then
    termux-wake-lock || true
    log info "Termux wake-lock diaktifkan"
  fi

  if command -v am >/dev/null 2>&1; then
    log info "Membuka pengaturan baterai Termux di Android..."
    AM_OUT=$(am start --user 0 -a android.settings.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS -d package:com.termux 2>&1 || true)
    if printf "%s" "$AM_OUT" | grep -qiE 'error|exception|security'; then
      am start --user 0 -a android.settings.APPLICATION_DETAILS_SETTINGS -d package:com.termux >/dev/null 2>&1 || true
    fi
  fi
  log warn "ADB belum terhubung; Phantom Process Killer diatur lewat Opsi Pengembang (Android 14+) atau ADB"
  print_manual_checklist
  exit 0
fi

log warn "Tidak ada perangkat Android terhubung lewat ADB"
log info "Aktifkan USB Debugging, sambungkan kabel ke PC, lalu jalankan ulang skrip ini"
print_manual_checklist
exit 1
