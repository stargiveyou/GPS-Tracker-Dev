// 판정 시나리오 초안 만들기: docs/scenarios/draft/<이름>.csv 와 <이름>.expected.md
//
// 기대 결과는 앱 판정 코드(app/lib/judge)를 쓰지 않고, 예제 코스 좌표와 contracts/rules.json만으로 따로 계산한다.
// 판정 코드의 출력을 베끼면 코드가 스스로를 채점하게 되기 때문이다. 위치 필터는 흉내 내지 않고 시각에 여유를 둔다.
// 초안은 Husky가 확인해 docs/scenarios/ 로 옮겨야 정답이 된다. 이 스크립트는 draft/ 에만 쓴다.
//
// 사용: node tools/make-scenario-drafts.mjs
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const out = join(root, 'docs/scenarios/draft');
const rules = JSON.parse(readFileSync(join(root, 'contracts/rules.json'), 'utf8'));
const course = JSON.parse(readFileSync(join(root, 'app/test/fixtures/hongseong_bundle.json'), 'utf8')).groups[0];
const profile = rules.road_profiles[course.road_profile];

const R = 6371000;
const rad = (d) => (d * Math.PI) / 180;
const dist = (a, b) => {
  const h = Math.sin(rad(b.lat - a.lat) / 2) ** 2 +
    Math.cos(rad(a.lat)) * Math.cos(rad(b.lat)) * Math.sin(rad(b.lng - a.lng) / 2) ** 2;
  return 2 * R * Math.asin(Math.sqrt(h));
};
const o = course.spots.find((s) => s.code === '9'); // 평면 원점 = 지점 9 (동쪽 x, 북쪽 y, m)
const mLat = rad(1) * R;
const mLng = mLat * Math.cos(rad(o.lat));
const xy = (code) => {
  const s = course.spots.find((v) => v.code === code);
  return [(s.lng - o.lng) * mLng, (s.lat - o.lat) * mLat];
};
const kmh = (v) => v / 3.6;

/** 1초마다 위치를 내는 경로. */
class Path {
  constructor(x, y) { this.at = [x, y]; this.t = 0; this.rows = []; this.emit(x, y, 0, null); }
  emit(x, y, speed, heading) {
    this.rows.push({ t: this.t, lat: +(o.lat + y / mLat).toFixed(6), lng: +(o.lng + x / mLng).toFixed(6),
      acc: 5, speed: +speed.toFixed(2), heading: heading == null ? null : +heading.toFixed(1) });
    this.t++;
  }
  /** (x, y)까지 speed로 간다. 1초 간격을 지키려고 끝점은 가장 가까운 걸음 수로 맞춘다. */
  to([x, y], speed) {
    const [x0, y0] = this.at;
    const n = Math.max(1, Math.round(Math.hypot(x - x0, y - y0) / speed));
    const v = Math.hypot(x - x0, y - y0) / n;
    const h = ((Math.atan2(x - x0, y - y0) * 180) / Math.PI + 360) % 360;
    for (let i = 1; i <= n; i++) this.emit(x0 + ((x - x0) * i) / n, y0 + ((y - y0) * i) / n, v, h);
    this.at = [x, y];
    return this;
  }
  stay(sec, jitter = () => 0) {
    const [x, y] = this.at;
    for (let i = 0; i < sec; i++) this.emit(x + jitter(i), y, 0, null);
    return this;
  }
  /** t가 from 초과 to 미만인 위치를 지운다 (신호 끊김). */
  cut(from, to) { this.rows = this.rows.filter((r) => r.t <= from || r.t >= to); return this; }
}

