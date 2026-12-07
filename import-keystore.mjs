// laptop-import.mjs — Buat keystore FLOP terenkripsi BARU di laptop dari wallet.json
// hasil ekstrak ZIP backup. Password keystore = pilihan Bos sendiri, dibaca dari
// env FLOP_PW (diketik Bos di terminal laptop ini; tidak disimpan skrip di mana pun).
// Secret bergerak hanya lewat env proses anak — tidak pernah dicetak.
// File wallet.json polos DIHANCURKAN (timpa nol + hapus) setelah impor selesai.
//
// Pakai:
//   export FLOP_PW='password-baru-pilihanmu'
//   node laptop-import.mjs wallet.json
// Hasil: flop-keystore-5EZHiwMh.json di folder yang sama.
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';

const SRC = process.argv[2] || 'wallet.json';
const OUT = 'flop-keystore-5EZHiwMh.json';
const EXPECTED = '5EZHiwMhEJc976bainudcyx34fRwA9zJHTBmQKpEoCFFrJ38';

if (!fs.existsSync(SRC)) { console.error('File tidak ditemukan:', SRC); process.exit(1); }
if (!process.env.FLOP_PW) { console.error('FLOP_PW belum diset — export dulu password pilihanmu.'); process.exit(1); }

const wallet = JSON.parse(fs.readFileSync(SRC, 'utf8'));
if (wallet.address !== EXPECTED || !wallet.mnemonic) {
  console.error('ABORT: alamat/format wallet.json tidak cocok dengan wallet FLOP kita.');
  process.exit(1);
}

const r = spawnSync('flop',
  ['keys', 'import', '--secret-env', 'FLOP_SECRET', '--out', OUT,
   '--password-env', 'FLOP_PW', '--name', 'agent', '--type', 'sr25519', '--json'],
  { env: { ...process.env, FLOP_SECRET: wallet.mnemonic }, encoding: 'utf8' });

if (r.status !== 0) {
  console.error('IMPORT GAGAL:', (r.stderr || r.stdout || '').slice(0, 400));
  console.error('File polos TIDAK dihapus — perbaiki dulu penyebabnya.');
  process.exit(1);
}
let out = null; try { out = JSON.parse(r.stdout); } catch {}
console.log('Import OK; alamat terdaftar:', out?.address ?? '(cek manual)');
if (out?.address && out.address !== EXPECTED) {
  console.error('ABORT: alamat hasil impor tidak cocok. File polos TIDAK dihapus.');
  process.exit(1);
}

// Hancurkan file polos: timpa nol sepanjang ukuran aslinya, lalu hapus.
const size = fs.statSync(SRC).size;
fs.writeFileSync(SRC, Buffer.alloc(size, 0));
fs.unlinkSync(SRC);
console.log('File polos', SRC, 'sudah dihancurkan. Keystore baru:', OUT);
console.log('Di skrip loop, arahkan KEYSTORE ke file itu, lalu jalankan loop-nya.');
