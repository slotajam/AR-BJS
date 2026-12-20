// Consistent copy of everything in DATA_DIR, safe while the server runs.
// Usage: node scripts/backup.js <output folder>
// Writes tanktracker.db (via VACUUM INTO), photos/, snapshots/ and code-secret.key.
const fs = require('fs');
const path = require('path');
const { DatabaseSync } = require('node:sqlite');

const dataDir = path.resolve(process.env.DATA_DIR || path.join(__dirname, '..', 'data'));
const out = path.resolve(process.argv[2] || '');
if (!process.argv[2]) { console.error('usage: node scripts/backup.js <output folder>'); process.exit(1); }
if (fs.existsSync(out) && fs.readdirSync(out).length) { console.error(`error: ${out} is not empty`); process.exit(1); }
fs.mkdirSync(out, { recursive: true });

const db = new DatabaseSync(path.join(dataDir, 'tanktracker.db'));
db.exec('PRAGMA busy_timeout = 5000');
db.prepare('VACUUM INTO ?').run(path.join(out, 'tanktracker.db'));
db.close();
for (const dir of ['photos', 'snapshots']) {
  const src = path.join(dataDir, dir);
  if (fs.existsSync(src)) fs.cpSync(src, path.join(out, dir), { recursive: true });
}
const key = path.join(dataDir, 'code-secret.key');
if (fs.existsSync(key)) fs.copyFileSync(key, path.join(out, 'code-secret.key'));
console.log(`backup written to ${out}`);
