// API 서버 본체. db, config, 외부 서비스(길찾기, 링크 해석용 fetch, 사진 저장)를 주입받는다.
import { URL } from 'node:url';
import {
  HttpError, createRouter, readBody, readJson, sendJson, clientIp, mapDbError,
} from './http.mjs';
import {
  login, logout, currentAdmin, sessionCookie, clearCookie, createLoginLimiter,
} from './auth.mjs';
import { pick, uuid, uuidList, groupSchema, spotSchema, imageSchema } from './validate.mjs';
import { exitViolation, findExitViolations, presetEnterRadius } from './rules.mjs';
import { recomputeGroupRoutes, createRouteScheduler } from './services/routes.mjs';
import { resolveMapLink } from './services/links.mjs';

const ROUTE_FIELDS = ['status', 'lat', 'lng', 'cluster_key'];
const SEMVER_RE = /^\d+\.\d+\.\d+$/;
const REPLY = Symbol('reply');
const EXIT_CONSTRAINT = 'exit_gt_enter';
const MAX_LISTED_SPOTS = 10;
// 상태 코드나 헤더를 정해서 답할 때만 쓴다. 그 밖에는 값을 그대로 돌려주면 200 JSON이 된다
const reply = ({ status, body, headers }) => ({ [REPLY]: true, status, body, headers });

// 사진을 목표 크기(rules.json admin_warnings.upload_target_kb) 안으로 못 맞췄으면 성공 응답에 size_warning을 더한다
// (contracts/api.md '사진 크기 맞추기'). 목표 안이면 기존 응답 그대로
const withSizeWarning = (row, saved) => (saved.sizeWarning ? { ...row, size_warning: saved.sizeWarning } : row);

