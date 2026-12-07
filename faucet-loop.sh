#!/bin/bash
# faucet-loop.sh — Loop klaim faucet FLOP Testnet (versi Didinska).
# Menandatangani klaim D10 lewat CLI resmi + keystore terenkripsi.
#
# Mode sekali jalan (default): maksimal FLOP_RETRY_MAX percobaan, lalu keluar.
# Mode daemon (FLOP_DAEMON=1, untuk systemd): jalan terus — sesudah sukses
# tidur sampai cooldown 24 jam lewat, sesudah ronde gagal istirahat lalu
# ronde baru. Penolakan permanen (agent_spend_missing / password salah)
# keluar dengan kode 42 supaya systemd TIDAK me-restart-nya.
#
# State persisten di FLOP_STATE_FILE (default $HOME/flop-agent/faucet-state):
# nonce tidak pernah mundur antar-restart, cooldown sukses diingat.
#
# Password keystore: env FLOP_PW, atau FLOP_PW_FILE (file berisi password,
# mis. $HOME/flop-agent/wallet.password — password tidak ditulis di unit systemd).
#
# Tampilan: warna + spinner loading (matikan warna dengan NO_COLOR=1).
#
# JALANKAN DARI IP PERSONAL bila bisa (laptop + wifi rumah / data HP).
# IP server/VPS bersama rawan 429 (cooldown 24 jam) / 503 (antrean penuh).
# Satu loop dalam satu waktu — jangan dobel.
ADDR="5EZHiwMhEJc976bainudcyx34fRwA9zJHTBmQKpEoCFFrJ38"
KEYSTORE="${FLOP_KEYSTORE:-$HOME/flop-agent/wallet.json}"
MAX_ATTEMPTS=${FLOP_RETRY_MAX:-1000}
INTERVAL=${FLOP_RETRY_INTERVAL:-60}
DAEMON=${FLOP_DAEMON:-0}
STATE_FILE="${FLOP_STATE_FILE:-$HOME/flop-agent/faucet-state}"

# --- Warna (hormati NO_COLOR) ---
if [ -n "${NO_COLOR:-}" ]; then
  C0='' CB='' CC='' CG='' CR='' CY='' CD=''
else
  C0=$'\033[0m' CB=$'\033[1m' CC=$'\033[36m' CG=$'\033[32m' CR=$'\033[31m' CY=$'\033[33m' CD=$'\033[2m'
