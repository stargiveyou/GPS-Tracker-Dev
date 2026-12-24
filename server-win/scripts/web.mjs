// Windows 테스트용 웹 앞단. 맥미니 nginx(server/nginx/gps.conf)와 같은 경로를 나눈다.
//   /        관리자 웹 빌드 결과 (admin-web/dist, 없는 경로는 index.html)
//   /api/    API 서버(HOST:PORT)로 넘긴다
//   /media/  MEDIA_DIR 의 사진 (GET, HEAD만)
// 응답 압축은 nginx gzip 설정과 같게 한다 (텍스트 형식만, 사진 제외, Vary: Accept-Encoding, 압축하면 ETag를 W/로)
// 실행: npm run web  (API 서버는 npm start 로 따로 띄운다)
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { pipeline } from 'node:stream';
import { fileURLToPath } from 'node:url';
import zlib from 'node:zlib';

const WIN_DIR = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const env = process.env;
const webHost = env.WEB_HOST || '127.0.0.1';
const webPort = Number(env.WEB_PORT || 8080);
const apiHost = env.HOST || '127.0.0.1';
const apiPort = Number(env.PORT || 8787);
const distDir = path.resolve(WIN_DIR, env.ADMIN_WEB_DIST || '../admin-web/dist');
const mediaDir = path.resolve(WIN_DIR, env.MEDIA_DIR || './media');
const MAX_BODY = 16 * 1024 * 1024; // nginx client_max_body_size 16m

// DB·API·웹 앞단은 이 PC 밖으로 열지 않는다 (CLAUDE.md). 루프백이 아니면 시작하지 않는다
const LOOPBACK = new Set(['127.0.0.1', '::1', 'localhost']);
for (const [k, v] of [['WEB_HOST', webHost], ['HOST', apiHost]]) {
  if (!LOOPBACK.has(v)) { console.error(`${k}=${v} 는 루프백 주소가 아닙니다. 127.0.0.1 로 둡니다.`); process.exit(1); }
}

const TYPES = {
  '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8',
  '.json': 'application/json', '.svg': 'image/svg+xml', '.png': 'image/png', '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg', '.webp': 'image/webp', '.ico': 'image/x-icon', '.woff2': 'font/woff2', '.txt': 'text/plain; charset=utf-8',
};
// 소문자 키: 프록시 응답의 같은 헤더를 덮어써 두 번 나가지 않게
const SECURITY = { 'x-content-type-options': 'nosniff', 'x-frame-options': 'DENY', 'referrer-policy': 'same-origin' };

// ---- 응답 압축: server/nginx/gps.conf 의 gzip 설정과 같은 값 ----------------------------------------
// gzip_types (+ nginx가 늘 대상으로 보는 text/html). image/jpeg 등 사진은 넣지 않는다
const GZIP_TYPES = new Set(['text/html', 'application/json', 'application/javascript', 'text/javascript', 'text/css',
  'image/svg+xml', 'text/plain', 'application/manifest+json']);
const GZIP_MIN_LENGTH = 1024; // gzip_min_length
const GZIP_LEVEL = 5;         // gzip_comp_level
const GZIP_STATUSES = new Set([200, 403, 404]); // nginx gzip 필터가 압축하는 상태 코드 (304 등은 그대로)

// Accept-Encoding에 gzip(또는 x-gzip)이 q>0으로 있는지. nginx처럼 * 는 보지 않는다
function acceptsGzip(value) {
  if (!value) return false;
  for (const part of String(value).toLowerCase().split(',')) {
    const [name, ...params] = part.split(';').map((x) => x.trim());
    if (name !== 'gzip' && name !== 'x-gzip') continue;
    const q = params.find((x) => x.startsWith('q='));
    return q ? Number(q.slice(2)) > 0 : true;
  }
  return false;
}

const lowerKeys = (h) => Object.fromEntries(Object.entries(h).map(([k, v]) => [k.toLowerCase(), v]));

