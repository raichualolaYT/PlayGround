#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(/usr/bin/time -p dirname -- "${BASH_SOURCE[0]}")"
cd "$SCRIPT_DIR"
PROJECT_DIR="$(/usr/bin/time -p pwd -P)"
PORT="${PORT:-3000}"

if [[ -f package.json ]]; then
  /usr/bin/time -p npm install
  HAS_BUILD="$(/usr/bin/time -p node -e "const p=require('./package.json');process.stdout.write(p.scripts&&p.scripts.build?'yes':'no')")"
  if [[ "$HAS_BUILD" == yes ]]; then
    /usr/bin/time -p npm run build
  fi
fi

if [[ -f dist/index.html ]]; then
  SERVE_DIR="$PROJECT_DIR/dist"
elif [[ -f app/index.html ]]; then
  SERVE_DIR="$PROJECT_DIR/app"
elif [[ -f index.html ]]; then
  SERVE_DIR="$PROJECT_DIR"
else
  echo 'No static index.html found in app/, dist/, or project root.' >&2
  exit 1
fi

/usr/bin/time -p mkdir -p /home/runner/work/_temp/omgithub-web
/usr/bin/time -p node - "$PROJECT_DIR" "$SERVE_DIR" <<'NODE'
const fs = require('node:fs');
const path = require('node:path');
const [project, directory] = process.argv.slice(2);
fs.writeFileSync('/home/runner/work/_temp/omgithub-web/deployment-output.json', JSON.stringify({ project, directory }, null, 2) + '\n');
NODE

export PORT SERVE_DIR
/usr/bin/time -p node <<'NODE'
const http = require('node:http');
const fs = require('node:fs');
const path = require('node:path');
const root = path.resolve(process.env.SERVE_DIR);
const types = {'.html':'text/html; charset=utf-8','.css':'text/css; charset=utf-8','.js':'text/javascript; charset=utf-8','.json':'application/json; charset=utf-8','.svg':'image/svg+xml','.png':'image/png','.jpg':'image/jpeg','.jpeg':'image/jpeg'};
const server = http.createServer((req, res) => {
  let pathname;
  try { pathname = decodeURIComponent(new URL(req.url, 'http://localhost').pathname); }
  catch { res.writeHead(400).end('Bad request'); return; }
  let target = path.resolve(root, '.' + pathname);
  if (target !== root && !target.startsWith(root + path.sep)) { res.writeHead(403).end('Forbidden'); return; }
  try { if (fs.statSync(target).isDirectory()) target = path.join(target, 'index.html'); }
  catch {}
  fs.readFile(target, (error, data) => {
    if (error) { res.writeHead(error.code === 'ENOENT' ? 404 : 500).end('Not found'); return; }
    res.writeHead(200, {'Content-Type': types[path.extname(target)] || 'application/octet-stream','Cache-Control':'no-store'});
    res.end(data);
  });
});
server.listen(Number(process.env.PORT), '0.0.0.0', () => console.log(`Serving ${root} on port ${process.env.PORT}`));
for (const signal of ['SIGINT','SIGTERM']) process.on(signal, () => server.close(() => process.exit(0)));
NODE
