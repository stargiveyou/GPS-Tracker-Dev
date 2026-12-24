// Windows 웹 앞단(scripts/web.mjs)이 nginx와 같은 경로를 나누는지 본다.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import zlib from 'node:zlib';

const script = fileURLToPath(new URL('../scripts/web.mjs', import.meta.url));
let tmp; let api; let web; let base;
const seen = [];
// 압축 시험용 파일과 묶음 (gzip_min_length 1KB보다 큰 것, 작은 것)
const BIG_JS = 'export function f(a){return a.map((x)=>x*2)}\n'.repeat(800);
const BIG_CSS = '.card{display:flex;gap:12px;padding:10px}\n'.repeat(400);
const PHOTO = Buffer.from(Array.from({ length: 20000 }, (_, i) => (i * 7919) % 251));
const BUNDLE = JSON.stringify({ version: 5, min_app_version: '1.0.0', groups: [{ id: 'g', route_legs: [{
  path: Array.from({ length: 2000 }, (_, i) => [126.59 + i * 1e-5, 36.51 + i * 1e-5]) }] }] });

const freePort = () => new Promise((r) => { const s = http.createServer().listen(0, '127.0.0.1', () => { const p = s.address().port; s.close(() => r(p)); }); });

before(async () => {
  tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'gps-web-'));
  fs.mkdirSync(path.join(tmp, 'dist', 'assets'), { recursive: true });
  fs.writeFileSync(path.join(tmp, 'dist', 'index.html'), '<!doctype html>admin');
  fs.writeFileSync(path.join(tmp, 'dist', 'assets', 'app.js'), 'console.log(1)');
  fs.writeFileSync(path.join(tmp, 'dist', 'assets', 'big.js'), BIG_JS);
  fs.writeFileSync(path.join(tmp, 'dist', 'assets', 'big.css'), BIG_CSS);
  fs.mkdirSync(path.join(tmp, 'media', 'spots'), { recursive: true });
  fs.writeFileSync(path.join(tmp, 'media', 'spots', 'a.jpg'), 'jpg');
  fs.writeFileSync(path.join(tmp, 'media', 'spots', 'big.jpg'), PHOTO);
  fs.writeFileSync(path.join(tmp, 'secret.txt'), 'secret');
  api = http.createServer((req, res) => {
    let body = ''; req.on('data', (d) => { body += d; });
    req.on('end', () => {
      seen.push({ method: req.method, url: req.url, body, xff: req.headers['x-forwarded-for'], admin: req.headers['x-gps-admin'], inm: req.headers['if-none-match'] });
      // server/src/app.mjs 의 /api/bundle 과 같게: ETag "v5", 같으면 304
      if (req.url === '/api/bundle') {
        if (req.headers['if-none-match'] === '"v5"') { res.writeHead(304, { etag: '"v5"' }).end(); return; }
        res.writeHead(200, { 'content-type': 'application/json; charset=utf-8', 'content-length': Buffer.byteLength(BUNDLE), etag: '"v5"', 'cache-control': 'no-cache' }).end(BUNDLE);
        return;
      }
      if (req.url === '/api/version') {
        const v = '{"version":5,"min_app_version":"1.0.0"}';
        res.writeHead(200, { 'content-type': 'application/json; charset=utf-8', 'content-length': Buffer.byteLength(v) }).end(v);
        return;
      }
      if (req.url === '/api/hop') {
        const v = '{"hop":true}';
        res.writeHead(200, { 'content-type': 'application/json', 'content-length': Buffer.byteLength(v), connection: 'x-hop', 'x-hop': 'secret', 'keep-alive': 'timeout=99', 'x-normal': '1' }).end(v);
        return;
      }
      if (req.url === '/api/abort') { // 본문 중간에 API 연결이 끊긴다
        res.writeHead(200, { 'content-type': 'application/json' });
        res.write('{"partial":' + '1'.repeat(2000));
        setTimeout(() => res.socket.destroy(), 30);
        return;
      }
      if (req.url === '/api/chunked') { res.writeHead(200, { 'content-type': 'application/json; charset=utf-8' }).end('{"ok":true}'); return; }
      res.writeHead(201, { 'content-type': 'application/json' }).end('{"ok":true}');
    });
  });
  await new Promise((r) => api.listen(0, '127.0.0.1', r));
  const webPort = await freePort();
  web = spawn(process.execPath, [script], {
    env: { ...process.env, HOST: '127.0.0.1', PORT: String(api.address().port), WEB_HOST: '127.0.0.1', WEB_PORT: String(webPort),
      ADMIN_WEB_DIST: path.join(tmp, 'dist'), MEDIA_DIR: path.join(tmp, 'media') },
    stdio: ['ignore', 'pipe', 'inherit'],
  });
  await new Promise((r) => web.stdout.once('data', r));
  base = `http://127.0.0.1:${webPort}`;
});

