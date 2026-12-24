// 실제 PostgreSQL(임시 클러스터)에 붙여 API 전체를 돌려 보는 통합 테스트
import { test as baseTest, before, after } from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createRequire } from 'node:module';
import { startTestDb, hasPostgres, requirePostgres, pgBinDirs } from './support/testDb.mjs';
import { createApp } from '../src/app.mjs';
import { loadConfig } from '../src/config.mjs';
import { hashPassword } from '../src/auth.mjs';
import { createMediaStore, fitJpeg } from '../src/services/media.mjs';
import { loadRules, uploadTargetBytes } from '../src/rules.mjs';

const rules = loadRules();

// sharp: 서버 폴더에 설치돼 있으면 그것을, 없으면 이 작업 환경의 전역 설치본을 쓴다
async function loadSharp() {
  try { return (await import('sharp')).default; } catch { /* 없음 */ }
  for (const dir of ['/opt/npm-tools/node_modules']) {
    try { return createRequire(path.join(dir, 'x.js'))('sharp'); } catch { /* 없음 */ }
  }
  return null;
}

// 예제 코스 (홍성 7곳). 6-2와 5는 25m 떨어진 묶음
const EXAMPLE = [
  ['9', 36.515313, 126.593953], ['8', 36.515538, 126.603516], ['7', 36.516687, 126.598641],
  ['6-1', 36.515262, 126.600047], ['6-2', 36.525462, 126.594953], ['5', 36.525562, 126.595203],
  ['4', 36.517937, 126.597047],
];

// PostgreSQL 바이너리(initdb, pg_ctl, createdb)가 없으면 실패 대신 skip 한다 (README '테스트').
// REQUIRE_PG=1이면 skip 하지 않고 실패한다 (맥미니에서 통합 테스트가 몰래 빠지지 않게)
const PG_READY = hasPostgres();
// test(name, fn) 와 test(name, { skip }, fn) 둘 다 받는다. 옵션을 넘긴 테스트의 본문이 빠지지 않게 한다
const test = (name, opts, fn) => {
  if (typeof opts === 'function') { fn = opts; opts = {}; }
  return baseTest(name, { ...opts, skip: PG_READY ? (opts.skip || false) : 'PostgreSQL 없음' }, fn);
};
if (requirePostgres() && !PG_READY) {
  baseTest('REQUIRE_PG=1: PostgreSQL 바이너리가 있어야 한다', () => {
    assert.fail(`initdb/pg_ctl/createdb를 찾지 못했다. PG_BIN 환경 변수로 bin 폴더를 지정한다. 찾아본 곳: ${pgBinDirs().join(', ')}, PATH`);
  });
}

const sharp = await loadSharp();
let pg; let server; let base; let app; let mediaDir;
// 사진 크기 맞추기: 못 맞추는 경우를 보려고 테스트에서만 목표 크기를 바꿔 넣는다 (null이면 rules.json 값)
let targetOverride = null;
const TARGET_BYTES = uploadTargetBytes(rules);
const IMAGE_FIT = loadConfig({}).imageFit;
const directionCalls = [];
let directionsMode = 'ok';
const fakeDirections = async (from, to) => {
  directionCalls.push({ from, to });
  if (directionsMode === 'fail') throw new Error('kakao down');
  const d = Math.round(Math.hypot((to.lat - from.lat) * 111000, (to.lng - from.lng) * 89000) * 1.3);
  return { distance_m: directionsMode === 'far' ? d * 10 + 5000 : d, duration_s: Math.round(d / 8),
    path: [[from.lng, from.lat], [(from.lng + to.lng) / 2, (from.lat + to.lat) / 2], [to.lng, to.lat]] };
};
const fakeFetch = async (url) => {
  const u = String(url);
  const redirect = (loc) => new Response(null, { status: 302, headers: { location: loc } });
  if (u.startsWith('https://maps.app.goo.gl/abc')) return redirect('https://www.google.com/maps/place/X/@36.51,126.59,17z/data=!3d36.515313!4d126.593953');
  if (u.startsWith('https://maps.app.goo.gl/evil')) return redirect('http://169.254.169.254/latest/meta-data');
  return new Response('ok', { status: 200 });
};

let cookie = '';
async function api(method, p, { body, headers = {}, raw, auth = true, admin = true } = {}) {
  const h = { ...headers };
  if (auth && cookie) h.cookie = cookie;
  if (admin) h['x-gps-admin'] = '1';
  let payload;
  if (raw) { payload = raw; } else if (body !== undefined) { payload = JSON.stringify(body); h['content-type'] = 'application/json'; }
  const res = await fetch(base + p, { method, headers: h, body: payload });
  const text = await res.text();
  return { status: res.status, headers: res.headers, body: text ? JSON.parse(text) : undefined };
}

function overridableTarget(store) {
  return { ...store, saveImage: (buf, folder) => store.saveImage(buf, folder, targetOverride ? { targetBytes: targetOverride } : {}) };
}

