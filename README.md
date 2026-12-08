# didinska-flop-faucet — Kit Klaim Faucet FLOP Testnet (versi kita)

Loop klaim faucet FLOP Testnet (refill 10 FLOP) lewat CLI resmi `@flop-labs/cli`,
ditandatangani keystore terenkripsi milik wallet agen
`5EZHiwMhEJc976bainudcyx34fRwA9zJHTBmQKpEoCFFrJ38`.
Diadaptasi dari tutorial komunitas, dengan pengaman tambahan:

- Deteksi hasil dari exit code + JSON CLI (bukan tebak-tebakan grep).
- **Berhenti sendiri** bila jawaban faucet `agent_spend_missing` (penolakan permanen —
  refill butuh belanja inference yang settle dulu; retry tidak mengubahnya).
- **Berhenti sendiri** bila password keystore tidak cocok.
- **Berhenti sendiri** setelah sukses (batas faucet: 10 FLOP per wallet per 24 jam rolling).

## Aturan main faucet (dari help CLI 0.11.1 + limits resmi)

- Klaim pertama 1 FLOP; refill 10 FLOP setelah inference berbayar; maks 10 FLOP/24 jam.
- Klaim dibatasi **per IP**: IP bersama/VPS kena `429` (cooldown 24 jam,
  "IP funded recently") atau `503` (antrean penuh). **Jalankan loop dari IP personal**
  (laptop + wifi rumah / data seluler), jangan VPN.
- Nonce harus **selalu naik**; satu loop dalam satu waktu.
- FLOP yang diam = 0 voucher. Refill wajib dibelanjakan ke inference yang settle.

## Isi repo

| File | Fungsi |
|---|---|
| `faucet-loop.sh` | Loop klaim dengan pengaman di atas. |
| `import-keystore.mjs` | Buat keystore terenkripsi BARU dari `wallet.json` hasil ekstrak ZIP backup, dengan password yang kamu set sendiri lewat env `FLOP_PW`. File polos dihancurkan sesudahnya. |

## Pasang

```bash
git clone https://github.com/didinska21/didinska-flop-faucet
cd didinska-flop-faucet
npm install -g @flop-labs/cli   # bila CLI belum ada; pastikan versi 0.11.1 (flop --version)
chmod +x faucet-loop.sh
```

## Buat keystore (sekali saja, di mesin tempat loop akan jalan)

1. Ekstrak ZIP backup wallet → dapat `wallet.json` (password ZIP = milik pemilik wallet).
2. Taruh `import-keystore.mjs` di folder yang sama, lalu:

```bash
export FLOP_PW='password-baru-pilihanmu'
node import-keystore.mjs wallet.json
```

Hasil: `flop-keystore-5EZHiwMh.json` (file `wallet.json` polos langsung dihancurkan skrip).
Password tidak ditulis ke file mana pun oleh skrip ini — kamu yang mengetiknya.

> Di VPS yang sudah menjalankan `didinska-flop-keeper`, pasangan keystore bawaan ada di
> `~/flop-agent/wallet.json` + `~/flop-agent/wallet.password`; loop bisa langsung memakai
> default itu dengan `export FLOP_PW=$(cat ~/flop-agent/wallet.password)`.

## Jalankan loop

```bash
export FLOP_PW='password-keystore-kamu'          # atau dari file, lihat catatan di atas
export FLOP_KEYSTORE=/path/flop-keystore-5EZHiwMh.json   # lewati bila pakai default VPS
NONCE=$(( $(date +%s) * 1000 + 10000 ))
FLOP_NONCE=$NONCE FLOP_RETRY_INTERVAL=60 FLOP_RETRY_MAX=1000 ./faucet-loop.sh
```

Tanda berhasil: output JSON klaim tanpa error + saldo naik ±10 FLOP
(`flop --network testnet balance 5EZHiwMhEJc976bainudcyx34fRwA9zJHTBmQKpEoCFFrJ38`).

## Jalan sebagai service systemd (VPS, anti-restart)

`flop-faucet.service` menjalankan loop dalam mode daemon (`FLOP_DAEMON=1`):
jalan terus, sesudah sukses tidur sampai cooldown 24 jam lewat, lalu klaim lagi.
Nonce + cooldown disimpan di `~/flop-agent/faucet-state`, jadi restart/reboot
tidak pernah mengulang nonce atau menabrak cooldown. Penolakan permanen
(`agent_spend_missing` / password salah) keluar dengan kode 42 dan systemd
**tidak** me-restart-nya (`RestartPreventExitStatus=42`). Password dibaca dari
`~/flop-agent/wallet.password` lewat `FLOP_PW_FILE` — tidak tertulis di unit.

```bash
cd ~/didinska-flop-faucet && git pull
cp flop-faucet.service /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now flop-faucet
systemctl status flop-faucet
journalctl -u flop-faucet -f
```

> **Penting:** matikan dulu loop yang jalan manual/di screen sebelum service
> dinyalakan — satu loop dalam satu waktu.

## Keamanan

- Repo ini **hanya kode** — tidak ada keystore, password, atau mnemonic di dalamnya.
- Jangan pernah membagikan seed phrase / private key / password keystore ke siapa pun.
- Jangan pernah mengupload file `wallet.json` polos (isi ZIP backup) ke situs mana pun.
