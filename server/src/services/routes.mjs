// 코스의 구간별 자동차 경로를 계산해 route_legs에 저장한다.
// 묶음(cluster_key가 같은 연속 지점)은 한 구간: 들어갈 때는 첫 지점, 나올 때는 마지막 지점 좌표.
import { haversine, simplifyPath } from '../geo.mjs';

export function buildLegs(spots) {
  const nodes = [];
  for (const s of spots) {
    const last = nodes[nodes.length - 1];
    if (last && s.cluster_key && last.cluster_key === s.cluster_key) {
      last.lastId = s.id; last.exit = { lat: s.lat, lng: s.lng };
    } else {
      nodes.push({ cluster_key: s.cluster_key, firstId: s.id, lastId: s.id,
        enter: { lat: s.lat, lng: s.lng }, exit: { lat: s.lat, lng: s.lng } });
    }
  }
  const legs = [];
  for (let i = 0; i + 1 < nodes.length; i++) {
    legs.push({ from_spot: nodes[i].lastId, to_spot: nodes[i + 1].firstId, from: nodes[i].exit, to: nodes[i + 1].enter });
  }
  return legs;
}

const sameCoords = (row, leg) => row.from_lat === leg.from.lat && row.from_lng === leg.from.lng
  && row.to_lat === leg.to.lat && row.to_lng === leg.to.lng;

export async function recomputeGroupRoutes(db, groupId, directions, { force = false, log = () => {} } = {}) {
  const spots = (await db.query(
    `select id, lat, lng, cluster_key from spots where group_id = $1 and status = 'active' order by sort_order`,
    [groupId])).rows;
  const legs = buildLegs(spots);
  const existing = new Map((await db.query('select * from route_legs where group_id = $1', [groupId])).rows
    .map((r) => [`${r.from_spot}>${r.to_spot}`, r]));
  const summary = { computed: 0, skipped: 0, needs_check: 0, removed: 0 };

  for (const leg of legs) {
    const key = `${leg.from_spot}>${leg.to_spot}`;
    const row = existing.get(key);
    existing.delete(key);
    if (!force && row && row.status === 'ok' && sameCoords(row, leg)) { summary.skipped++; continue; }

    let result = null;
    for (let attempt = 0; attempt < 2 && !result; attempt++) {
      try { result = await directions(leg.from, leg.to); } catch (e) { log(`경로 계산 실패 (${attempt + 1}회): ${e.message}`); }
    }
    const straight = haversine(leg.from, leg.to);
    const status = !result || result.distance_m > straight * 3 ? 'needs_check' : 'ok';
    if (status === 'needs_check') summary.needs_check++;
    await db.query(
      `insert into route_legs (group_id, from_spot, to_spot, from_lat, from_lng, to_lat, to_lng,
                               path, distance_m, duration_s, status, computed_at)
       values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, now())
       on conflict (from_spot, to_spot) do update set
         group_id = excluded.group_id, from_lat = excluded.from_lat, from_lng = excluded.from_lng,
         to_lat = excluded.to_lat, to_lng = excluded.to_lng, path = excluded.path,
         distance_m = excluded.distance_m, duration_s = excluded.duration_s,
         status = excluded.status, computed_at = now()`,
      [groupId, leg.from_spot, leg.to_spot, leg.from.lat, leg.from.lng, leg.to.lat, leg.to.lng,
        JSON.stringify(result ? simplifyPath(result.path) : []), result?.distance_m ?? null,
        result?.duration_s ?? null, status]);
    summary.computed++;
  }
  for (const row of existing.values()) {
    await db.query('delete from route_legs where from_spot = $1 and to_spot = $2', [row.from_spot, row.to_spot]);
    summary.removed++;
  }
  return summary;
}

// 저장 직후 백그라운드에서 돌린다. 같은 코스 요청이 몰리면 마지막 것만 실행한다.
export function createRouteScheduler({ db, directions, debounceMs, log = console.error }) {
  const timers = new Map();
  const running = new Set();
  return {
    schedule(groupId) {
      clearTimeout(timers.get(groupId)?.timer);
      let resolveDone;
      const done = new Promise((r) => { resolveDone = r; });
      const timer = setTimeout(async () => {
        timers.delete(groupId);
        const job = recomputeGroupRoutes(db, groupId, directions, { log })
          .catch((e) => log(`경로 계산 작업 실패: ${e.message}`));
        running.add(job);
        await job;
        running.delete(job);
        resolveDone();
      }, debounceMs);
      timers.set(groupId, { timer, done });
      return done;
    },
    async idle() {
      await Promise.all([...timers.values()].map((t) => t.done));
      await Promise.all(running);
    },
  };
}