after(() => { web?.kill(); api?.close(); fs.rmSync(tmp, { recursive: true, force: true }); });

test('/ 와 없는 경로는 관리자 웹 index.html', async () => {
  for (const p of ['/', '/groups/123']) {
    const r = await fetch(base + p);
    assert.equal(r.status, 200);
    assert.equal(await r.text(), '<!doctype html>admin');
    assert.equal(r.headers.get('x-frame-options'), 'DENY');
  }
});

test('/assets 는 오래 캐시', async () => {
  const r = await fetch(base + '/assets/app.js');
  assert.equal(r.status, 200);
  assert.match(r.headers.get('cache-control'), /immutable/);
});

test('/media 는 사진 폴더에서 GET만, 밖으로 못 나감', async () => {
  const r = await fetch(base + '/media/spots/a.jpg');
  assert.equal(r.status, 200);
  assert.equal(r.headers.get('content-type'), 'image/jpeg');
  assert.equal((await fetch(base + '/media/spots/none.jpg')).status, 404);
  assert.equal((await fetch(base + '/media/..%2Fsecret.txt')).status, 404);
  assert.equal((await fetch(base + '/media/..%5Csecret.txt')).status, 404);
  // nginx limit_except GET HEAD { deny all; } 와 같게 403
  assert.equal((await fetch(base + '/media/spots/a.jpg', { method: 'DELETE' })).status, 403);
});

// fetch는 URL을 정규화하므로 원시 요청으로 보낸다
function raw(p, method = 'GET') {
  return new Promise((resolve, reject) => {
    const req = http.request({ host: '127.0.0.1', port: new URL(base).port, method, path: p }, (res) => {
      let body = ''; res.on('data', (d) => { body += d; }); res.on('end', () => resolve({ status: res.statusCode, body }));
    });
    req.on('error', reject); req.end();
  });
}

test('경로 탈출: 인코딩, 드라이브 문자, 절대 경로, 형제 폴더, NTFS 스트림은 사진 폴더 밖을 못 읽는다', async () => {
  const secret = path.join(tmp, 'secret.txt').replace(/\\/g, '/');
  fs.mkdirSync(path.join(tmp, 'media2'), { recursive: true });
  fs.writeFileSync(path.join(tmp, 'media2', 'x.jpg'), 'secret');
  const cases = ['/media/../secret.txt', '/media/%2e%2e/secret.txt', '/media/%2E%2E%2Fsecret.txt', '/media/%252e%252e/secret.txt',
    '/media/..%5Csecret.txt', '/media/' + secret, '/media/' + encodeURIComponent(secret), '/media//' + secret,
    '/media/../media2/x.jpg', '/media/..%2Fmedia2%2Fx.jpg', '/media/spots/a.jpg::$DATA', '/media/spots/a.jpg%3A%3A%24DATA', '/media/%00', '/media/%'];
  for (const p of cases) {
    const r = await raw(p);
    assert.ok(r.body !== 'secret', `${p} → 비밀 파일이 나옴`);
    assert.ok(r.status === 404 || r.body === '<!doctype html>admin', `${p} → ${r.status}`);
  }
});

test('/api 는 nginx처럼 /api/ 만 넘기고, .. 조각은 400, 16MB 넘는 본문은 413', async () => {
  const before = seen.length;
  assert.equal((await raw('/api')).body, '<!doctype html>admin');
  assert.equal((await raw('/api/../media/spots/a.jpg')).status, 400);
  assert.equal((await raw('/api/%2e%2e/x')).status, 400);
  assert.equal(seen.length, before, 'API로 넘어가지 않는다');
  const big = new Uint8Array(16 * 1024 * 1024 + 1);
  const r = await fetch(base + '/api/admin/upload', { method: 'POST', body: big }).catch(() => ({ status: 'reset' }));
  assert.ok(r.status === 413 || r.status === 'reset', String(r.status));
});