function addVary(vary) {
  const list = (Array.isArray(vary) ? vary.join(',') : String(vary || '')).split(',').map((x) => x.trim()).filter(Boolean);
  if (list.some((x) => x === '*' || x.toLowerCase() === 'accept-encoding')) return list.join(', ');
  return [...list, 'Accept-Encoding'].join(', ');
}

// nginx gzip 필터와 같은 순서로 본다. 압축 대상 형식이면 Vary를 붙이고, 클라이언트가 gzip을 받으면
// Content-Length를 빼고 Content-Encoding: gzip, 강한 ETag는 약한 ETag(W/)로 바꾼 뒤 압축 스트림을 돌려준다.
// headers는 소문자 키 객체이고 그 자리에서 고친다. 압축하지 않으면 null
function prepareGzip(req, status, headers) {
  const type = String(headers['content-type'] || '').split(';')[0].trim().toLowerCase();
  const len = headers['content-length'];
  if (!GZIP_STATUSES.has(status) || headers['content-encoding'] || !GZIP_TYPES.has(type)
    || (len !== undefined && Number(len) < GZIP_MIN_LENGTH) || req.method === 'HEAD') return null;
  headers.vary = addVary(headers.vary);                        // gzip_vary on
  if (req.httpVersion === '1.0' || !acceptsGzip(req.headers['accept-encoding'])) return null; // gzip_http_version 1.1
  delete headers['content-length'];
  headers['content-encoding'] = 'gzip';
  if (typeof headers.etag === 'string' && !headers.etag.startsWith('W/')) headers.etag = `W/${headers.etag}`;
  return zlib.createGzip({ level: GZIP_LEVEL });
}

// root 밖으로 나가는 경로(.., 드라이브 문자, 역슬래시)와 콜론(NTFS 스트림 ::$DATA)은 null
function safeJoin(root, urlPath) {
  let rel;
  try { rel = decodeURIComponent(urlPath); } catch { return null; }
  if (rel.includes('\0') || rel.includes('\\') || rel.includes(':')) return null;
  const full = path.resolve(root, '.' + path.posix.normalize('/' + rel));
  return full === root || full.startsWith(root + path.sep) ? full : null;
}

// 스트림을 잇는다. 중간에 실패하면(파일 읽기, 압축, API 연결 끊김) 응답을 끊어 클라이언트가 기다리지 않게 한다
function pipeTo(res, ...streams) {
  pipeline(...streams, res, (err) => { if (err) res.destroy(); });
}

// hop-by-hop 헤더는 이 연결에만 쓰이므로 API 응답에서 넘기지 않는다 (RFC 9110 7.6.1, nginx proxy와 같게).
// Connection 헤더에 적힌 이름도 hop-by-hop이다. 연결 관리와 청크 전송은 Node가 클라이언트 쪽에 다시 붙인다
const HOP_BY_HOP = ['connection', 'keep-alive', 'proxy-authenticate', 'proxy-authorization', 'proxy-connection', 'te', 'trailer', 'transfer-encoding', 'upgrade'];
function withoutHopByHop(headers) {
  const out = { ...headers };
  const listed = String(headers.connection || '').split(',').map((x) => x.trim().toLowerCase()).filter(Boolean);
  for (const k of [...HOP_BY_HOP, ...listed]) delete out[k];
  return out;
}

function sendFile(req, res, file, extraHeaders = {}) {
  fs.stat(file, (err, st) => {
    if (err || !st.isFile()) { res.writeHead(404, SECURITY).end('not found'); return; }
    const headers = lowerKeys({
      ...SECURITY, ...extraHeaders,
      'Content-Type': TYPES[path.extname(file).toLowerCase()] || 'application/octet-stream',
      'Content-Length': st.size,
    });
    const gzip = prepareGzip(req, 200, headers);
    res.writeHead(200, headers);
    if (req.method === 'HEAD') { res.end(); return; }
    const src = fs.createReadStream(file);
    if (gzip) pipeTo(res, src, gzip); else pipeTo(res, src);
  });
}

