// 판정 상수(contracts/rules.json)를 읽고, 반경 검사에 쓰는 순수 함수를 둔다.
// 숫자는 여기에 박지 않는다. 값은 모두 rules.json에서 온다 (contracts/rules.md).
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

export const SERVER_DIR = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
export const DEFAULT_RULES_PATH = path.resolve(SERVER_DIR, '../contracts/rules.json');

// RULES_PATH가 상대 경로면 server/ 폴더 기준으로 푼다 (launchd처럼 작업 폴더가 다를 때도 같은 파일)
export function resolveRulesPath(value) {
  if (!value) return DEFAULT_RULES_PATH;
  return path.isAbsolute(value) ? value : path.resolve(SERVER_DIR, value);
}

// 파일이 없거나 서버가 쓰는 값이 빠졌으면 이유를 담아 던진다. 서버 시작이 실패해야 한다.
export function loadRules(filePath = DEFAULT_RULES_PATH) {
  let text;
  try {
    text = fs.readFileSync(filePath, 'utf8');
  } catch (e) {
    throw new Error(`판정 상수 파일을 읽지 못했습니다 (${filePath}): ${e.code || e.message}. RULES_PATH 환경 변수로 위치를 지정할 수 있습니다`);
  }
  let rules;
  try {
    rules = JSON.parse(text);
  } catch (e) {
    throw new Error(`판정 상수 파일이 JSON 형식이 아닙니다 (${filePath}): ${e.message}`);
  }
  checkRules(rules, filePath);
  return Object.freeze(rules);
}

function checkRules(r, filePath) {
  const bad = (what) => { throw new Error(`판정 상수 파일에 ${what} (${filePath})`); };
  const posInt = (x) => Number.isInteger(x) && x > 0;
  if (!r || typeof r !== 'object') bad('객체가 없습니다');
  const profiles = r.road_profiles;
  if (!profiles || typeof profiles !== 'object' || Object.keys(profiles).length === 0) bad('road_profiles가 없습니다');
  for (const [name, p] of Object.entries(profiles)) {
    if (!posInt(p?.enter_radius_m)) bad(`road_profiles.${name}.enter_radius_m(양의 정수)가 없습니다`);
  }
  if (!(r.default_road_profile in profiles)) bad('default_road_profile이 road_profiles에 없습니다');
  if (!(typeof r.exit_radius_ratio === 'number' && r.exit_radius_ratio > 1)) bad('exit_radius_ratio(1보다 큰 수)가 없습니다');
  const range = r.enter_radius_range_m;
  if (!posInt(range?.min) || !posInt(range?.max) || range.min >= range.max) bad('enter_radius_range_m { min, max }가 없습니다');
  if (!posInt(r.admin_warnings?.upload_target_kb)) bad('admin_warnings.upload_target_kb(양의 정수)가 없습니다');
}

// 업로드 사진 목표 크기(바이트). 관리자 웹 lib/image.ts uploadTargetBytes와 같은 계산 (1KB = 1024B)
export const uploadTargetBytes = (rules) => rules.admin_warnings.upload_target_kb * 1024;

export const roadProfileNames = (rules) => Object.keys(rules.road_profiles);

// 지점 반경 허용 범위. 이탈 반경 하한은 진입 반경 하한과 같고, 상한은 진입 상한 × 비율이다.
export function radiusLimits(rules) {
  const { min, max } = rules.enter_radius_range_m;
  return { enterMin: min, enterMax: max, exitMin: min, exitMax: Math.floor(max * rules.exit_radius_ratio) };
}

export function presetEnterRadius(rules, roadProfile) {
  const p = rules.road_profiles[roadProfile];
  if (!p) throw new Error(`모르는 도로 유형입니다: ${roadProfile}`);
  return p.enter_radius_m;
}

// 실효 진입 반경 = enter_radius ?? 코스 road_profile 프리셋
export function effectiveEnterRadius(rules, spot, roadProfile) {
  return spot.enter_radius ?? presetEnterRadius(rules, roadProfile);
}

// 실효 이탈 반경 = exit_radius ?? 실효 진입 × 비율
export function effectiveExitRadius(rules, spot, roadProfile) {
  return spot.exit_radius ?? effectiveEnterRadius(rules, spot, roadProfile) * rules.exit_radius_ratio;
}

// 실효 이탈이 실효 진입보다 크지 않으면 위반. exit_radius가 null이면 비율(>1) 때문에 항상 통과한다.
export function exitViolation(rules, spot, roadProfile) {
  const enter = effectiveEnterRadius(rules, spot, roadProfile);
  const exit = effectiveExitRadius(rules, spot, roadProfile);
  if (exit > enter) return null;
  return { id: spot.id, code: spot.code, exit_radius: spot.exit_radius, enter_radius: enter };
}

// 코스의 지점 목록 중 주어진 도로 유형 기준으로 위반하는 지점 (입력 순서 유지)
export function findExitViolations(rules, spots, roadProfile) {
  return spots.map((s) => exitViolation(rules, s, roadProfile)).filter(Boolean);
}