// 잡음이 많은 사진 (긴 변 1600px q80로 다시 만들면 목표 크기를 넘는다). 시드가 같으면 같은 사진
function noisyPhoto(width, height, { seed = 1, orientation } = {}) {
  const px = Buffer.alloc(width * height * 3);
  let s = seed;
  for (let i = 0; i < px.length; i++) {
    s = (s * 1103515245 + 12345) & 0x7fffffff;
    px[i] = (s >> 8) & 0xff;
  }
  let img = sharp(px, { raw: { width, height, channels: 3 } }).jpeg({ quality: 95 });
  img = orientation
    ? img.withMetadata({ orientation })
    : img.withExif({ IFD0: { Copyright: 'test' }, IFD3: { GPSLatitudeRef: 'N', GPSLatitude: '36/1 30/1 0/1' } });
  return img.toBuffer();
}

// 머리글만 width×height인 작은 8비트 흑백 PNG. 픽셀 데이터는 한 줄뿐이다 (실제로 풀면 실패)
async function headerOnlyPng(width, height) {
  const crcTable = Array.from({ length: 256 }, (_, n) => { let c = n; for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1; return c >>> 0; });
  const crc32 = (buf) => { let c = 0xffffffff; for (const b of buf) c = crcTable[(c ^ b) & 0xff] ^ (c >>> 8); return (c ^ 0xffffffff) >>> 0; };
  const chunk = (type, data) => {
    const td = Buffer.concat([Buffer.from(type), data]);
    const len = Buffer.alloc(4); len.writeUInt32BE(data.length);
    const crc = Buffer.alloc(4); crc.writeUInt32BE(crc32(td));
    return Buffer.concat([len, td, crc]);
  };
  const ihdr = Buffer.alloc(13); ihdr.writeUInt32BE(width, 0); ihdr.writeUInt32BE(height, 4); ihdr[8] = 8;
  const { deflateSync } = await import('node:zlib');
  return Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk('IHDR', ihdr),
    chunk('IDAT', deflateSync(Buffer.alloc(width + 1))), chunk('IEND', Buffer.alloc(0))]);
}

before(async () => {
  if (!PG_READY) return;
  pg = await startTestDb();
  mediaDir = fs.mkdtempSync(path.join(os.tmpdir(), 'gps-media-'));
  const config = { ...loadConfig({}), cookieSecure: false, routeDebounceMs: 0, loginMaxFailures: 3, mediaDir };
  app = createApp({
    db: pg.db, config, rules, directions: fakeDirections, fetchImpl: fakeFetch, log: (m) => { if (process.env.DEBUG_LOG) console.error('LOG', m); },
    media: overridableTarget(createMediaStore({
      mediaDir, maxEdge: config.imageMaxEdge, quality: config.imageQuality, maxInputPixels: config.imageMaxInputPixels,
      targetBytes: TARGET_BYTES, fit: config.imageFit, sharpImpl: sharp ?? undefined,
    })),
  });
  server = http.createServer(app);
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  base = `http://127.0.0.1:${server.address().port}`;
  await pg.db.query('insert into admins (email, password_hash) values ($1, $2)',
    ['husky@example.com', await hashPassword('correct-horse-battery')]);
});

after(async () => {
  if (!PG_READY) return;
  await app?.idle();
  server?.close();
  await pg?.stop();
  fs.rmSync(mediaDir, { recursive: true, force: true });
});

const version = async () => (await api('GET', '/api/version', { auth: false, admin: false })).body.version;
const bundle = async () => (await api('GET', '/api/bundle', { auth: false, admin: false })).body;

let groupId; const spotIds = {};

test('공개 API는 로그인 없이 열리고, 처음 버전은 1', async () => {
  assert.equal((await api('GET', '/api/health', { auth: false, admin: false })).status, 200);
  const v = await api('GET', '/api/version', { auth: false, admin: false });
  assert.deepEqual(v.body, { version: 1, min_app_version: '1.0.0' });
  assert.deepEqual((await bundle()).groups, []);
});

test('관리자 API는 로그인과 X-GPS-Admin 헤더가 필요하다', async () => {
  assert.equal((await api('GET', '/api/admin/groups', { auth: false })).status, 401);
  const noHeader = await api('POST', '/api/admin/groups', { body: { title: 'x' }, admin: false });
  assert.equal(noHeader.status, 403);
});

test('로그인 실패가 쌓이면 그 IP는 잠긴다', async () => {
  const h = { 'x-forwarded-for': '203.0.113.9' };
  for (let i = 0; i < 3; i++) {
    const r = await api('POST', '/api/admin/login', { body: { email: 'husky@example.com', password: 'wrong-password' }, headers: h, auth: false });
    assert.equal(r.status, 401);
  }
  const locked = await api('POST', '/api/admin/login', { body: { email: 'husky@example.com', password: 'correct-horse-battery' }, headers: h, auth: false });
  assert.equal(locked.status, 429);
});