/** rules.md 규칙을 원래 위치에 그대로 적용한 표시 목록 (필터 없음). 첫 목적지는 순서상 첫 지점. */
function derive(rows) {
  const zones = [];
  for (const s of [...course.spots].sort((a, b) => a.sort_order - b.sort_order)) {
    const z = s.cluster_key && zones.find((v) => v.key === s.cluster_key);
    if (z) z.spots.push(s); else zones.push({ key: s.cluster_key, spots: [s], n: 0, inside: false, last: null });
  }
  const order = zones.flatMap((z) => z.spots.map((s) => ({ s, z }))).sort((a, b) => a.s.sort_order - b.s.sort_order);
  const shows = [], dests = [];
  let dest = order[0], prev = null, skip = 0;
  for (const p of rows) {
    if (prev != null && p.t - prev > rules.signal_gap_s) skip = rules.signal_gap_skip_count;
    prev = p.t;
    if (skip > 0) { skip--; continue; }
    if (p.acc > profile.accuracy_cut_m) continue;
    for (const z of zones) {
      const m = z.spots.map((s) => {
        const enter = Math.max(s.enter_radius ?? profile.enter_radius_m, p.speed * profile.speed_factor_s);
        return { s, d: dist(p, s), enter, exit: Math.max(s.exit_radius ?? enter * rules.exit_radius_ratio, enter) };
      }).sort((a, b) => a.d - b.d);
      if (z.inside) { if (m.every((v) => v.d > v.exit)) { z.inside = false; z.n = 0; } continue; }
      z.n = m.some((v) => v.d < v.enter) ? z.n + 1 : 0;
      if (z.n < rules.enter_confirm_count) continue;
      z.inside = true;
      if (z.last != null && p.t - z.last < rules.renotify_wait_s) continue;
      z.last = p.t;
      shows.push({ t: p.t, codes: m.map((v) => v.s.code).join('·'), d: m[0].d,
        kind: p.speed * 3.6 >= rules.driving_speed_kmh ? '헤드업' : '토스트' });
      if (dest && dest.z === z) {
        const from = dest;
        dest = order.slice(order.indexOf(from) + 1).find((v) => v.z !== z && v.z.last == null) ?? null;
        dests.push(`${from.s.code} → ${dest ? dest.s.code : '없음'}`);
      }
    }
  }
  return { shows, dests };
}

const V30 = kmh(30), V60 = kmh(60);
const add = ([x, y], dx, dy) => [x + dx, y + dy];

const straight = () => new Path(-400, 0).to(xy('9'), V30).to(xy('8'), V30).to(add(xy('8'), 60, 0), V30);

const scenarios = [
  {
    name: '01-in-order',
    what: '30km/h로 9 → 8 → 7 → 6-1 → 6-2·5 → 4 순서대로 간다. 순서 밖 지점을 스치지 않게 9 → 8은 남쪽으로 돌아간다 (직선으로 가면 6-1을 21m로 지난다. 그 경우는 02).',
    path: () => new Path(-400, 0).to(xy('9'), V30).to([250, -250], V30).to([850, -250], V30).to(xy('8'), V30)
      .to([700, 250], V30).to(xy('7'), V30).to(xy('6-1'), V30).to([600, 500], V30).to(xy('6-2'), V30).to(xy('5'), V30)
      .to(xy('4'), V30),
    never: ['같은 지점 두 번 표시', '6-2와 5를 따로 표시', '목적지가 순서를 건너뜀 (6-2·5는 한 지점처럼 넘긴다)'],
  },
  {
    name: '02-out-of-order',
    what: '30km/h로 9에서 8까지 직선으로 간다. 가는 길에 6-1을 21m로 스친다. 7은 140m쯤 떨어져 지나므로 뜨지 않는다.',
    path: straight,
    never: ['6-1을 표시할 때 목적지가 바뀜 (8 그대로여야 한다)', '7 표시', '같은 지점 두 번 표시'],
  },
  {
    name: '03-cluster',
    what: '30km/h로 남쪽에서 6-2와 5(25m 간격)에 다가가 5에서 30초 서고, 북쪽으로 300m 나갔다가 같은 길로 돌아온다. 돌아올 때는 재알림 대기 10분 안이다.',
    path: () => new Path(80, 800).to(xy('6-2'), V30).to(xy('5'), V30).stay(30).to(add(xy('5'), 0, 300), V30)
      .to(xy('5'), V30).to([80, 800], V30),
    never: ['6-2와 5를 따로 표시', '돌아올 때 다시 표시', '목적지 변경 (목적지는 9 그대로)'],
  },
  {
    name: '04-boundary-wait',
    what: '서쪽에서 9로 가다 130m 앞(진입 반경 120m 밖)에서 20초 서고, 5km/h로 118m까지 움직인 뒤 11분 서 있는다 (신호 대기·정체. 재알림 대기 10분보다 길게). 서 있는 동안 GPS 오차가 30초 주기로 천천히 흘러 위치가 106~130m 사이로 경계를 여러 번 넘나든다. 이탈 반경 180m 밖으로는 나가지 않는다. 그 뒤 30km/h로 9를 지나 200m 더 간다.',
    path: () => new Path(-400, 0).to([-130, 0], V30).stay(20, (i) => 3 * Math.sin(i * 1.3)).to([-118, 0], kmh(5))
      .stay(660, (i) => 12 * Math.sin((2 * Math.PI * i) / 30)).to(xy('9'), V30).to([200, 0], V30),
    never: ['130m 앞에 서 있는 동안 표시', '흔들림 때문에 다시 표시 (10분이 지난 뒤에도)', '출발한 뒤 다시 표시'],
  },
  {
    name: '05-driving-60',
    what: '60km/h로 동쪽으로 달리며 9, 6-1, 8 옆을 34~65m로 지난다. 진입 반경은 속도 × 8초 = 133m로 늘어난다.',
    path: () => new Path(-633, -40).to([1100, -40], V60),
    distance: { 9: [105, 134] },
    never: ['토스트+설명 페이지 (자동 열림)', '9를 105m보다 가까이에서야 표시 (반경이 속도로 늘지 않은 것)', '7 표시', '같은 지점 두 번 표시'],
  },
  {
    name: '06-signal-gap',
    what: '30km/h로 9에 다가가다 11초 동안 위치가 없다. 돌아온 위치 2개는 9의 반경 안이지만 판정에서 빠지고, 그다음 2개로 진입을 확정한다. 표시한 뒤 반경 안에서 한 번 더 8초 끊긴다.',
    path: () => new Path(-400, 0).to(xy('9'), V30).to([250, 0], V30).cut(24, 35).cut(43, 51),
    slack: [0, 0],
    never: ['돌아온 첫 위치부터 세 번째 위치까지에서 표시 (t 35~37초)', '두 번째 끊김 뒤 다시 표시'],
  },
  {
    name: '07-course-off',
    what: '02와 같은 길을 가지만 코스를 켜지 않았다.',
    path: straight,
    off: true,
    never: ['표시, 목적지 변경 등 모든 이벤트'],
  },
];

