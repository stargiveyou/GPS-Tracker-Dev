// 판정 상수(contracts/rules.json) 읽기와 이탈 반경 검사 단위 테스트
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {
  loadRules, resolveRulesPath, DEFAULT_RULES_PATH, SERVER_DIR, radiusLimits, roadProfileNames,
  effectiveEnterRadius, effectiveExitRadius, exitViolation, findExitViolations, uploadTargetBytes,
} from '../src/rules.mjs';
import { pick, spotSchema, groupSchema } from '../src/validate.mjs';
import { loadConfig } from '../src/config.mjs';

const rules = loadRules();
const preset = (p) => rules.road_profiles[p].enter_radius_m;
const ratio = rules.exit_radius_ratio;

test('rules.json 기본 경로는 server/ 기준 ../contracts/rules.json', () => {
  assert.equal(DEFAULT_RULES_PATH, path.resolve(SERVER_DIR, '..', 'contracts', 'rules.json'));
  assert.equal(resolveRulesPath(undefined), DEFAULT_RULES_PATH);
  assert.equal(resolveRulesPath(''), DEFAULT_RULES_PATH);
  assert.equal(resolveRulesPath('../contracts/rules.json'), DEFAULT_RULES_PATH, '상대 경로는 server/ 기준');
  const abs = path.resolve(os.tmpdir(), 'r.json');
  assert.equal(resolveRulesPath(abs), abs);
  assert.equal(loadConfig({ RULES_PATH: abs }).rulesPath, abs);
  assert.equal(loadConfig({}).rulesPath, DEFAULT_RULES_PATH);
});

test('rules.json이 없거나 값이 빠졌으면 이유를 담아 실패한다', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'gps-rules-'));
  try {
    assert.throws(() => loadRules(path.join(dir, 'none.json')), /판정 상수 파일을 읽지 못했습니다.*ENOENT.*RULES_PATH/);
    const broken = path.join(dir, 'broken.json');
    fs.writeFileSync(broken, '{ not json');
    assert.throws(() => loadRules(broken), /JSON 형식이 아닙니다/);
    const noRatio = path.join(dir, 'no-ratio.json');
    const { exit_radius_ratio: _, ...rest } = rules;
    fs.writeFileSync(noRatio, JSON.stringify(rest));
    assert.throws(() => loadRules(noRatio), /exit_radius_ratio/);
    const noTarget = path.join(dir, 'no-target.json');
    fs.writeFileSync(noTarget, JSON.stringify({ ...rules, admin_warnings: { ...rules.admin_warnings, upload_target_kb: undefined } }));
    assert.throws(() => loadRules(noTarget), /admin_warnings\.upload_target_kb/);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('사진 목표 크기는 rules.json admin_warnings.upload_target_kb × 1024 바이트', () => {
  assert.equal(uploadTargetBytes(rules), rules.admin_warnings.upload_target_kb * 1024);
});

test('반경 허용 범위는 rules.json에서: 이탈 상한 = 진입 상한 × 비율', () => {
  const r = radiusLimits(rules);
  assert.equal(r.enterMin, rules.enter_radius_range_m.min);
  assert.equal(r.enterMax, rules.enter_radius_range_m.max);
  assert.equal(r.exitMin, rules.enter_radius_range_m.min);
  assert.equal(r.exitMax, Math.floor(rules.enter_radius_range_m.max * ratio));
  const s = spotSchema(rules);
  assert.equal(pick({ enter_radius: r.enterMax, exit_radius: r.exitMax }, s).exit_radius, r.exitMax);
  assert.throws(() => pick({ enter_radius: r.enterMax + 1 }, s), /enter_radius/);
  assert.throws(() => pick({ enter_radius: r.enterMin - 1 }, s), /enter_radius/);
  assert.throws(() => pick({ exit_radius: r.exitMax + 1 }, s), /exit_radius/);
  assert.equal(pick({ enter_radius: null, exit_radius: null }, s).enter_radius, null);
  const g = groupSchema(rules);
  for (const p of roadProfileNames(rules)) assert.equal(pick({ road_profile: p }, g).road_profile, p);
  assert.throws(() => pick({ road_profile: 'mountain' }, g), /road_profile/);
});

test('DB 마이그레이션의 check 상수는 rules.json과 같다 (001_init.sql은 배포된 스키마라 그대로 둔다)', () => {
  const sql = fs.readFileSync(path.join(SERVER_DIR, 'db', 'migrations', '001_init.sql'), 'utf8');
  const enter = sql.match(/enter_radius\s+int\s+check\s*\(\s*enter_radius\s+between\s+(\d+)\s+and\s+(\d+)\s*\)/i);
  const exit = sql.match(/exit_radius\s+int\s+check\s*\(\s*exit_radius\s+between\s+(\d+)\s+and\s+(\d+)\s*\)/i);
  assert.ok(enter && exit, 'spots 반경 check를 찾지 못했다');
  const r = radiusLimits(rules);
  assert.deepEqual([Number(enter[1]), Number(enter[2])], [r.enterMin, r.enterMax], '진입 반경 범위');
  assert.deepEqual([Number(exit[1]), Number(exit[2])], [r.exitMin, r.exitMax], '이탈 반경 범위');
  const profile = sql.match(/road_profile\s+text\s+not\s+null\s+default\s+'(\w+)'\s+check\s*\(\s*road_profile\s+in\s*\(([^)]*)\)\s*\)/i);
  assert.ok(profile, 'groups.road_profile check를 찾지 못했다');
  assert.equal(profile[1], rules.default_road_profile, 'road_profile 기본값');
  const names = [...profile[2].matchAll(/'(\w+)'/g)].map((m) => m[1]).sort();
  assert.deepEqual(names, roadProfileNames(rules).sort(), 'road_profile 종류');
});

