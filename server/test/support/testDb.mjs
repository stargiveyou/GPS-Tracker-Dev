// 테스트용 임시 PostgreSQL 클러스터를 띄우고, 마이그레이션을 적용한 DB 어댑터를 돌려준다.
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { MiniPg } from './miniPg.mjs';
import { migrate } from '../../src/migrate.mjs';

// PostgreSQL 바이너리를 찾을 폴더. PG_BIN(환경 변수)을 가장 먼저 보고, 그다음
// 리눅스 패키지, 맥미니 Homebrew keg-only 설치(postgresql@17/@16), Postgres.app, PATH 순으로 본다
export function pgBinDirs(env = process.env) {
  return [
    env.PG_BIN,
    '/opt/homebrew/opt/postgresql@17/bin', '/opt/homebrew/opt/postgresql@16/bin',
    '/usr/local/opt/postgresql@17/bin', '/usr/local/opt/postgresql@16/bin',
    '/Applications/Postgres.app/Contents/Versions/latest/bin',
    '/usr/lib/postgresql/17/bin', '/usr/lib/postgresql/16/bin',
    '/opt/homebrew/bin', '/usr/local/bin',
  ].filter(Boolean);
}

function findBin(name) {
  for (const dir of pgBinDirs()) {
    const p = path.join(dir, name);
    if (fs.existsSync(p)) return p;
  }
  return name; // PATH에서 찾는다
}

const isRoot = process.getuid?.() === 0;

// initdb, pg_ctl, createdb를 실행할 수 있는지 본다. 없으면 통합 테스트는 skip 한다
// (REQUIRE_PG=1이면 api.test.mjs가 skip 대신 실패시킨다)
export function hasPostgres() {
  return ['initdb', 'pg_ctl', 'createdb'].every((name) => {
    try {
      execFileSync(findBin(name), ['--version'], { stdio: 'ignore' });
      return true;
    } catch {
      return false;
    }
  });
}

// REQUIRE_PG=1(또는 true)이면 PostgreSQL이 없을 때 통합 테스트를 skip 하지 않고 실패시킨다
export function requirePostgres(env = process.env) {
  return ['1', 'true', 'yes'].includes(String(env.REQUIRE_PG ?? '').toLowerCase());
}
function runAsPg(bin, args) {
  const cmd = isRoot ? ['runuser', ['-u', 'postgres', '--', bin, ...args]] : [bin, args];
  return execFileSync(cmd[0], cmd[1], { stdio: ['ignore', 'pipe', 'pipe'] }).toString();
}

export function miniPgAdapter(opts) {
  let shared;
  const get = async () => (shared ??= await MiniPg.connect(opts));
  return {
    query: async (text, params) => (await get()).query(text, params),
    async tx(fn) {
      const c = await MiniPg.connect(opts);
      try {
        await c.query('begin');
        const r = await fn({ query: (t, p) => c.query(t, p) });
        await c.query('commit');
        return r;
      } catch (e) {
        await c.query('rollback').catch(() => {});
        throw e;
      } finally {
        c.end();
      }
    },
    async end() { if (shared) shared.end(); shared = undefined; },
  };
}

export async function startTestDb() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'gps-pg-'));
  fs.chmodSync(dir, 0o777);
  const data = path.join(dir, 'data');
  const port = 55000 + Math.floor(Math.random() * 5000);
  const user = isRoot ? 'postgres' : os.userInfo().username;
  const opts = { socketDir: dir, port, user, database: 'gps' };
  const db = miniPgAdapter(opts);
  // 시작 뒤 단계(createdb, migrate)가 실패하면 after()의 stop()이 불리지 않으므로 여기서 멈추고 지운다
  const cleanup = async () => {
    await db.end().catch(() => {});
    try { runAsPg(findBin('pg_ctl'), ['-D', data, '-m', 'immediate', 'stop']); } catch { /* 이미 멈춤 */ }
    fs.rmSync(dir, { recursive: true, force: true });
  };
  try {
    runAsPg(findBin('initdb'), ['-D', data, '-A', 'trust', '-U', user, '-E', 'UTF8', '--no-locale']);
    runAsPg(findBin('pg_ctl'), ['-D', data, '-w', '-l', path.join(dir, 'log'),
      '-o', `-k ${dir} -p ${port} -c listen_addresses='' -c fsync=off`, 'start']);
    runAsPg(findBin('createdb'), ['-h', dir, '-p', String(port), '-U', user, 'gps']);
    await migrate(db, { log: () => {} });
  } catch (e) {
    await cleanup();
    throw e;
  }
  return {
    db, dir, port, user,
    connOpts: opts,
    stop: cleanup,
  };
}
