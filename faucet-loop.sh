#!/bin/bash
# faucet-loop.sh — Loop klaim faucet FLOP Testnet (versi Didinska).
# Menandatangani klaim D10 lewat CLI resmi + keystore terenkripsi.
# Berhenti sendiri pada: sukses, agent_spend_missing, password keystore salah.
#
# Wajib sebelum jalan:
#   export FLOP_PW='password-keystore-kamu'   (atau: export FLOP_PW=$(cat ~/flop-agent/wallet.password))
#   FLOP_NONCE=<nonce awal, selalu lebih besar dari percobaan terakhir>
# Opsional:
#   FLOP_KEYSTORE=/path/keystore.json  (default: $HOME/flop-agent/wallet.json)
#   FLOP_RETRY_MAX=1000  FLOP_RETRY_INTERVAL=60
#
# JALANKAN DARI IP PERSONAL (laptop + wifi rumah / data HP).
# IP server/VPS bersama kena 429 (cooldown 24 jam) / 503 (antrean penuh).
# Satu loop dalam satu waktu — jangan dobel.
ADDR="5EZHiwMhEJc976bainudcyx34fRwA9zJHTBmQKpEoCFFrJ38"
KEYSTORE="${FLOP_KEYSTORE:-$HOME/flop-agent/wallet.json}"
MAX_ATTEMPTS=${FLOP_RETRY_MAX:-1000}
INTERVAL=${FLOP_RETRY_INTERVAL:-60}
NONCE=${FLOP_NONCE:?isi nonce awal}

if [ -z "${FLOP_PW:-}" ]; then
  echo "FLOP_PW belum diset — export dulu password keystore-nya."
  exit 1
fi
if [ ! -f "$KEYSTORE" ]; then
  echo "Keystore tidak ditemukan: $KEYSTORE (buat dulu dengan import-keystore.mjs)"
  exit 1
fi

for i in $(seq 1 $MAX_ATTEMPTS); do
  echo "=== PERCOBAAN $i/$MAX_ATTEMPTS ($(date '+%H:%M:%S')) nonce=$NONCE ==="
  OUT=$(flop --network testnet --keystore "$KEYSTORE" --password-env FLOP_PW faucet request "$ADDR" --nonce "$NONCE" --json 2>&1)
  RC=$?
  echo "$OUT" | grep -v "RPC-CORE\|subscribeRuntimeVersion\|API/INIT"
  if echo "$OUT" | grep -qi "agent_spend_missing"; then
    echo ">>> DITOLAK PERMANEN (agent_spend_missing): refill butuh belanja inference yang settle dulu. Loop berhenti — retry tidak mengubah jawaban ini."
    break
  fi
  if echo "$OUT" | grep -qi "incorrect password"; then
    echo ">>> PASSWORD KEYSTORE TIDAK COCOK dengan file $KEYSTORE. Loop berhenti — periksa pasangan keystore + FLOP_PW."
    break
  fi
  if [ $RC -eq 0 ]; then
    echo ">>> BERHASIL — cek saldo:"
    flop --network testnet balance "$ADDR" 2>/dev/null | tail -3
    echo ">>> Selesai. Refill maks 10 FLOP per 24 jam (rolling) — klaim berikutnya besok jam yang sama."
    break
  fi
  NONCE=$((NONCE + 1))
  if [ "$i" -lt "$MAX_ATTEMPTS" ]; then
    # Hormati retry_after_seconds dari faucet: tidur = yang lebih besar
    # antara interval kita dan yang diminta faucet.
    RETRY_AFTER=$(echo "$OUT" | grep -oE '"retry_after_seconds":[[:space:]]*[0-9]+' | grep -oE '[0-9]+$')
    SLEEP=$INTERVAL
    if [ -n "$RETRY_AFTER" ] && [ "$RETRY_AFTER" -gt "$SLEEP" ]; then
      SLEEP=$RETRY_AFTER
    fi
    echo "Belum. Tunggu ${SLEEP} detik (nonce berikutnya $NONCE)..."
    sleep $SLEEP
  fi
done