test('WEB_HOST가 루프백이 아니면 시작하지 않는다', async () => {
  const p = spawn(process.execPath, [script], { env: { ...process.env, WEB_HOST: '0.0.0.0', WEB_PORT: '0' }, stdio: 'ignore' });
  const code = await new Promise((r) => p.on('exit', r));
  assert.equal(code, 1);
});

test('/api 는 API 서버로 본문과 헤더를 넘긴다', async () => {
  const r = await fetch(base + '/api/admin/groups?x=1', { method: 'POST', headers: { 'x-gps-admin': '1', 'content-type': 'application/json' }, body: '{"title":"t"}' });
  assert.equal(r.status, 201);
  assert.deepEqual(await r.json(), { ok: true });
  const last = seen.at(-1);
  assert.equal(last.url, '/api/admin/groups?x=1');
  assert.equal(last.body, '{"title":"t"}');
  assert.equal(last.admin, '1');
  assert.ok(last.xff);
});

// fetch는 압축을 몰래 풀므로 원시 요청으로 헤더와 본문 바이트를 본다
function get(p, headers = {}, method = 'GET') {
  return new Promise((resolve, reject) => {
    const req = http.request({ host: '127.0.0.1', port: new URL(base).port, method, path: p, headers }, (res) => {
      const chunks = []; res.on('data', (d) => chunks.push(d));
      res.on('end', () => resolve({ status: res.statusCode, headers: res.headers, body: Buffer.concat(chunks) }));
    });
    req.on('error', reject); req.end();
  });
}
const GZ = { 'accept-encoding': 'gzip, deflate, br' };

test('gzip: 관리자 웹 JS·CSS와 묶음 JSON은 gzip을 받는 클라이언트에 압축해서 준다 (nginx gzip 설정과 같게)', async () => {
  for (const [p, text, type] of [['/assets/big.js', BIG_JS, /javascript/], ['/assets/big.css', BIG_CSS, /text\/css/]]) {
    const r = await get(p, GZ);
    assert.equal(r.status, 200);
    assert.equal(r.headers['content-encoding'], 'gzip', p);
    assert.match(r.headers['content-type'], type);
    assert.match(r.headers.vary, /Accept-Encoding/);
    assert.equal(r.headers['content-length'], undefined, '압축하면 길이를 모른다 (chunked)');
    assert.match(r.headers['cache-control'], /immutable/, '캐시 헤더는 그대로');
    assert.equal(r.headers['x-content-type-options'], 'nosniff');
    assert.equal(zlib.gunzipSync(r.body).toString(), text);
    assert.ok(r.body.length < Buffer.byteLength(text) / 3, `${p}: ${Buffer.byteLength(text)} → ${r.body.length}`);
  }
  const b = await get('/api/bundle', GZ);
  assert.equal(b.status, 200);
  assert.equal(b.headers['content-encoding'], 'gzip');
  assert.equal(b.headers.etag, 'W/"v5"', 'nginx처럼 압축한 응답의 ETag는 약한 ETag');
  assert.match(b.headers.vary, /Accept-Encoding/);
  assert.equal(b.headers['cache-control'], 'no-cache');
  assert.deepEqual(JSON.parse(zlib.gunzipSync(b.body)), JSON.parse(BUNDLE));
  assert.ok(b.body.length < Buffer.byteLength(BUNDLE) / 2, `묶음 ${Buffer.byteLength(BUNDLE)} → ${b.body.length}`);

  const index = await get('/', GZ);
  assert.equal(index.headers['content-encoding'], undefined, 'index.html은 1KB 미만이라 그대로');
});

