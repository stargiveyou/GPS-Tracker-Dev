// 요청 본문 검증. 허용한 필드만 받고, 형식이 틀리면 400을 낸다.
import { HttpError } from './http.mjs';
import { radiusLimits, roadProfileNames } from './rules.mjs';

const fail = (field, msg) => { throw new HttpError(400, `${field}: ${msg}`, { field }); };

export const v = {
  str: (min, max, { nullable = false } = {}) => (val, f) => {
    if (val === null || (nullable && val === '')) { if (nullable) return null; fail(f, '값이 필요합니다'); }
    if (typeof val !== 'string') fail(f, '문자열이어야 합니다');
    const t = val.trim();
    if (t.length < min || t.length > max) fail(f, `${min}~${max}자여야 합니다`);
    return t;
  },
  text: (max) => (val, f) => {
    if (typeof val !== 'string') fail(f, '문자열이어야 합니다');
    if (val.length > max) fail(f, `${max}자 이하여야 합니다`);
    return val;
  },
  num: (min, max) => (val, f) => {
    if (typeof val !== 'number' || !Number.isFinite(val)) fail(f, '숫자여야 합니다');
    if (val < min || val > max) fail(f, `${min}~${max} 범위여야 합니다`);
    return val;
  },
  int: (min, max, { nullable = false } = {}) => (val, f) => {
    if (val === null && nullable) return null;
    if (!Number.isInteger(val)) fail(f, '정수여야 합니다');
    if (val < min || val > max) fail(f, `${min}~${max} 범위여야 합니다`);
    return val;
  },
  oneOf: (...opts) => (val, f) => { if (!opts.includes(val)) fail(f, `${opts.join(', ')} 중 하나여야 합니다`); return val; },
};

export function pick(body, schema, { required = [] } = {}) {
  const out = {};
  for (const key of Object.keys(body)) {
    if (!(key in schema)) throw new HttpError(400, `${key}: 바꿀 수 없는 필드입니다`, { field: key });
  }
  for (const [key, check] of Object.entries(schema)) {
    if (body[key] === undefined) {
      if (required.includes(key)) fail(key, '값이 필요합니다');
      continue;
    }
    out[key] = check(body[key], key);
  }
  return out;
}

export const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export function uuid(val, what = 'id') {
  if (typeof val !== 'string' || !UUID_RE.test(val)) throw new HttpError(404, `${what}을(를) 찾을 수 없습니다`);
  return val.toLowerCase();
}
export function uuidList(val, field = 'ids') {
  if (!Array.isArray(val) || !val.every((x) => typeof x === 'string' && UUID_RE.test(x))) fail(field, 'id 목록이어야 합니다');
  return val.map((x) => x.toLowerCase());
}

// 반경 범위와 도로 유형은 판정 상수(contracts/rules.json)에서 만든다. 숫자를 여기에 박지 않는다.
export function groupSchema(rules) {
  return {
    title: v.str(1, 100),
    summary: v.text(500),
    body: v.text(20000),
    road_profile: v.oneOf(...roadProfileNames(rules)),
    status: v.oneOf('draft', 'active', 'inactive'),
  };
}

export function spotSchema(rules) {
  const r = radiusLimits(rules);
  return {
    code: v.str(1, 20),
    name: v.str(1, 100),
    summary: v.text(500),
    body: v.text(20000),
    lat: v.num(-90, 90),
    lng: v.num(-180, 180),
    enter_radius: v.int(r.enterMin, r.enterMax, { nullable: true }),
    exit_radius: v.int(r.exitMin, r.exitMax, { nullable: true }),
    cluster_key: v.str(1, 40, { nullable: true }),
    status: v.oneOf('draft', 'active', 'inactive'),
  };
}

export const imageSchema = {
  caption: v.text(200),
  sort_order: v.int(0, 10000),
};
