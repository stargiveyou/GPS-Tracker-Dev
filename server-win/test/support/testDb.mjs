// Windows용 테스트 하네스. server/test/support/testDb.mjs 와 내보내는 이름이 같다.
// 다른 점: 유닉스 소켓 대신 127.0.0.1 TCP, 바이너리에 .exe, 테스트 전용 miniPg 대신 운영과 같은 pg 패키지.
// 임시 클러스터는 trust 인증이지만 127.0.0.1 에서만 듣고, 테스트가 끝나면 지운다.
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createPgDb } from '../../../server/src/db.mjs';
import { migrate } from '../../../server/src/migrate.mjs';

// PG_BIN → 포터블 설치 기본 위치(C:\src\pgsql17\bin) → EDB 설치 프로그램 기본 위치 → PATH
export function pgBinDirs(env = process.env) {
  const pf = env.ProgramFiles || 'C:\\Program Files';
  return [
    env.PG_BIN,
    'C:\\src\\pgsql17\\bin',
    path.join(pf, 'PostgreSQL', '17', 'bin'), path.join(pf, 'PostgreSQL', '16', 'bin'),
  ].filter(Boolean);
}

function findBin(name) {
  for (const dir of pgBinDirs()) {
    const p = path.join(dir, `${name}.exe`);
    if (fs.existsSync(p)) return p;
  }
  return name; // PATH에서 찾는다
}

// stdio 'ignore': 파이프를 넘기면 pg_ctl이 띄운 postgres가 물려받아 execFileSync가 끝나지 않는다
const run = (name, args) => execFileSync(findBin(name), args, { stdio: 'ignore', windowsHide: true });

export function hasPostgres() {
  return ['initdb', 'pg_ctl', 'createdb'].every((name) => {
    try { run(name, ['--version']); return true; } catch { return false; }
  });
}

export function requirePostgres(env = process.env) {
  return ['1', 'true', 'yes'].includes(String(env.REQUIRE_PG ?? '').toLowerCase());
}

export async function startTestDb() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'gps-pg-'));
  const data = path.join(dir, 'data');
  const port = 55000 + Math.floor(Math.random() * 5000);
  const user = 'postgres';
  let db;
  // 시작 뒤 단계(createdb, migrate)가 실패하면 after()의 stop()이 불리지 않으므로 여기서 멈추고 지운다
  const cleanup = async () => {
    await db?.end().catch(() => {});
    try { run('pg_ctl', ['-D', data, '-m', 'immediate', '-w', 'stop']); } catch { /* 이미 멈춤 */ }
    fs.rmSync(dir, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
  };
  try {
    run('initdb', ['-D', data, '-A', 'trust', '-U', user, '-E', 'UTF8', '--no-locale']);
    run('pg_ctl', ['-D', data, '-w', '-t', '60', '-l', path.join(dir, 'log'),
      '-o', `-p ${port} -c listen_addresses=127.0.0.1 -c fsync=off`, 'start']);
    run('createdb', ['-h', '127.0.0.1', '-p', String(port), '-U', user, 'gps']);
    db = await createPgDb(`postgres://${user}@127.0.0.1:${port}/gps`);
    await migrate(db, { log: () => {} });
  } catch (e) {
    await cleanup();
    throw e;
  }
  return {
    db, dir, port, user,
    connOpts: { host: '127.0.0.1', port, user, database: 'gps' },
    stop: cleanup,
  };
}