test('gzip: gzip을 안 받으면, HEAD면, 작으면 그대로. 받지 않는 쪽에도 Vary는 붙인다', async () => {
  for (const headers of [{}, { 'accept-encoding': 'identity' }, { 'accept-encoding': 'gzip;q=0, deflate' }]) {
    const r = await get('/assets/big.js', headers);
    assert.equal(r.headers['content-encoding'], undefined, JSON.stringify(headers));
    assert.equal(Number(r.headers['content-length']), Buffer.byteLength(BIG_JS));
    assert.match(r.headers.vary, /Accept-Encoding/);
    assert.equal(r.body.toString(), BIG_JS);
  }
  const plain = await get('/api/bundle');
  assert.equal(plain.headers['content-encoding'], undefined);
  assert.equal(plain.headers.etag, '"v5"', '압축하지 않으면 강한 ETag 그대로');
  assert.equal(plain.body.toString(), BUNDLE);
  const head = await get('/assets/big.js', GZ, 'HEAD');
  assert.equal(head.headers['content-encoding'], undefined);
  assert.equal(Number(head.headers['content-length']), Buffer.byteLength(BIG_JS));
  assert.equal((await get('/assets/app.js', GZ)).headers['content-encoding'], undefined, '1KB 미만 JS');
  assert.equal((await get('/api/version', GZ)).headers['content-encoding'], undefined, 'Content-Length가 1KB 미만이면 그대로');
  // nginx gzip_min_length는 Content-Length가 있을 때만 본다. 길이 없이(chunked) 오면 작아도 압축한다 (nginx와 같게)
  const chunked = await get('/api/chunked', GZ);
  assert.equal(chunked.headers['content-encoding'], 'gzip');
  assert.equal(zlib.gunzipSync(chunked.body).toString(), '{"ok":true}');
});

test('gzip: 사진(/media JPEG)은 압축하지 않는다', async () => {
  const r = await get('/media/spots/big.jpg', GZ);
  assert.equal(r.status, 200);
  assert.equal(r.headers['content-type'], 'image/jpeg');
  assert.equal(r.headers['content-encoding'], undefined);
  assert.equal(r.headers.vary, undefined);
  assert.equal(Number(r.headers['content-length']), PHOTO.length);
  assert.ok(r.body.equals(PHOTO));
});

test('304 유지: 앱처럼 "v5"를 보내도, 압축 응답의 W/"v5"를 그대로 보내도 본문 없이 304', async () => {
  for (const inm of ['"v5"', 'W/"v5"']) {
    const r = await get('/api/bundle', { ...GZ, 'if-none-match': inm });
    assert.equal(r.status, 304, inm);
    assert.equal(r.body.length, 0);
    assert.equal(r.headers['content-encoding'], undefined);
    assert.equal(r.headers.etag, '"v5"');
    assert.equal(seen.at(-1).inm, '"v5"', `${inm} → API에는 W/를 뗀 값`);
  }
  const old = await get('/api/bundle', { ...GZ, 'if-none-match': 'W/"v4"' });
  assert.equal(old.status, 200, '버전이 다르면 새 묶음');
  assert.equal(old.headers['content-encoding'], 'gzip');
});

test('/api 응답의 hop-by-hop 헤더(Connection에 적힌 것, Keep-Alive, Transfer-Encoding)는 넘기지 않는다', async () => {
  const r = await get('/api/hop');
  assert.equal(r.status, 200);
  assert.equal(r.body.toString(), '{"hop":true}');
  assert.equal(r.headers['x-hop'], undefined, 'Connection에 적힌 헤더');
  assert.notEqual(r.headers['keep-alive'], 'timeout=99', 'API의 Keep-Alive 값');
  assert.doesNotMatch(r.headers.connection || '', /x-hop/);
  assert.equal(r.headers['x-normal'], '1', '보통 헤더는 그대로');
  assert.equal(r.headers['x-frame-options'], 'DENY');
  // API가 길이 없이(chunked) 보낸 응답도 압축 없이 그대로 온다 (청크 전송은 웹 앞단이 다시 붙인다)
  const chunked = await get('/api/chunked');
  assert.equal(chunked.headers['content-encoding'], undefined);
  assert.equal(chunked.body.toString(), '{"ok":true}');
});

test('API 연결이 본문 중간에 끊기면 클라이언트 응답도 끊는다 (기다리게 두지 않는다)', async () => {
  for (const headers of [{}, GZ]) {
    const outcome = await new Promise((resolve) => {
      const timer = setTimeout(() => resolve('timeout'), 3000);
      const done = (v) => { clearTimeout(timer); resolve(v); };
      const req = http.request({ host: '127.0.0.1', port: new URL(base).port, path: '/api/abort', headers }, (res) => {
        res.on('data', () => {});
        res.on('end', () => done(res.complete ? 'complete' : 'aborted'));
        res.on('error', () => done('aborted'));
        res.on('close', () => { if (!res.complete) done('aborted'); });
      });
      req.on('error', () => done('aborted'));
      req.end();
    });
    assert.equal(outcome, 'aborted', JSON.stringify(headers));
  }
});