fi
FRAMES=('|' '/' '-' '\')
# Animasi spinner hanya di terminal langsung (TTY). Di jurnal systemd (bukan
# TTY) animasi \r menumpuk jadi baris raksasa yang jelek — di sana tampil
# baris bersih satu per kejadian.
if [ -t 1 ]; then ANIM=1; else ANIM=0; fi

# Spinner + hitung mundur selama menunggu. Mode non-TTY: satu baris ringkas.
countdown() {
  local secs=$1 label=$2 n=0
  if [ "$ANIM" != "1" ]; then
    echo "${CY}⏳ $label: tunggu ${secs}s${C0}"
    sleep "$secs"
    return
  fi
  while [ "$secs" -gt 0 ]; do
    printf '\r%s %s: %ds ' "${CY}${FRAMES[$((n % 4))]}${C0}" "$label" "$secs"
    sleep 1
    secs=$((secs - 1)); n=$((n + 1))
  done
  printf '\r%-72s\r' ''
}

# Tampilkan keluaran CLI ringkas: saring noise RPC, lalu padatkan JSON jadi
# satu baris bila jq tersedia.
show_out() {
  local clean
  clean=$(printf '%s' "$1" | grep -v "RPC-CORE\|subscribeRuntimeVersion\|API/INIT")
  if command -v jq >/dev/null 2>&1; then
    printf '%s' "$clean" | jq -c . 2>/dev/null || printf '%s\n' "$clean"
  else
    printf '%s\n' "$clean"
  fi
}

if [ -z "${FLOP_PW:-}" ] && [ -n "${FLOP_PW_FILE:-}" ] && [ -f "$FLOP_PW_FILE" ]; then
  FLOP_PW=$(cat "$FLOP_PW_FILE")
  export FLOP_PW
fi
if [ -z "${FLOP_PW:-}" ]; then
  echo "${CR}✗ FLOP_PW belum diset — export dulu, atau set FLOP_PW_FILE.${C0}"
  exit 1
fi
if [ ! -f "$KEYSTORE" ]; then
  echo "${CR}✗ Keystore tidak ditemukan: $KEYSTORE (buat dulu dengan import-keystore.mjs)${C0}"
  exit 1
fi

# --- State persisten ---
NEXT_NONCE_STATE=0
SUCCESS_UNTIL=0
if [ -f "$STATE_FILE" ]; then
  NEXT_NONCE_STATE=$(grep -oE '^NEXT_NONCE=[0-9]+' "$STATE_FILE" | cut -d= -f2)
  NEXT_NONCE_STATE=${NEXT_NONCE_STATE:-0}
  SUCCESS_UNTIL=$(grep -oE '^SUCCESS_UNTIL=[0-9]+' "$STATE_FILE" | cut -d= -f2)
  SUCCESS_UNTIL=${SUCCESS_UNTIL:-0}
fi
save_state() {
  mkdir -p "$(dirname "$STATE_FILE")"
  printf 'NEXT_NONCE=%s\nSUCCESS_UNTIL=%s\n' "$NEXT_NONCE_STATE" "$SUCCESS_UNTIL" > "$STATE_FILE.tmp" && mv "$STATE_FILE.tmp" "$STATE_FILE"
}
pick_nonce() {
  local ts=$(( $(date +%s) * 1000 + 10000 ))
  NONCE=$ts
  if [ -n "${FLOP_NONCE:-}" ] && [ "$FLOP_NONCE" -gt "$NONCE" ]; then NONCE=$FLOP_NONCE; fi
  if [ "$NEXT_NONCE_STATE" -gt "$NONCE" ]; then NONCE=$NEXT_NONCE_STATE; fi
}
pick_nonce

echo "${CB}${CC}▶ Loop klaim faucet FLOP — wallet $ADDR${C0}"
echo "${CD}  keystore: $KEYSTORE · interval: ${INTERVAL}s · daemon: $DAEMON${C0}"

while true; do
  # Hormati cooldown 24 jam sesudah klaim sukses.
  NOW=$(date +%s)
  if [ "$SUCCESS_UNTIL" -gt "$NOW" ]; then
    if [ "$DAEMON" != "1" ]; then
      echo "${CY}⏳ Masih cooldown klaim sampai $(date -d "@$SUCCESS_UNTIL" '+%F %T') — jalankan lagi sesudah itu.${C0}"
      exit 0
    fi
    echo "${CC}⏳ Cooldown klaim: menunggu sampai $(date -d "@$SUCCESS_UNTIL" '+%F %T')...${C0}"
    CHUNK=0
    while [ "$(date +%s)" -lt "$SUCCESS_UNTIL" ]; do
      sleep 60
      CHUNK=$((CHUNK + 1))
      if [ $((CHUNK % 10)) -eq 0 ]; then
        REMAIN=$(( (SUCCESS_UNTIL - $(date +%s)) / 60 ))
        echo "${CD}  …cooldown: sisa ±$REMAIN menit${C0}"
      fi
    done
  fi

  ROUND_DONE=0
  for i in $(seq 1 $MAX_ATTEMPTS); do
    echo "${CB}${CC}=== PERCOBAAN $i/$MAX_ATTEMPTS ($(date '+%H:%M:%S')) nonce=$NONCE ===${C0}"
    if [ "$ANIM" = "1" ]; then
      # Terminal langsung: panggil CLI di latar belakang + spinner.
      TMPOUT=$(mktemp)
      flop --network testnet --keystore "$KEYSTORE" --password-env FLOP_PW faucet request "$ADDR" --nonce "$NONCE" --json > "$TMPOUT" 2>&1 &
      PID=$!
      n=0; ELAPSED=0
      while kill -0 $PID 2>/dev/null; do
        printf '\r%s Menghubungi faucet... %ds ' "${CC}${FRAMES[$((n % 4))]}${C0}" "$ELAPSED"
        sleep 1; n=$((n + 1)); ELAPSED=$((ELAPSED + 1))
      done
      wait $PID; RC=$?
      printf '\r%-72s\r' ''
      OUT=$(cat "$TMPOUT"); rm -f "$TMPOUT"
    else
      # Jurnal/systemd: baris bersih, tanpa animasi.
      echo "${CC}… Menghubungi faucet (nonce $NONCE)${C0}"
      OUT=$(flop --network testnet --keystore "$KEYSTORE" --password-env FLOP_PW faucet request "$ADDR" --nonce "$NONCE" --json 2>&1)
      RC=$?
    fi
    show_out "$OUT"
    NEXT_NONCE_STATE=$((NONCE + 1))
    save_state
    if echo "$OUT" | grep -qi "agent_spend_missing"; then
      echo "${CB}${CR}✗ DITOLAK PERMANEN (agent_spend_missing): refill butuh belanja inference yang settle dulu. Berhenti — retry tidak mengubah jawaban ini.${C0}"
      exit 42
    fi
    if echo "$OUT" | grep -qi "incorrect password"; then
      echo "${CB}${CR}✗ PASSWORD KEYSTORE TIDAK COCOK dengan file $KEYSTORE. Berhenti — periksa pasangan keystore + password.${C0}"
      exit 42
    fi
    if [ $RC -eq 0 ]; then
      echo "${CB}${CG}✓ BERHASIL — cek saldo:${C0}"
      flop --network testnet balance "$ADDR" 2>/dev/null | tail -3
      SUCCESS_UNTIL=$(( $(date +%s) + 86400 ))
      save_state
      echo "${CG}✓ Selesai. Klaim berikutnya bisa sesudah $(date -d "@$SUCCESS_UNTIL" '+%F %T') (batas 10 FLOP/24 jam rolling).${C0}"
      ROUND_DONE=1
      break
    fi
    echo "${CY}↻ Belum tembus (kode keluar $RC).${C0}"
    NONCE=$((NONCE + 1))
    if [ "$i" -lt "$MAX_ATTEMPTS" ]; then
      # Tidur = yang lebih besar antara interval kita dan retry_after_seconds faucet.
      RETRY_AFTER=$(echo "$OUT" | grep -oE '"retry_after_seconds":[[:space:]]*[0-9]+' | grep -oE '[0-9]+$')
      SLEEP=$INTERVAL
      if [ -n "$RETRY_AFTER" ] && [ "$RETRY_AFTER" -gt "$SLEEP" ]; then
        SLEEP=$RETRY_AFTER
      fi
      countdown "$SLEEP" "Menunggu percobaan berikutnya (nonce $NONCE)"
    fi
  done

  if [ "$DAEMON" != "1" ]; then
    exit 0
  fi
  if [ "$ROUND_DONE" != "1" ]; then
    echo "${CC}ℹ Ronde selesai tanpa sukses — istirahat dulu.${C0}"
    countdown 600 "Istirahat antar-ronde"
  fi
  pick_nonce
done