test('로그인하면 HttpOnly 세션 쿠키를 받는다', async () => {
  const r = await api('POST', '/api/admin/login', {
    body: { email: 'HUSKY@example.com', password: 'correct-horse-battery' }, auth: false });
  assert.equal(r.status, 200);
  const set = r.headers.get('set-cookie');
  assert.match(set, /gps_session=.+; HttpOnly; Path=\/api\/admin; SameSite=Strict/);
  cookie = set.split(';')[0];
  assert.equal((await api('GET', '/api/admin/me')).body.email, 'husky@example.com');
  const sessions = (await pg.db.query('select token_hash from sessions')).rows;
  assert.ok(sessions.every((s) => !cookie.includes(s.token_hash)), 'DB에는 토큰 원문이 없다');
});

test('코스와 지점을 만들면 draft로 시작하고 앱에는 안 보인다', async () => {
  const g = await api('POST', '/api/admin/groups', { body: { title: '예제 코스', road_profile: 'national', status: 'active' } });
  assert.equal(g.status, 201);
  assert.equal(g.body.status, 'draft');
  groupId = g.body.id;
  for (const [code, lat, lng] of EXAMPLE) {
    const s = await api('POST', `/api/admin/groups/${groupId}/spots`, {
      body: { code, name: `지점 ${code}`, lat, lng, summary: `${code} 설명`, cluster_key: ['6-2', '5'].includes(code) ? 'c65' : null } });
    assert.equal(s.status, 201, JSON.stringify(s.body));
    assert.equal(s.body.status, 'draft');
    spotIds[code] = s.body.id;
  }
  assert.equal(await version(), 1);
  assert.deepEqual((await bundle()).groups, []);
});

test('입력 검증: 반경, 번호 중복, 모르는 필드', async () => {
  const bad = await api('PATCH', `/api/admin/spots/${spotIds['9']}`, { body: { enter_radius: 200, exit_radius: 150 } });
  assert.equal(bad.status, 400);
  assert.match(bad.body.error, /이탈 반경은 진입 반경보다/);
  const range = await api('PATCH', `/api/admin/spots/${spotIds['9']}`, { body: { enter_radius: 10 } });
  assert.equal(range.status, 400);
  const dup = await api('POST', `/api/admin/groups/${groupId}/spots`, { body: { code: '9', name: 'x', lat: 36.5, lng: 126.6 } });
  assert.equal(dup.status, 409);
  const unknown = await api('PATCH', `/api/admin/spots/${spotIds['9']}`, { body: { group_id: groupId } });
  assert.equal(unknown.status, 400);
  const notFound = await api('GET', '/api/admin/spots/not-a-uuid');
  assert.equal(notFound.status, 404);
});