function proxyApi(req, res) {
  // nginx는 경로를 정규화한 뒤 location을 고른다. 여기서는 정규화하지 않고 . / .. 조각을 막는다
  let decoded;
  try { decoded = decodeURIComponent((req.url || '').split('?')[0]); } catch { decoded = '..'; }
  if (decoded.split(/[\\/]/).some((seg) => seg === '..' || seg === '.')) { res.writeHead(400, SECURITY).end(); return; }
  if (Number(req.headers['content-length'] || 0) > MAX_BODY) { res.writeHead(413, SECURITY).end(); req.resume(); return; }
  const headers = { ...req.headers };
  const xff = headers['x-forwarded-for'];
  headers['x-forwarded-for'] = (xff ? `${xff}, ` : '') + req.socket.remoteAddress;
  headers['x-forwarded-proto'] = 'http';
  // nginx와 같게 If-None-Match의 W/를 떼어 넘긴다. 압축한 응답의 ETag(W/"v5")를 그대로 돌려보내도 304를 받는다
  const weak = typeof headers['if-none-match'] === 'string' && /^W\/("[^"]*")$/.exec(headers['if-none-match']);
  if (weak) headers['if-none-match'] = weak[1];
  const up = http.request({ host: apiHost, port: apiPort, method: req.method, path: req.url, headers, timeout: 60_000 }, (r) => {
    const out = { ...withoutHopByHop(r.headers), ...SECURITY };
    const gzip = prepareGzip(req, r.statusCode, out);
    res.writeHead(r.statusCode, out);
    if (gzip) pipeTo(res, r, gzip); else pipeTo(res, r);
  });
  up.on('timeout', () => up.destroy(new Error('timeout')));
  up.on('error', () => { if (!res.headersSent) res.writeHead(502, SECURITY).end('API 서버에 연결할 수 없습니다'); else res.destroy(); });
  // Content-Length 없이(chunked) 오는 본문도 16MB에서 끊고 413
  let size = 0;
  req.on('data', (chunk) => {
    size += chunk.length;
    if (size > MAX_BODY) {
      req.unpipe(up); up.destroy();
      if (!res.headersSent) res.writeHead(413, { ...SECURITY, connection: 'close' }).end();
      req.resume();
    }
  });
  req.pipe(up);
}

const server = http.createServer((req, res) => {
  const urlPath = (req.url || '/').split('?')[0];
  if (urlPath.startsWith('/api/')) return proxyApi(req, res); // nginx location /api/ 와 같게, /api 는 아래 SPA로
  if (req.method !== 'GET' && req.method !== 'HEAD') {
    // nginx: /media 는 limit_except GET HEAD { deny all; } → 403, 정적 파일은 405
    res.writeHead(urlPath.startsWith('/media/') ? 403 : 405, SECURITY).end(); return;
  }
  if (urlPath.startsWith('/media/')) {
    const file = safeJoin(mediaDir, urlPath.slice('/media/'.length));
    if (!file) { res.writeHead(404, SECURITY).end(); return; }
    return sendFile(req, res, file, { 'Cache-Control': 'public, max-age=604800' });
  }
  if (urlPath.startsWith('/assets/')) {
    const file = safeJoin(distDir, urlPath.slice(1));
    if (!file) { res.writeHead(404, SECURITY).end(); return; }
    return sendFile(req, res, file, { 'Cache-Control': 'public, max-age=2592000, immutable' });
  }
  const file = safeJoin(distDir, urlPath.slice(1));
  if (file && fs.existsSync(file) && fs.statSync(file).isFile()) return sendFile(req, res, file);
  return sendFile(req, res, path.join(distDir, 'index.html'), { 'Cache-Control': 'no-cache' }); // try_files ... /index.html
});

server.listen(webPort, webHost, () => {
  console.log(`웹 앞단: http://${webHost}:${webPort}  (/api → ${apiHost}:${apiPort}, /media → ${mediaDir})`);
  if (!fs.existsSync(path.join(distDir, 'index.html'))) {
    console.warn(`관리자 웹 빌드가 없습니다: ${distDir}. admin-web 에서 npm run build 를 먼저 하세요.`);
  }
});
