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
# JALANKAN DARI IP PERSONAL bila bisa (laptop + wifi rumah / data HP).
# IP server/VPS bersama rawan 429 (cooldown 24 jam) / 503 (antrean penuh).
# Satu loop dalam satu waktu — jangan dobel.
ADDR="5EZHiwMhEJc976bainudcyx34fRwA9zJHTBmQKpEoCFFrJ38"
KEYSTORE="${FLOP_KEYSTORE:-$HOME/flop-agent/wallet.json}"
MAX_ATTEMPTS=${FLOP_RETRY_MAX:-1000}
INTERVAL=${FLOP_RETRY_INTERVAL:-60}
DAEMON=${FLOP_DAEMON:-0}
STATE_FILE="${FLOP_STATE_FILE:-$HOME/flop-agent/faucet-state}"

if [ -z "${FLOP_PW:-}" ] && [ -n "${FLOP_PW_FILE:-}" ] && [ -f "$FLOP_PW_FILE" ]; then
  FLOP_PW=$(cat "$FLOP_PW_FILE")
  export FLOP_PW
fi
if [ -z "${FLOP_PW:-}" ]; then
  echo "FLOP_PW belum diset — export dulu, atau set FLOP_PW_FILE."
  exit 1
fi
if [ ! -f "$KEYSTORE" ]; then
  echo "Keystore tidak ditemukan: $KEYSTORE (buat dulu dengan import-keystore.mjs)"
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

while true; do
  # Hormati cooldown 24 jam sesudah klaim sukses.
  NOW=$(date +%s)
  if [ "$SUCCESS_UNTIL" -gt "$NOW" ]; then
    if [ "$DAEMON" != "1" ]; then
      echo "Masih cooldown klaim sampai $(date -d "@$SUCCESS_UNTIL" '+%F %T') — jalankan lagi sesudah itu."
      exit 0
    fi
    echo "Cooldown klaim: menunggu sampai $(date -d "@$SUCCESS_UNTIL" '+%F %T')..."
    while [ "$(date +%s)" -lt "$SUCCESS_UNTIL" ]; do sleep 60; done
  fi

  ROUND_DONE=0
  for i in $(seq 1 $MAX_ATTEMPTS); do
    echo "=== PERCOBAAN $i/$MAX_ATTEMPTS ($(date '+%H:%M:%S')) nonce=$NONCE ==="
    OUT=$(flop --network testnet --keystore "$KEYSTORE" --password-env FLOP_PW faucet request "$ADDR" --nonce "$NONCE" --json 2>&1)
    RC=$?
    echo "$OUT" | grep -v "RPC-CORE\|subscribeRuntimeVersion\|API/INIT"
    NEXT_NONCE_STATE=$((NONCE + 1))
    save_state
    if echo "$OUT" | grep -qi "agent_spend_missing"; then
      echo ">>> DITOLAK PERMANEN (agent_spend_missing): refill butuh belanja inference yang settle dulu. Berhenti — retry tidak mengubah jawaban ini."
      exit 42
    fi
    if echo "$OUT" | grep -qi "incorrect password"; then
      echo ">>> PASSWORD KEYSTORE TIDAK COCOK dengan file $KEYSTORE. Berhenti — periksa pasangan keystore + password."
      exit 42
    fi
    if [ $RC -eq 0 ]; then
      echo ">>> BERHASIL — cek saldo:"
      flop --network testnet balance "$ADDR" 2>/dev/null | tail -3
      SUCCESS_UNTIL=$(( $(date +%s) + 86400 ))
      save_state
      echo ">>> Selesai. Klaim berikutnya bisa sesudah $(date -d "@$SUCCESS_UNTIL" '+%F %T') (batas 10 FLOP/24 jam rolling)."
      ROUND_DONE=1
      break
    fi
    NONCE=$((NONCE + 1))
    if [ "$i" -lt "$MAX_ATTEMPTS" ]; then
      # Tidur = yang lebih besar antara interval kita dan retry_after_seconds faucet.
      RETRY_AFTER=$(echo "$OUT" | grep -oE '"retry_after_seconds":[[:space:]]*[0-9]+' | grep -oE '[0-9]+$')
      SLEEP=$INTERVAL
      if [ -n "$RETRY_AFTER" ] && [ "$RETRY_AFTER" -gt "$SLEEP" ]; then
        SLEEP=$RETRY_AFTER
      fi
      echo "Belum. Tunggu ${SLEEP} detik (nonce berikutnya $NONCE)..."
      sleep $SLEEP
    fi
  done

  if [ "$DAEMON" != "1" ]; then
    exit 0
  fi
  if [ "$ROUND_DONE" != "1" ]; then
    echo "Ronde selesai tanpa sukses — istirahat 600 detik, lalu ronde baru."
    sleep 600
  fi
  pick_nonce
done
