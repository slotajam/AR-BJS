// Creates one account. Used by ./ftt.sh user; works without Docker too.
// Usage: FTT_NEW_PASSWORD=... node scripts/create-user.js <username> <role> <display name...>
//        role: admin, supervisor or operator
const path = require('path');
const dbm = require('../server/db');
const { hashPassword } = require('../server/auth');

const [username, role, ...nameParts] = process.argv.slice(2);
const name = nameParts.join(' ').trim();
const pw = process.env.FTT_NEW_PASSWORD || '';
const fail = (m) => { console.error(`error: ${m}`); process.exit(1); };
if (!username || !/^[a-z0-9._-]{3,40}$/i.test(username)) fail('username: 3-40 letters, digits, dot, dash or underscore');
if (!['admin', 'supervisor', 'operator'].includes(role)) fail('role must be admin, supervisor or operator');
if (!name) fail('display name is required');
if (pw.length < 10) fail('password must be at least 10 characters (set FTT_NEW_PASSWORD)');

const db = dbm.open(path.resolve(process.env.DATA_DIR || path.join(__dirname, '..', 'data')));
if (db.prepare('SELECT 1 FROM users WHERE username = ?').get(username)) fail(`user ${username} already exists`);
db.prepare('INSERT INTO users (username, display_name, password_hash, role, created_at) VALUES (?, ?, ?, ?, ?)')
  .run(username, name, hashPassword(pw), role, new Date().toISOString());
console.log(`Created ${role} account: ${username}`);