// 에뮬레이터에서 재생할 GPX. 06은 빈 구간을 재생기가 채울 수 있어, 07은 02와 같은 길이라 만들지 않는다.
const gpxNames = ['01', '02', '03', '04', '05'];
const gpx = (name, rows) => ['<?xml version="1.0" encoding="UTF-8"?>',
  '<gpx version="1.1" creator="make-scenario-drafts" xmlns="http://www.topografix.com/GPX/1/1">',
  `<trk><name>${name}</name><trkseg>`,
  ...rows.map((r) => `<trkpt lat="${r.lat.toFixed(6)}" lon="${r.lng.toFixed(6)}"><ele>0</ele><time>${
    new Date(Date.UTC(2026, 0, 1) + r.t * 1000).toISOString().replace('.000', '')}</time></trkpt>`),
  '</trkseg></trk>', '</gpx>', ''].join('\n');

mkdirSync(join(out, 'gpx'), { recursive: true });
for (const s of scenarios) {
  const { rows } = s.path();
  const { shows, dests } = s.off ? { shows: [], dests: [] } : derive(rows);
  const [before, after] = s.slack ?? [1, 2]; // 위치 필터 때문에 생기는 차이의 여유(초)
  const lines = [
    ...shows.map((v) => {
      const r = s.distance?.[v.codes];
      return `표시 | ${v.t - before}~${v.t + after} | ${v.codes} | ${v.kind}${r ? ` | ${r[0]}~${r[1]}m` : ''}`;
    }),
    ...dests.map((d) => `목적지 | ${d}`),
  ];
  const human = shows.map((v) => {
    const when = before + after === 0 ? `t ${v.t}초` : `t ${v.t - before}~${v.t + after}초 사이`;
    const kind = v.kind === '헤드업' ? '헤드업(주행 중), 페이지 자동 열림 없음' : '토스트+설명 페이지(10km/h 미만)';
    return `  - ${when}: 지점 ${v.codes} 표시 한 번, 종류 ${kind}`;
  });
  const csv = ['# 초안 (Husky 확인 전). tools/make-scenario-drafts.mjs가 만든 합성 경로', 't,lat,lng,accuracy,speed,heading',
    ...rows.map((r) => [r.t, r.lat.toFixed(6), r.lng.toFixed(6), r.acc, r.speed, r.heading ?? ''].join(','))];
  writeFileSync(join(out, `${s.name}.csv`), csv.join('\n') + '\n');
  if (gpxNames.includes(s.name.slice(0, 2))) writeFileSync(join(out, 'gpx', `${s.name}.gpx`), gpx(s.name, rows));
  writeFileSync(join(out, `${s.name}.expected.md`), [
    `코스: ${s.off ? '켜지 않음' : `예제 코스 (${course.road_profile})`}`,
    '상태: 초안 (Husky 확인 전)',
    `상황: ${s.what}`,
    '일어나야 할 일:',
    ...(human.length ? human : ['  - 없음 (이벤트 0개)']),
    ...(s.off ? [] : [dests.length ? `  - 길 안내 목적지: ${dests.join(', ')}` : '  - 길 안내 목적지: 바뀌지 않음']),
    '일어나면 안 되는 일:',
    ...s.never.map((n) => `  - ${n}`),
    '',
    '```기대',
    ...(lines.length ? lines : ['없음']),
    '```',
    '',
  ].join('\n'));
  console.log(`${s.name}: 위치 ${rows.length}개 (${rows.at(-1).t}초)\n  ${(lines.length ? lines : ['없음']).join('\n  ')}`);
}
