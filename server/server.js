// Backup di organyyyzer: un JSON con to-do, obiettivi, note e settimane tipo, un token.
// Gli eventi no: stanno nel Calendario Apple. PUT/GET /backup.
const http = require('http');
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');

const TOKEN = process.env.BACKUP_TOKEN || '';
if (TOKEN.length < 32) {
  console.error('BACKUP_TOKEN mancante o più corto di 32 caratteri');
  process.exit(1);
}
const DIR = process.env.DATA_DIR || '/data';
const HISTORY = path.join(DIR, 'history');
const FILE = path.join(DIR, 'backup.json');
const MAX_JSON = 20 * 1024 * 1024;
const KEEP_DAYS = 30;
fs.mkdirSync(HISTORY, { recursive: true });

function authorized(header = '') {
  const a = Buffer.from(header);
  const b = Buffer.from(`Bearer ${TOKEN}`);
  return a.length === b.length && crypto.timingSafeEqual(a, b);
}

/** Scrittura atomica: un'interruzione a metà non rovina la copia buona. */
function writeAtomic(file, body) {
  fs.writeFileSync(`${file}.tmp`, body);
  fs.renameSync(`${file}.tmp`, file);
}

const server = http.createServer((req, res) => {
  const end = (code, body = '') => {
    res.writeHead(code, { 'Content-Type': 'application/json' });
    res.end(body);
  };
  if (req.url !== '/backup') return end(404);
  if (!authorized(req.headers.authorization)) return end(401);

  if (req.method === 'GET') {
    return fs.readFile(FILE, (err, data) => (err ? end(404) : end(200, data)));
  }
  if (req.method !== 'PUT') return end(405);

  const chunks = [];
  let size = 0;
  req.on('data', (c) => {
    size += c.length;
    if (size > MAX_JSON) {
      end(413);
      req.destroy();
    } else {
      chunks.push(c);
    }
  });
  req.on('end', () => {
    if (size > MAX_JSON) return;
    const body = Buffer.concat(chunks);
    try {
      const data = JSON.parse(body);
      if (!['todos', 'weeks', 'days', 'templates'].every((k) => Array.isArray(data[k]))) throw new Error('forma');
    } catch {
      return end(400);
    }
    try {
      writeAtomic(FILE, body);
      // una copia per giorno, le ultime KEEP_DAYS
      fs.writeFileSync(path.join(HISTORY, `${new Date().toISOString().slice(0, 10)}.json`), body);
      for (const old of fs.readdirSync(HISTORY).sort().slice(0, -KEEP_DAYS)) fs.unlinkSync(path.join(HISTORY, old));
      end(200, '{"ok":true}');
    } catch (e) {
      console.error(e);
      end(500);
    }
  });
});
server.listen(process.env.PORT || 3000, () => console.log(`organyyyzer backup in ascolto su :${server.address().port}`));