// rules: contracts/rules.json을 loadRules로 읽은 값 (server.mjs가 시작할 때 읽는다)
export function createApp({ db, config, rules, directions, media, fetchImpl = fetch, log = console.error }) {
  if (!rules) throw new Error('createApp: rules(contracts/rules.json)가 필요합니다');
  const groupFields = groupSchema(rules);
  const spotFields = spotSchema(rules);
  const router = createRouter();
  const limiter = createLoginLimiter({ maxFailures: config.loginMaxFailures, windowMin: config.loginWindowMin });
  const routes = createRouteScheduler({ db, directions, debounceMs: config.routeDebounceMs, log });

  // 관리자 작업은 한 트랜잭션으로, 변경 이력에 남을 관리자 이메일을 실어 둔다
  const asAdmin = (admin, fn) => db.tx(async (q) => {
    await q.query(`select set_config('app.actor', $1, true)`, [admin.email]);
    return fn(q);
  });

  const admin = (handler) => async (ctx) => {
    if (ctx.req.method !== 'GET' && ctx.req.headers['x-gps-admin'] !== '1') {
      throw new HttpError(403, '관리자 요청 헤더(X-GPS-Admin)가 없습니다');
    }
    const who = await currentAdmin(db, ctx.req);
    if (!who) throw new HttpError(401, '로그인이 필요합니다');
    return handler({ ...ctx, admin: who });
  };

  // ---- 공개 (앱) -------------------------------------------------------------

  router.get('/api/health', async () => ({ ok: true }));

  router.get('/api/version', async () => (await db.query('select api_version() as v')).rows[0].v);

  router.get('/api/bundle', async ({ req }) => {
    const bundle = (await db.query('select api_bundle() as b')).rows[0].b;
    const etag = `"v${bundle.version}"`;
    if (req.headers['if-none-match'] === etag) return reply({ status: 304, body: undefined, headers: { ETag: etag } });
    return reply({ status: 200, body: bundle, headers: { ETag: etag, 'Cache-Control': 'no-cache' } });
  });

  // ---- 로그인 ----------------------------------------------------------------

  router.post('/api/admin/login', async ({ req }) => {
    if (req.headers['x-gps-admin'] !== '1') throw new HttpError(403, '관리자 요청 헤더(X-GPS-Admin)가 없습니다');
    const ip = clientIp(req, config.trustProxy);
    limiter.check(ip);
    const body = await readJson(req);
    const result = await login(db, body.email, body.password, config.sessionTtlDays);
    if (!result) { limiter.fail(ip); throw new HttpError(401, '이메일 또는 비밀번호가 맞지 않습니다'); }
    limiter.reset(ip);
    return reply({
      status: 200,
      body: { email: result.admin.email },
      headers: { 'Set-Cookie': sessionCookie(result.token, { ttlDays: config.sessionTtlDays, secure: config.cookieSecure }) },
    });
  });

  router.post('/api/admin/logout', admin(async ({ req }) => {
    await logout(db, req);
    return reply({ status: 200, body: { ok: true }, headers: { 'Set-Cookie': clearCookie({ secure: config.cookieSecure }) } });
  }));

  router.get('/api/admin/me', admin(async ({ admin: a }) => ({ email: a.email })));

  // ---- 코스 ------------------------------------------------------------------

  router.get('/api/admin/groups', admin(async () => (await db.query(
    `select g.*, count(s.id) filter (where s.status = 'active')::int as active_spots, count(s.id)::int as total_spots
       from groups g left join spots s on s.group_id = g.id
      group by g.id order by g.sort_order, g.created_at`)).rows));

  router.post('/api/admin/groups', admin(async ({ req, admin: a }) => {
    const data = pick(await readJson(req), groupFields, { required: ['title'] });
    delete data.status; // 새 코스는 항상 draft
    const row = await asAdmin(a, async (q) => (await q.query(
      `insert into groups (title, summary, body, road_profile, sort_order)
       values ($1, coalesce($2, ''), coalesce($3, ''), coalesce($4, $5),
               (select coalesce(max(sort_order), 0) + 1 from groups))
       returning *`, [data.title, data.summary, data.body, data.road_profile, rules.default_road_profile])).rows[0]);
    return reply({ status: 201, body: row });
  }));

  router.put('/api/admin/groups/order', admin(async ({ req, admin: a }) => {
    const ids = uuidList((await readJson(req)).ids);
    await asAdmin(a, (q) => q.query('select set_group_order($1::uuid[])', [ids]));
    return { ok: true };
  }));

  router.get('/api/admin/groups/:id', admin(async ({ params }) => {
    const id = uuid(params.id, '코스');
    const group = (await db.query('select * from groups where id = $1', [id])).rows[0];
    if (!group) throw new HttpError(404, '코스를 찾을 수 없습니다');
    const spots = (await db.query(
      `select s.*, coalesce((select json_agg(i order by i.sort_order, i.created_at)
                               from spot_images i where i.spot_id = s.id), '[]') as images
         from spots s where s.group_id = $1 order by s.sort_order`, [id])).rows;
    const legs = (await db.query(
      `select from_spot, to_spot, distance_m, duration_s, status, computed_at, path
         from route_legs where group_id = $1`, [id])).rows;
    return { ...group, spots, route_legs: legs };
  }));

  router.patch('/api/admin/groups/:id', admin(async ({ req, params, admin: a }) => {
    const id = uuid(params.id, '코스');
    const data = pick(await readJson(req), groupFields);
    if (Object.keys(data).length === 0) throw new HttpError(400, '바꿀 값이 없습니다');
    const row = await asAdmin(a, async (q) => {
      if (data.road_profile !== undefined) {
        // 코스 행을 잠가, 검사와 저장 사이에 지점이 새로 생기거나 반경이 바뀌지 않게 한다
        const cur = (await q.query('select road_profile from groups where id = $1 for update', [id])).rows[0];
        if (!cur) throw new HttpError(404, '코스를 찾을 수 없습니다');
        if (data.road_profile !== cur.road_profile) {
          const spots = (await q.query(
            'select id, code, enter_radius, exit_radius from spots where group_id = $1 order by sort_order', [id])).rows;
          checkRoadProfileChange(spots, data.road_profile);
        }
      }
      return updateRow(q, 'groups', id, data);
    });
    if (data.status === 'active') routes.schedule(id);
    return row;
  }));

  router.delete('/api/admin/groups/:id', admin(async ({ req, params, admin: a }) => {
    const id = uuid(params.id, '코스');
    const { confirm } = await readJson(req);
    const paths = await asAdmin(a, async (q) => (await q.query('select delete_group($1, $2) as p', [id, confirm ?? null])).rows[0].p);
    await media.remove(paths);
    return { ok: true };
  }));

  router.post('/api/admin/groups/:id/duplicate', admin(async ({ params, admin: a }) => {
    const id = uuid(params.id, '코스');
    const newId = await asAdmin(a, async (q) => (await q.query('select duplicate_group($1) as id', [id])).rows[0].id);
    routes.schedule(newId);
    return reply({ status: 201, body: { id: newId } });
  }));

  router.put('/api/admin/groups/:id/order', admin(async ({ req, params, admin: a }) => {
    const id = uuid(params.id, '코스');
    const ids = uuidList((await readJson(req)).ids);
    await asAdmin(a, (q) => q.query('select set_spot_order($1, $2::uuid[])', [id, ids]));
    routes.schedule(id);
    return { ok: true };
  }));

  router.post('/api/admin/groups/:id/routes/recompute', admin(async ({ params }) => {
    const id = uuid(params.id, '코스');
    const exists = (await db.query('select 1 from groups where id = $1', [id])).rows.length;
    if (!exists) throw new HttpError(404, '코스를 찾을 수 없습니다');
    return recomputeGroupRoutes(db, id, directions, { force: true, log });
  }));

  router.post('/api/admin/groups/:id/cover', admin(async ({ req, params, admin: a }) => {
    const id = uuid(params.id, '코스');
    const old = (await db.query('select cover_path from groups where id = $1', [id])).rows[0];
    if (!old) throw new HttpError(404, '코스를 찾을 수 없습니다');
    const saved = await media.saveImage(await readImage(req), `groups/${id}`);
    const row = await asAdmin(a, (q) => updateRow(q, 'groups', id, { cover_path: saved.path }));
    await removeIfUnused([old.cover_path]);
    return withSizeWarning(row, saved);
  }));

  // ---- 지점 ------------------------------------------------------------------

  router.post('/api/admin/groups/:id/spots', admin(async ({ req, params, admin: a }) => {
    const groupId = uuid(params.id, '코스');
    const data = pick(await readJson(req), spotFields, { required: ['code', 'name', 'lat', 'lng'] });
    delete data.status; // 새 지점은 항상 draft
    const row = await asAdmin(a, async (q) => {
      // 코스 행을 잠가 도로 유형 변경(PATCH groups)과 겹치지 않게 한다
      const g = (await q.query('select road_profile from groups where id = $1 for update', [groupId])).rows[0];
      if (!g) throw new HttpError(404, '코스를 찾을 수 없습니다');
      checkSpotExit({ enter_radius: data.enter_radius ?? null, exit_radius: data.exit_radius ?? null }, g.road_profile);
      return (await q.query(
        `insert into spots (group_id, sort_order, code, name, summary, body, lat, lng, enter_radius, exit_radius, cluster_key)
         values ($1, (select coalesce(max(sort_order), 0) + 1 from spots where group_id = $1),
                 $2, $3, coalesce($4, ''), coalesce($5, ''), $6, $7, $8, $9, $10)
         returning *`,
        [groupId, data.code, data.name, data.summary, data.body, data.lat, data.lng,
          data.enter_radius ?? null, data.exit_radius ?? null, data.cluster_key ?? null])).rows[0];
    });
    return reply({ status: 201, body: row });
  }));

  router.get('/api/admin/spots/:id', admin(async ({ params }) => {
    const id = uuid(params.id, '지점');
    const row = (await db.query(
      `select s.*, coalesce((select json_agg(i order by i.sort_order, i.created_at)
                               from spot_images i where i.spot_id = s.id), '[]') as images
         from spots s where s.id = $1`, [id])).rows[0];
    if (!row) throw new HttpError(404, '지점을 찾을 수 없습니다');
    return row;
  }));

  router.patch('/api/admin/spots/:id', admin(async ({ req, params, admin: a }) => {
    const id = uuid(params.id, '지점');
    const data = pick(await readJson(req), spotFields);
    if (Object.keys(data).length === 0) throw new HttpError(400, '바꿀 값이 없습니다');
    const row = await asAdmin(a, async (q) => {
      // 코스 행(과 지점 행)을 잠가 도로 유형 변경과 겹치지 않게 하고, 저장될 값으로 검사한다
      const cur = (await q.query(
        `select s.enter_radius, s.exit_radius, g.road_profile
           from spots s join groups g on g.id = s.group_id
          where s.id = $1 for update of g, s`, [id])).rows[0];
      if (!cur) throw new HttpError(404, '지점을 찾을 수 없습니다');
      checkSpotExit({
        enter_radius: data.enter_radius !== undefined ? data.enter_radius : cur.enter_radius,
        exit_radius: data.exit_radius !== undefined ? data.exit_radius : cur.exit_radius,
      }, cur.road_profile);
      return updateRow(q, 'spots', id, data);
    });
    if (ROUTE_FIELDS.some((f) => f in data)) routes.schedule(row.group_id);
    return row;
  }));

  router.delete('/api/admin/spots/:id', admin(async ({ req, params, admin: a }) => {
    const id = uuid(params.id, '지점');
    const { confirm } = await readJson(req);
    const paths = await asAdmin(a, async (q) => (await q.query('select delete_spot($1, $2) as p', [id, confirm ?? null])).rows[0].p);
    await media.remove(paths);
    return { ok: true };
  }));

  router.post('/api/admin/spots/:id/images', admin(async ({ req, params, url, admin: a }) => {
    const id = uuid(params.id, '지점');
    const caption = (url.searchParams.get('caption') || '').slice(0, 200);
    const exists = (await db.query('select 1 from spots where id = $1', [id])).rows.length;
    if (!exists) throw new HttpError(404, '지점을 찾을 수 없습니다');
    const saved = await media.saveImage(await readImage(req), `spots/${id}`);
    try {
      const row = await asAdmin(a, async (q) => (await q.query(
        `insert into spot_images (spot_id, path, caption, width, height, bytes, sort_order)
         values ($1, $2, $3, $4, $5, $6, (select coalesce(max(sort_order), 0) + 1 from spot_images where spot_id = $1))
         returning *`, [id, saved.path, caption, saved.width, saved.height, saved.bytes])).rows[0]);
      return reply({ status: 201, body: withSizeWarning(row, saved) });
    } catch (e) {
      await media.remove([saved.path]);
      throw e;
    }
  }));

  router.patch('/api/admin/images/:id', admin(async ({ req, params, admin: a }) => {
    const id = uuid(params.id, '사진');
    const data = pick(await readJson(req), imageSchema);
    return asAdmin(a, (q) => updateRow(q, 'spot_images', id, data));
  }));

  router.delete('/api/admin/images/:id', admin(async ({ params, admin: a }) => {
    const id = uuid(params.id, '사진');
    const row = await asAdmin(a, async (q) => (await q.query('delete from spot_images where id = $1 returning path', [id])).rows[0]);
    if (!row) throw new HttpError(404, '사진을 찾을 수 없습니다');
    await removeIfUnused([row.path]);
    return { ok: true };
  }));

  // ---- 기타 ------------------------------------------------------------------

  router.post('/api/admin/resolve-link', admin(async ({ req }) => {
    const { url } = await readJson(req);
    try {
      return await resolveMapLink(url, { fetchImpl });
    } catch (e) {
      if (e.status === 400) throw new HttpError(400, e.message);
      throw new HttpError(502, '링크를 따라가지 못했습니다. 지도에서 직접 찍어 주세요');
    }
  }));

  router.get('/api/admin/changes', admin(async ({ url }) => {
    const limit = Math.min(Math.max(parseInt(url.searchParams.get('limit') || '50', 10) || 50, 1), 200);
    const groupId = url.searchParams.get('group_id');
    if (groupId) uuid(groupId, '코스');
    return (await db.query(
      `select * from spot_changes where ($1::uuid is null or group_id = $1) order by id desc limit $2`,
      [groupId || null, limit])).rows;
  }));

  router.get('/api/admin/settings', admin(async () => {
    const rows = (await db.query('select key, value from app_settings')).rows;
    return Object.fromEntries(rows.map((r) => [r.key, r.value]));
  }));

  router.put('/api/admin/settings', admin(async ({ req }) => {
    const body = await readJson(req);
    if (typeof body.min_app_version !== 'string' || !SEMVER_RE.test(body.min_app_version)) {
      throw new HttpError(400, 'min_app_version: 1.2.3 형식이어야 합니다');
    }
    await db.query(`update app_settings set value = $1 where key = 'min_app_version'`, [body.min_app_version]);
    return { min_app_version: body.min_app_version };
  }));

  // ---- 이탈 반경 검사 (contracts/api.md '서버가 하는 일') -------------------------

  const profileLabel = (p) => rules.road_profiles[p]?.label ?? p;

  // 지점 저장: 실효 이탈 반경이 실효 진입 반경보다 커야 한다
  function checkSpotExit(spot, roadProfile) {
    const bad = exitViolation(rules, spot, roadProfile);
    if (!bad) return;
    const from = spot.enter_radius == null ? `: 코스 도로 유형 '${profileLabel(roadProfile)}' 기본값` : '';
    throw new HttpError(400,
      `이탈 반경은 진입 반경보다 커야 합니다 (이탈 ${bad.exit_radius}m, 진입 ${bad.enter_radius}m${from})`,
      { field: 'exit_radius', constraint: EXIT_CONSTRAINT });
  }

  // 코스 도로 유형 변경: 새 프리셋 기준으로 위반하는 지점이 있으면 막는다
  function checkRoadProfileChange(spots, roadProfile) {
    const bad = findExitViolations(rules, spots, roadProfile);
    if (bad.length === 0) return;
    const preset = presetEnterRadius(rules, roadProfile);
    const listed = bad.slice(0, MAX_LISTED_SPOTS).map((s) => `${s.code}(이탈 ${s.exit_radius}m)`).join(', ');
    const more = bad.length > MAX_LISTED_SPOTS ? ` 외 ${bad.length - MAX_LISTED_SPOTS}곳` : '';
    throw new HttpError(400,
      `도로 유형 '${profileLabel(roadProfile)}'(기본 진입 ${preset}m)에서는 이탈 반경이 진입 반경보다 크지 않은 지점이 생깁니다: ${listed}${more}. `
      + `이 지점들의 이탈 반경을 ${preset}m보다 크게 고치거나 비운 뒤 다시 바꿔 주세요`,
      { field: 'road_profile', constraint: EXIT_CONSTRAINT, spots: bad });
  }

  // ---- 공통 ------------------------------------------------------------------

  async function readImage(req) {
    const type = req.headers['content-type'] || '';
    if (!type.startsWith('image/')) throw new HttpError(415, '사진은 image/* 형식으로 보내야 합니다');
    const buf = await readBody(req, config.maxUploadMb * 1024 * 1024);
    if (buf.length === 0) throw new HttpError(400, '사진 파일이 비어 있습니다');
    return buf;
  }

  async function removeIfUnused(paths) {
    const unused = (await db.query('select unreferenced_paths($1::text[]) as p', [paths.filter(Boolean)])).rows[0].p;
    await media.remove(unused);
  }

  async function handle(req, res) {
    let url;
    try {
      // '//[' 같은 경로는 URL로 풀리지 않는다. try 안에서 400으로 답한다 (처리되지 않은 rejection이 되지 않게)
      try { url = new URL(req.url, 'http://local'); } catch { throw new HttpError(400, '잘못된 경로입니다'); }
      const found = router.match(req.method, url.pathname);
      if (!found) throw new HttpError(404, '없는 경로입니다');
      if (found.methodNotAllowed) throw new HttpError(405, '허용하지 않는 메서드입니다');
      const out = await found.handler({ req, res, url, params: found.params });
      if (out && out[REPLY]) {
        sendJson(res, out.status, out.body, out.headers);
      } else {
        sendJson(res, 200, out);
      }
    } catch (e) {
      if (e?.status && e.message && !(e instanceof HttpError)) e = new HttpError(e.status, e.message);
      const mapped = mapDbError(e);
      if (mapped) {
        sendJson(res, mapped.status, { error: mapped.message, ...mapped.extra });
      } else {
        log(`[${req.method} ${url?.pathname ?? req.url}] ${e?.stack || e}`);
        sendJson(res, 500, { error: '서버 오류가 났습니다' });
      }
    }
  }

  handle.idle = () => routes.idle();
  return handle;
}

// 허용된 필드만 들어온다 (validate.pick). 표 이름과 필드 이름은 코드에 고정된 값이다.
async function updateRow(q, table, id, data) {
  const keys = Object.keys(data);
  if (keys.length === 0) throw new HttpError(400, '바꿀 값이 없습니다');
  const sets = keys.map((k, i) => `${k} = $${i + 2}`).join(', ');
  const row = (await q.query(`update ${table} set ${sets} where id = $1 returning *`, [id, ...keys.map((k) => data[k])])).rows[0];
  if (!row) throw new HttpError(404, '대상을 찾을 수 없습니다');
  return row;
}