test('실효 반경: 진입 = enter_radius ?? 프리셋, 이탈 = exit_radius ?? 진입 × 비율', () => {
  assert.equal(effectiveEnterRadius(rules, { enter_radius: null }, 'national'), preset('national'));
  assert.equal(effectiveEnterRadius(rules, { enter_radius: 90 }, 'highway'), 90);
  assert.equal(effectiveExitRadius(rules, { enter_radius: null, exit_radius: null }, 'city'), preset('city') * ratio);
  assert.equal(effectiveExitRadius(rules, { enter_radius: 100, exit_radius: null }, 'city'), 100 * ratio);
  assert.equal(effectiveExitRadius(rules, { enter_radius: null, exit_radius: 200 }, 'highway'), 200);
  assert.throws(() => effectiveEnterRadius(rules, { enter_radius: null }, 'mountain'), /모르는 도로 유형/);
});

test('위반 판정: 이탈이 진입보다 크지 않으면 위반, exit_radius가 null이면 항상 통과', () => {
  const national = preset('national'); const highway = preset('highway');
  const spot = { id: 'a', code: '6-2', enter_radius: null, exit_radius: national + 30 };
  assert.equal(exitViolation(rules, spot, 'national'), null);
  assert.deepEqual(exitViolation(rules, spot, 'highway'),
    { id: 'a', code: '6-2', exit_radius: national + 30, enter_radius: highway });
  assert.ok(exitViolation(rules, { enter_radius: null, exit_radius: national }, 'national'), '같으면 위반');
  assert.equal(exitViolation(rules, { enter_radius: null, exit_radius: national + 1 }, 'national'), null);
  assert.ok(exitViolation(rules, { enter_radius: 200, exit_radius: 150 }, 'city'), '지점에 정한 진입 반경 기준');
  assert.equal(exitViolation(rules, { enter_radius: 60, exit_radius: 70 }, 'highway'), null, '정한 진입 반경이 있으면 프리셋은 안 본다');
  for (const p of roadProfileNames(rules)) {
    for (const enter of [null, rules.enter_radius_range_m.min, rules.enter_radius_range_m.max]) {
      assert.equal(exitViolation(rules, { enter_radius: enter, exit_radius: null }, p), null, `${p}/${enter}`);
    }
  }
});

test('위반 지점 찾기: 새 프리셋 기준, 순서 유지, id·code·exit_radius·실효 진입 반경', () => {
  const n = preset('national'); const h = preset('highway');
  assert.ok(n + 30 < h, '시험 데이터 전제: 국도 프리셋 + 30 < 고속도로 프리셋');
  const spots = [
    { id: '1', code: '9', enter_radius: null, exit_radius: null },
    { id: '2', code: '8', enter_radius: null, exit_radius: n + 30 },
    { id: '3', code: '7', enter_radius: 100, exit_radius: 160 },
    { id: '4', code: '6-1', enter_radius: null, exit_radius: h },
    { id: '5', code: '6-2', enter_radius: null, exit_radius: h + 1 },
  ];
  assert.deepEqual(findExitViolations(rules, spots, 'national'), []);
  assert.deepEqual(findExitViolations(rules, spots, 'highway'), [
    { id: '2', code: '8', exit_radius: n + 30, enter_radius: h },
    { id: '4', code: '6-1', exit_radius: h, enter_radius: h },
  ]);
  assert.deepEqual(findExitViolations(rules, [], 'highway'), []);
});