test('이탈 반경 검사: 진입 반경을 비운 지점은 코스 도로 유형 프리셋과 비교한다 (api.md 2026-12-13)', async () => {
  const preset = (p) => rules.road_profiles[p].enter_radius_m;
  const n = preset('national'); const h = preset('highway'); const c = preset('city');
  const minR = rules.enter_radius_range_m.min;
  assert.ok(c < n && n + 30 < h, '시험 데이터 전제');
  const g = await api('POST', '/api/admin/groups', { body: { title: '반경 검사 코스', road_profile: 'national' } });
  assert.equal(g.status, 201);
  const gid = g.body.id;
  const at = { lat: 36.52, lng: 126.6 };

  // POST spots: 진입 반경이 비어 있으면 프리셋(국도)과 비교
  const badPost = await api('POST', `/api/admin/groups/${gid}/spots`, { body: { code: 'A', name: 'a', ...at, exit_radius: n } });
  assert.equal(badPost.status, 400, JSON.stringify(badPost.body));
  assert.equal(badPost.body.field, 'exit_radius');
  assert.equal(badPost.body.constraint, 'exit_gt_enter');
  assert.match(badPost.body.error, /이탈 반경은 진입 반경보다/);
  assert.match(badPost.body.error, new RegExp(rules.road_profiles.national.label));
  const a = await api('POST', `/api/admin/groups/${gid}/spots`, { body: { code: 'A', name: 'a', ...at, exit_radius: n + 30 } });
  assert.equal(a.status, 201, JSON.stringify(a.body));
  // 진입 반경을 정하면 그 값과 비교한다
  const b = await api('POST', `/api/admin/groups/${gid}/spots`, { body: { code: 'B', name: 'b', ...at, enter_radius: minR, exit_radius: n } });
  assert.equal(b.status, 201, JSON.stringify(b.body));
  const cSpot = await api('POST', `/api/admin/groups/${gid}/spots`, { body: { code: 'C', name: 'c', ...at } });
  assert.equal(cSpot.status, 201, '반경을 모두 비우면 항상 통과');

  // PATCH spots: 저장될 값(요청 + 지금 값)으로 검사
  const badPatch = await api('PATCH', `/api/admin/spots/${a.body.id}`, { body: { exit_radius: n } });
  assert.equal(badPatch.status, 400);
  assert.equal(badPatch.body.field, 'exit_radius');
  assert.equal(badPatch.body.constraint, 'exit_gt_enter');
  const clearEnter = await api('PATCH', `/api/admin/spots/${b.body.id}`, { body: { enter_radius: null } });
  assert.equal(clearEnter.status, 400, '진입 반경을 비우면 남은 이탈 반경을 프리셋과 비교');
  assert.equal(clearEnter.body.constraint, 'exit_gt_enter');
  assert.equal((await api('GET', `/api/admin/spots/${b.body.id}`)).body.enter_radius, minR, '막힌 변경은 저장되지 않는다');
  assert.equal((await api('PATCH', `/api/admin/spots/${a.body.id}`, { body: { name: 'a2' } })).status, 200);
  assert.equal((await api('PATCH', `/api/admin/spots/${cSpot.body.id}`, { body: { exit_radius: n + 1 } })).status, 200);

  // PATCH groups road_profile: 새 프리셋 기준 위반 지점이 있으면 막고 지점을 알려 준다
  const badProfile = await api('PATCH', `/api/admin/groups/${gid}`, { body: { road_profile: 'highway' } });
  assert.equal(badProfile.status, 400, JSON.stringify(badProfile.body));
  assert.equal(badProfile.body.field, 'road_profile');
  assert.equal(badProfile.body.constraint, 'exit_gt_enter');
  assert.deepEqual(badProfile.body.spots, [
    { id: a.body.id, code: 'A', exit_radius: n + 30, enter_radius: h },
    { id: cSpot.body.id, code: 'C', exit_radius: n + 1, enter_radius: h },
  ]);
  assert.match(badProfile.body.error, /A\(이탈/);
  assert.match(badProfile.body.error, /C\(이탈/);
  assert.equal((await api('GET', `/api/admin/groups/${gid}`)).body.road_profile, 'national', '막힌 변경은 저장되지 않는다');
  const withTitle = await api('PATCH', `/api/admin/groups/${gid}`, { body: { title: '바뀌면 안 됨', road_profile: 'highway' } });
  assert.equal(withTitle.status, 400);
  assert.equal((await api('GET', `/api/admin/groups/${gid}`)).body.title, '반경 검사 코스', '같은 요청의 다른 필드도 저장되지 않는다');
  // 같은 도로 유형을 다시 보내거나, 더 작은 프리셋으로 바꾸는 것은 통과
  assert.equal((await api('PATCH', `/api/admin/groups/${gid}`, { body: { road_profile: 'national', title: '반경 검사 코스' } })).status, 200);
  assert.equal((await api('PATCH', `/api/admin/groups/${gid}`, { body: { road_profile: 'city' } })).status, 200);

  // 위반 지점을 고치면 바꿀 수 있다
  assert.equal((await api('PATCH', `/api/admin/spots/${a.body.id}`, { body: { exit_radius: null } })).status, 200);
  assert.equal((await api('PATCH', `/api/admin/spots/${cSpot.body.id}`, { body: { exit_radius: h + 1 } })).status, 200);
  const okProfile = await api('PATCH', `/api/admin/groups/${gid}`, { body: { road_profile: 'highway' } });
  assert.equal(okProfile.status, 200, JSON.stringify(okProfile.body));
  assert.equal(okProfile.body.road_profile, 'highway');
  const badHighway = await api('POST', `/api/admin/groups/${gid}/spots`, { body: { code: 'D', name: 'd', ...at, exit_radius: h } });
  assert.equal(badHighway.status, 400);
  assert.match(badHighway.body.error, new RegExp(`진입 ${h}m`));

  // 코스 복제는 도로 유형과 반경을 그대로 옮기므로 위반이 생기지 않는다
  const dup = await api('POST', `/api/admin/groups/${gid}/duplicate`, { body: {} });
  assert.equal(dup.status, 201);
  await app.idle();
  const copy = (await api('GET', `/api/admin/groups/${dup.body.id}`)).body;
  assert.equal(copy.road_profile, 'highway');
  assert.deepEqual(copy.spots.map((s) => [s.code, s.enter_radius, s.exit_radius]),
    [['A', null, null], ['B', minR, n], ['C', null, h + 1]]);
});

test('공개 지점이 2곳 미만이면 코스를 공개할 수 없다', async () => {
  await api('PATCH', `/api/admin/spots/${spotIds['9']}`, { body: { status: 'active' } });
  const r = await api('PATCH', `/api/admin/groups/${groupId}`, { body: { status: 'active' } });
  assert.equal(r.status, 400);
  assert.match(r.body.error, /2곳 이상/);
});

test('지점과 코스를 공개하면 버전이 오르고 묶음에 공개 지점만 담긴다', async () => {
  for (const code of ['8', '7', '6-1', '6-2', '5', '4']) {
    const r = await api('PATCH', `/api/admin/spots/${spotIds[code]}`, { body: { status: 'active' } });
    assert.equal(r.status, 200);
  }
  const before = await version();
  const r = await api('PATCH', `/api/admin/groups/${groupId}`, { body: { status: 'active' } });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  await app.idle();
  assert.ok((await version()) > before);
  const b = await bundle();
  assert.equal(b.groups.length, 1);
  assert.deepEqual(b.groups[0].spots.map((s) => s.code), EXAMPLE.map((e) => e[0]));
  assert.equal(b.groups[0].road_profile, 'national');
});

test('경로: 묶음(6-2·5)은 한 구간으로 보고, 7곳이면 구간은 5개', async () => {
  await app.idle();
  const b = await bundle();
  const legs = b.groups[0].route_legs;
  assert.equal(legs.length, 5);
  assert.ok(legs.every((l) => l.status === 'ok'));
  assert.ok(legs.some((l) => l.to_spot === spotIds['6-2']), '묶음에는 첫 지점(6-2)으로 들어간다');
  assert.ok(legs.some((l) => l.from_spot === spotIds['5']), '묶음에서는 마지막 지점(5)에서 나온다');
  assert.ok(!legs.some((l) => l.from_spot === spotIds['6-2'] && l.to_spot === spotIds['5']));
});

test('ETag가 같으면 304로 본문 없이 답한다 (ngrok 데이터 한도)', async () => {
  const first = await fetch(`${base}/api/bundle`);
  const etag = first.headers.get('etag');
  await first.text();
  const second = await fetch(`${base}/api/bundle`, { headers: { 'if-none-match': etag } });
  assert.equal(second.status, 304);
  assert.equal(await second.text(), '');
});

test('순서 저장: 묶음이 떨어지면 막고, 정상 저장은 버전을 한 번만 올린다', async () => {
  const ids = EXAMPLE.map((e) => spotIds[e[0]]);
  const broken = [ids[4], ids[0], ids[5], ids[1], ids[2], ids[3], ids[6]];
  const r1 = await api('PUT', `/api/admin/groups/${groupId}/order`, { body: { ids: broken } });
  assert.equal(r1.status, 400);
  assert.match(r1.body.error, /묶음/);
  const missing = await api('PUT', `/api/admin/groups/${groupId}/order`, { body: { ids: ids.slice(1) } });
  assert.equal(missing.status, 400);
  await app.idle();
  const before = await version();
  const reordered = [ids[6], ids[4], ids[5], ids[0], ids[1], ids[2], ids[3]];
  const r2 = await api('PUT', `/api/admin/groups/${groupId}/order`, { body: { ids: reordered } });
  assert.equal(r2.status, 200);
  assert.equal(await version(), before + 1, '여러 행이 바뀌어도 한 트랜잭션이면 +1');
  await app.idle();
  const b = await bundle();
  assert.deepEqual(b.groups[0].spots.map((s) => s.code), ['4', '6-2', '5', '9', '8', '7', '6-1']);
  assert.equal(b.groups[0].route_legs.length, 5);
});

test('길찾기가 실패하거나 직선의 3배를 넘으면 "needs_check"', async () => {
  directionsMode = 'far';
  let r = await api('POST', `/api/admin/groups/${groupId}/routes/recompute`, { body: {} });
  assert.equal(r.status, 200);
  assert.equal(r.body.needs_check, 5);
  directionsMode = 'fail';
  r = await api('POST', `/api/admin/groups/${groupId}/routes/recompute`, { body: {} });
  assert.equal(r.body.needs_check, 5);
  directionsMode = 'ok';
  r = await api('POST', `/api/admin/groups/${groupId}/routes/recompute`, { body: {} });
  assert.equal(r.body.needs_check, 0);
});

test('해제한 지점은 묶음에서 빠지고, 완전 삭제는 해제 + 번호 확인이 필요하다', async () => {
  const active = await api('DELETE', `/api/admin/spots/${spotIds['4']}`, { body: { confirm: '4' } });
  assert.equal(active.status, 400);
  await api('PATCH', `/api/admin/spots/${spotIds['4']}`, { body: { status: 'inactive' } });
  await app.idle();
  assert.ok(!(await bundle()).groups[0].spots.some((s) => s.code === '4'));
  const wrong = await api('DELETE', `/api/admin/spots/${spotIds['4']}`, { body: { confirm: '5' } });
  assert.equal(wrong.status, 400);
  const ok = await api('DELETE', `/api/admin/spots/${spotIds['4']}`, { body: { confirm: '4' } });
  assert.equal(ok.status, 200);
  assert.equal((await api('GET', `/api/admin/spots/${spotIds['4']}`)).status, 404);
});

test('사진: 줄여서 저장하고 촬영 위치(EXIF)는 지운다', { skip: !sharp && 'sharp 없음' }, async () => {
  const src = await sharp({ create: { width: 3000, height: 2000, channels: 3, background: '#3a6' } })
    .jpeg().withExif({ IFD0: { Copyright: 'test' }, IFD3: { GPSLatitudeRef: 'N', GPSLatitude: '36/1 30/1 0/1' } })
    .toBuffer();
  assert.ok((await sharp(src).metadata()).exif, '원본에는 EXIF가 있다');
  const r = await api('POST', `/api/admin/spots/${spotIds['9']}/images?caption=정면`, { raw: src, headers: { 'content-type': 'image/jpeg' } });
  assert.equal(r.status, 201, JSON.stringify(r.body));
  assert.equal(r.body.width, 1600);
  const file = path.join(mediaDir, r.body.path);
  assert.ok(fs.existsSync(file));
  const meta = await sharp(fs.readFileSync(file)).metadata();
  assert.equal(meta.exif, undefined, '저장본에 EXIF가 없다');
  await app.idle();
  const b = await bundle();
  const spot9 = b.groups[0].spots.find((s) => s.code === '9');
  assert.equal(spot9.images[0].caption, '정면');

  const notImage = await api('POST', `/api/admin/spots/${spotIds['9']}/images`, { raw: Buffer.from('hello'), headers: { 'content-type': 'image/png' } });
  assert.equal(notImage.status, 400);
  assert.equal(notImage.body.error, '이미지 파일이 아닙니다');
  const notImageType = await api('POST', `/api/admin/spots/${spotIds['9']}/images`, { raw: Buffer.from('hello'), headers: { 'content-type': 'text/plain' } });
  assert.equal(notImageType.status, 415);
});

test('사진 크기: 잡음이 많은 큰 사진도 목표 크기(rules.json upload_target_kb) 안으로 맞춘다. EXIF 없음, 회전 보정 유지', { skip: !sharp && 'sharp 없음' }, async () => {
  const src = await noisyPhoto(1600, 1200);
  assert.ok((await sharp(src).metadata()).exif, '원본에는 EXIF가 있다');
  const plain = await sharp(src).jpeg({ quality: 80, mozjpeg: true }).toBuffer();
  assert.ok(plain.length > TARGET_BYTES, `전제: 1600px q80이면 목표를 넘는다 (${plain.length} > ${TARGET_BYTES})`);

  const r = await api('POST', `/api/admin/spots/${spotIds['8']}/images`, { raw: src, headers: { 'content-type': 'image/jpeg' } });
  assert.equal(r.status, 201, JSON.stringify(r.body));
  assert.equal(r.body.size_warning, undefined, '목표 안이면 size_warning이 없다');
  assert.ok(r.body.bytes <= TARGET_BYTES, `${r.body.bytes} <= ${TARGET_BYTES}`);
  const file = fs.readFileSync(path.join(mediaDir, r.body.path));
  assert.equal(file.length, r.body.bytes);
  const meta = await sharp(file).metadata();
  assert.equal(meta.format, 'jpeg');
  assert.equal(meta.exif, undefined, '다시 만든 결과에도 EXIF가 없다');
  assert.deepEqual([meta.width, meta.height], [r.body.width, r.body.height]);

  // EXIF 회전(6: 시계 방향 90도)이 있는 가로 사진 → 세로로 저장. 품질·긴 변을 줄여 다시 만들어도 회전이 유지된다
  const rotated = await noisyPhoto(1600, 1200, { seed: 7, orientation: 6 });
  const rr = await api('POST', `/api/admin/spots/${spotIds['8']}/images`, { raw: rotated, headers: { 'content-type': 'image/jpeg' } });
  assert.equal(rr.status, 201, JSON.stringify(rr.body));
  assert.ok(rr.body.bytes <= TARGET_BYTES);
  assert.ok(rr.body.height > rr.body.width, `세로로 저장 (${rr.body.width}×${rr.body.height})`);
  const rmeta = await sharp(fs.readFileSync(path.join(mediaDir, rr.body.path))).metadata();
  assert.equal(rmeta.exif, undefined);
  assert.equal(rmeta.orientation, undefined, '회전 태그 없이 픽셀이 돌아가 있다');
});

test('사진 크기: 이미 작은 사진은 늘리지도 줄이지도 않고 작게 저장한다', { skip: !sharp && 'sharp 없음' }, async () => {
  const src = await sharp({ create: { width: 800, height: 600, channels: 3, background: '#3a6' } }).jpeg().toBuffer();
  const r = await api('POST', `/api/admin/spots/${spotIds['8']}/images`, { raw: src, headers: { 'content-type': 'image/jpeg' } });
  assert.equal(r.status, 201, JSON.stringify(r.body));
  assert.deepEqual([r.body.width, r.body.height], [800, 600]);
  assert.ok(r.body.bytes < 50 * 1024, `작게 저장 (${r.body.bytes}B)`);
  assert.equal(r.body.size_warning, undefined);
});

test('사진 크기: 끝까지 못 맞추면 가장 작은 결과를 저장하고 size_warning을 준다 (지점 사진, 대표 사진)', { skip: !sharp && 'sharp 없음' }, async () => {
  const src = await noisyPhoto(1600, 1200, { seed: 3 });
  const g = await api('POST', '/api/admin/groups', { body: { title: '사진 크기 코스' } });
  assert.equal(g.status, 201);
  try {
    targetOverride = 1000; // 1000B: 최저 품질, 긴 변을 줄여도 못 맞춘다
    const r = await api('POST', `/api/admin/spots/${spotIds['8']}/images`, { raw: src, headers: { 'content-type': 'image/jpeg' } });
    assert.equal(r.status, 201, JSON.stringify(r.body));
    assert.deepEqual(r.body.size_warning, { bytes: r.body.bytes, target_bytes: 1000 });
    assert.ok(r.body.bytes > 1000);
    const edge = Math.max(r.body.width, r.body.height);
    assert.ok(edge < 1600 && edge >= IMAGE_FIT.minEdge, `긴 변을 줄이되 최소값(${IMAGE_FIT.minEdge}) 아래로는 안 줄인다 (${edge})`);
    assert.ok(r.body.id && r.body.path, '기존 응답 필드는 그대로');
    const file = fs.readFileSync(path.join(mediaDir, r.body.path));
    assert.equal(file.length, r.body.bytes);
    assert.equal((await sharp(file).metadata()).exif, undefined);

    const c = await api('POST', `/api/admin/groups/${g.body.id}/cover`, { raw: src, headers: { 'content-type': 'image/jpeg' } });
    assert.equal(c.status, 200, JSON.stringify(c.body));
    assert.equal(c.body.size_warning?.target_bytes, 1000);
    assert.ok(c.body.size_warning.bytes > 1000);
    assert.ok(c.body.cover_path);
    const cover = fs.readFileSync(path.join(mediaDir, c.body.cover_path));
    assert.equal(cover.length, c.body.size_warning.bytes);

    targetOverride = null;
    const ok = await api('POST', `/api/admin/groups/${g.body.id}/cover`, { raw: src, headers: { 'content-type': 'image/jpeg' } });
    assert.equal(ok.status, 200, JSON.stringify(ok.body));
    assert.equal(ok.body.size_warning, undefined, '대표 사진도 목표 안이면 경고가 없다');
    assert.ok(fs.statSync(path.join(mediaDir, ok.body.cover_path)).size <= TARGET_BYTES);
  } finally {
    targetOverride = null;
  }
});

test('사진: 투명한 부분은 흰 바탕에 합성한다 (관리자 웹 브라우저 축소와 같게)', { skip: !sharp && 'sharp 없음' }, async () => {
  // 왼쪽 절반은 완전 투명(검정 0,0,0,0), 오른쪽 절반은 반투명 빨강(255,0,0, 알파 128)
  const w = 400; const h = 300;
  const px = Buffer.alloc(w * h * 4);
  for (let y = 0; y < h; y++) {
    for (let x = w / 2; x < w; x++) px.set([255, 0, 0, 128], (y * w + x) * 4);
  }
  const src = await sharp(px, { raw: { width: w, height: h, channels: 4 } }).png().toBuffer();
  const r = await api('POST', `/api/admin/spots/${spotIds['8']}/images`, { raw: src, headers: { 'content-type': 'image/png' } });
  assert.equal(r.status, 201, JSON.stringify(r.body));
  const { data, info } = await sharp(fs.readFileSync(path.join(mediaDir, r.body.path))).raw().toBuffer({ resolveWithObject: true });
  assert.equal(info.channels, 3, '알파 채널 없는 JPEG');
  const at = (x, y) => [...data.subarray((y * info.width + x) * 3, (y * info.width + x) * 3 + 3)];
  const near = (got, want, tol = 10) => got.every((v, i) => Math.abs(v - want[i]) <= tol);
  assert.ok(near(at(50, 150), [255, 255, 255]), `투명 → 흰색: ${at(50, 150)}`);
  assert.ok(near(at(350, 150), [255, 127, 127]), `반투명 빨강 → 흰 바탕에 합성한 분홍: ${at(350, 150)}`);
});

test('사진: 픽셀 한도를 넘는 사진은 400 "해상도가 너무 큽니다"', { skip: !sharp && 'sharp 없음' }, async () => {
  // 머리글만 20000×20000인 작은 PNG (픽셀을 실제로 풀지 않는다)
  const png = await headerOnlyPng(20000, 20000);
  assert.ok(20000 * 20000 > loadConfig({}).imageMaxInputPixels, '전제: 한도를 넘는다');
  const r = await api('POST', `/api/admin/spots/${spotIds['8']}/images`, { raw: png, headers: { 'content-type': 'image/png' } });
  assert.equal(r.status, 400);
  assert.match(r.body.error, /^해상도가 너무 큽니다 \(20000×20000\)/);
  const c = await api('POST', `/api/admin/groups/${groupId}/cover`, { raw: png, headers: { 'content-type': 'image/png' } });
  assert.equal(c.status, 400);
  assert.match(c.body.error, /^해상도가 너무 큽니다/);
});

test('사진: 한도 안이지만 깨진 사진(잘린 JPEG, 머리글이 실제보다 큰 PNG)은 400 "사진을 읽을 수 없습니다"', { skip: !sharp && 'sharp 없음' }, async () => {
  const jpeg = await sharp({ create: { width: 800, height: 600, channels: 3, background: '#3a6' } }).jpeg().toBuffer();
  const truncated = jpeg.subarray(0, Math.floor(jpeg.length / 2));
  const bigHeader = await headerOnlyPng(4000, 3000);
  const before = fs.readdirSync(path.join(mediaDir, 'spots', spotIds['8'])).length;
  for (const [name, buf, type] of [['잘린 JPEG', truncated, 'image/jpeg'], ['머리글이 큰 PNG', bigHeader, 'image/png']]) {
    const r = await api('POST', `/api/admin/spots/${spotIds['8']}/images`, { raw: buf, headers: { 'content-type': type } });
    assert.equal(r.status, 400, `${name}: ${JSON.stringify(r.body)}`);
    assert.equal(r.body.error, '사진을 읽을 수 없습니다', name);
    const c = await api('POST', `/api/admin/groups/${groupId}/cover`, { raw: buf, headers: { 'content-type': type } });
    assert.equal(c.status, 400, `${name} (대표 사진)`);
    assert.equal(c.body.error, '사진을 읽을 수 없습니다');
  }
  assert.equal(fs.readdirSync(path.join(mediaDir, 'spots', spotIds['8'])).length, before, '파일을 남기지 않는다');
});

test('URL로 풀리지 않는 경로(//[)는 400이고 서버는 계속 답한다', async () => {
  const r = await new Promise((resolve, reject) => {
    const req = http.request({ host: '127.0.0.1', port: new URL(base).port, method: 'GET', path: '//[' }, (res) => {
      let body = ''; res.on('data', (d) => { body += d; }); res.on('end', () => resolve({ status: res.statusCode, body }));
    });
    req.on('error', reject); req.end();
  });
  assert.equal(r.status, 400);
  assert.deepEqual(JSON.parse(r.body), { error: '잘못된 경로입니다' });
  assert.equal((await api('GET', '/api/version', { auth: false, admin: false })).status, 200);
});

test('사진 크기: 인코딩 횟수는 config.imageFit.maxAttempts를 넘지 않는다', { skip: !sharp && 'sharp 없음' }, async () => {
  const src = await noisyPhoto(1600, 1200, { seed: 5 });
  let encodes = 0;
  const counting = (...args) => { if (args[1]?.raw) encodes += 1; return sharp(...args); };
  const out = await fitJpeg(counting, src, { maxEdge: 1600, quality: 80, target: 1, fit: IMAGE_FIT });
  assert.ok(encodes <= IMAGE_FIT.maxAttempts, `${encodes} <= ${IMAGE_FIT.maxAttempts}`);
  assert.ok(out.data.length > 1, '못 맞춰도 가장 작은 결과를 돌려준다');
  encodes = 0;
  await fitJpeg(counting, src, { maxEdge: 1600, quality: 80, target: 1, fit: { ...IMAGE_FIT, maxAttempts: 2 } });
  assert.equal(encodes, 2);
});

test('코스 복제는 draft로 만들고 사진 파일을 함께 쓴다. 원본을 지워도 복제본 사진은 남는다', { skip: !sharp && 'sharp 없음' }, async () => {
  const dup = await api('POST', `/api/admin/groups/${groupId}/duplicate`, { body: {} });
  assert.equal(dup.status, 201);
  await app.idle();
  const copy = (await api('GET', `/api/admin/groups/${dup.body.id}`)).body;
  assert.equal(copy.status, 'draft');
  assert.match(copy.title, /복사본/);
  assert.equal(copy.spots.length, 6);
  const imgPath = copy.spots.find((s) => s.code === '9').images[0].path;

  const notInactive = await api('DELETE', `/api/admin/groups/${groupId}`, { body: { confirm: '예제 코스' } });
  assert.equal(notInactive.status, 400);
  await api('PATCH', `/api/admin/groups/${groupId}`, { body: { status: 'inactive' } });
  const wrongTitle = await api('DELETE', `/api/admin/groups/${groupId}`, { body: { confirm: '예제' } });
  assert.equal(wrongTitle.status, 400);
  const del = await api('DELETE', `/api/admin/groups/${groupId}`, { body: { confirm: '예제 코스' } });
  assert.equal(del.status, 200);
  assert.ok(fs.existsSync(path.join(mediaDir, imgPath)), '복제본이 쓰는 사진 파일은 남는다');

  const img = copy.spots.find((s) => s.code === '9').images[0];
  await api('DELETE', `/api/admin/images/${img.id}`);
  assert.ok(!fs.existsSync(path.join(mediaDir, imgPath)), '마지막으로 쓰던 행이 지워지면 파일도 지운다');
  assert.deepEqual((await bundle()).groups, []);
});

test('변경 이력에는 관리자 이메일이 남는다', async () => {
  const r = await api('GET', '/api/admin/changes?limit=5');
  assert.equal(r.status, 200);
  assert.ok(r.body.length > 0);
  assert.ok(r.body.every((c) => c.actor === 'husky@example.com'));
});

test('구글 링크 해석: 구글 호스트만 따라가고 좌표를 뽑는다', async () => {
  const ok = await api('POST', '/api/admin/resolve-link', { body: { url: 'https://maps.app.goo.gl/abc' } });
  assert.equal(ok.status, 200);
  assert.equal(ok.body.lat, 36.515313);
  assert.equal(ok.body.lng, 126.593953);
  const notGoogle = await api('POST', '/api/admin/resolve-link', { body: { url: 'http://127.0.0.1:5432/' } });
  assert.equal(notGoogle.status, 400);
  const evil = await api('POST', '/api/admin/resolve-link', { body: { url: 'https://maps.app.goo.gl/evil' } });
  assert.equal(evil.status, 200);
  assert.equal(evil.body.lat, undefined, '구글 밖으로 넘어가는 주소는 요청하지 않는다');
});

test('로그아웃하면 세션이 사라진다', async () => {
  assert.equal((await api('POST', '/api/admin/logout', { body: {} })).status, 200);
  assert.equal((await api('GET', '/api/admin/me')).status, 401);
});
