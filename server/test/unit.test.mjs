import { test } from 'node:test';
import assert from 'node:assert/strict';
import { haversine, simplifyPath } from '../src/geo.mjs';
import { buildLegs } from '../src/services/routes.mjs';
import { extractCoords } from '../src/services/links.mjs';
import { splitSql } from '../src/migrate.mjs';
import { clientIp, sendJson } from '../src/http.mjs';
import { hashPassword, verifyPassword } from '../src/auth.mjs';
import { createMediaStore } from '../src/services/media.mjs';
import { loadConfig } from '../src/config.mjs';
import http from 'node:http';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';

test('하버사인: 6-2와 5는 약 25m', () => {
  const d = haversine({ lat: 36.525462, lng: 126.594953 }, { lat: 36.525562, lng: 126.595203 });
  assert.ok(d > 20 && d < 30, String(d));
});

test('경로선 단순화는 양 끝을 지키고 직선 위의 점을 버린다', () => {
  const line = Array.from({ length: 50 }, (_, i) => [126.59 + i * 0.0001, 36.51]);
  const s = simplifyPath(line, 5);
  assert.equal(s.length, 2);
  assert.deepEqual(s[0], [126.59, 36.51]);
});

test('묶음은 연속일 때만 한 구간', () => {
  const p = (id, k) => ({ id, lat: 0, lng: 0, cluster_key: k });
  assert.equal(buildLegs([p('a'), p('b', 'k'), p('c', 'k'), p('d')]).length, 2);
  assert.equal(buildLegs([p('a', 'k'), p('b'), p('c', 'k')]).length, 2);
  assert.deepEqual(buildLegs([p('a')]), []);
});

test('구글 주소에서 좌표와 Plus Code 뽑기', () => {
  assert.deepEqual(extractCoords('https://www.google.com/maps/place/x/@1,2,17z/data=!3d36.5!4d126.6'), { lat: 36.5, lng: 126.6 });
  assert.deepEqual(extractCoords('https://www.google.com/maps/@36.51,126.59,15z'), { lat: 36.51, lng: 126.59 });
  assert.deepEqual(extractCoords('https://www.google.com/maps/search/GH8V%2B4HG'), { plus_code: 'GH8V+4HG' });
  assert.deepEqual(extractCoords('https://www.google.com/maps'), {});
});

test('SQL 나누기는 $$ 본문 안의 ;를 건너뛴다', () => {
  const parts = splitSql(`create table a(x int); -- c;\ncreate function f() returns int language sql as $$ select 1; $$;\ninsert into a values (';');`);
  assert.equal(parts.length, 3);
});

test('접속 IP는 로컬이 아닌 마지막 X-Forwarded-For 값', () => {
  const req = (xff) => ({ headers: { 'x-forwarded-for': xff }, socket: { remoteAddress: '127.0.0.1' } });
  assert.equal(clientIp(req('1.1.1.1, 203.0.113.5, 127.0.0.1'), true), '203.0.113.5');
  assert.equal(clientIp(req('1.1.1.1'), false), '127.0.0.1');
});

test('비밀번호 해시 확인', async () => {
  const h = await hashPassword('correct-horse-battery');
  assert.ok(await verifyPassword('correct-horse-battery', h));
  assert.ok(!(await verifyPassword('wrong', h)));
  await assert.rejects(hashPassword('short'));
});

// 원시 요청: 응답 헤더와 받은 본문 바이트를 그대로 본다
function rawRequest(port, method, path = '/') {
  return new Promise((resolve, reject) => {
    const req = http.request({ host: '127.0.0.1', port, method, path }, (res) => {
      const chunks = []; res.on('data', (d) => chunks.push(d));
      res.on('end', () => resolve({ status: res.statusCode, headers: res.headers, body: Buffer.concat(chunks).toString() }));
    });
    req.on('error', reject); req.end();
  });
}

test('sendJson은 Content-Length를 붙인다 (nginx gzip_min_length). HEAD는 같은 길이에 본문 없음, 304는 길이 없음', async () => {
  const body = { error: '없는 경로입니다', n: 1 };
  const server = http.createServer((req, res) => {
    if (req.url === '/304') return sendJson(res, 304, undefined, { ETag: '"v5"' });
    if (req.url === '/204') return sendJson(res, 204, { ignored: true });
    return sendJson(res, req.url === '/404' ? 404 : 200, body);
  });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const { port } = server.address();
  try {
    const expected = Buffer.byteLength(JSON.stringify(body));
    for (const p of ['/', '/404']) {
      const r = await rawRequest(port, 'GET', p);
      assert.equal(Number(r.headers['content-length']), expected, p);
      assert.equal(r.headers['transfer-encoding'], undefined, `${p}: chunked가 아니다`);
      assert.deepEqual(JSON.parse(r.body), body);
    }
    const head = await rawRequest(port, 'HEAD');
    assert.equal(Number(head.headers['content-length']), expected, 'HEAD는 GET과 같은 길이를 알린다');
    assert.equal(head.body, '');
    const nm = await rawRequest(port, 'GET', '/304');
    assert.equal(nm.status, 304);
    assert.equal(nm.headers['content-length'], undefined, '304에는 Content-Length가 없다');
    assert.equal(nm.headers.etag, '"v5"');
    assert.equal(nm.body, '');
    const nc = await rawRequest(port, 'GET', '/204');
    assert.equal(nc.status, 204);
    assert.equal(nc.headers['content-length'], undefined);
    assert.equal(nc.body, '');
  } finally {
    server.close();
  }
});

test('사진 설정 검사: IMAGE_QUALITY는 1~100 정수, IMAGE_MAX_EDGE는 양의 정수', () => {
  const c = loadConfig({});
  const make = (over) => createMediaStore({
    mediaDir: '.', maxEdge: c.imageMaxEdge, quality: c.imageQuality, maxInputPixels: c.imageMaxInputPixels,
    targetBytes: 300 * 1024, fit: c.imageFit, sharpImpl: {}, ...over,
  });
  assert.ok(make({}).saveImage, '기본 설정은 통과');
  assert.ok(make({ quality: 1 }) && make({ quality: 100 }) && make({ maxEdge: 1 }));
  for (const quality of [0, 101, 80.5, NaN, undefined, '80']) {
    assert.throws(() => make({ quality }), /IMAGE_QUALITY는 1~100 정수/, String(quality));
  }
  for (const maxEdge of [0, -1, 1600.5, NaN, undefined]) {
    assert.throws(() => make({ maxEdge }), /IMAGE_MAX_EDGE는 양의 정수/, String(maxEdge));
  }
  assert.throws(() => make({ maxInputPixels: 0 }), /imageMaxInputPixels/);
  assert.equal(loadConfig({ IMAGE_QUALITY: 'abc' }).imageQuality, NaN, '숫자가 아니면 NaN → 위 검사에서 막힌다');
});

test('사진 설정이 잘못되면 서버가 DB에 붙기 전에 시작하지 않는다', async () => {
  const serverJs = fileURLToPath(new URL('../src/server.mjs', import.meta.url));
  for (const [key, value] of [['IMAGE_QUALITY', '0'], ['IMAGE_QUALITY', '120'], ['IMAGE_MAX_EDGE', '-5'], ['IMAGE_MAX_EDGE', 'big']]) {
    const p = spawn(process.execPath, [serverJs], {
      env: { ...process.env, [key]: value, DATABASE_URL: 'postgres://127.0.0.1:1/none', RULES_PATH: '' },
      stdio: ['ignore', 'ignore', 'pipe'],
    });
    let err = ''; p.stderr.on('data', (d) => { err += d; });
    const code = await new Promise((r) => p.on('exit', r));
    assert.equal(code, 1, `${key}=${value}`);
    assert.match(err, new RegExp(`서버를 시작하지 않습니다.*${key}`), err);
  }
});
