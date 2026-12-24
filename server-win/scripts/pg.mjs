// Windows 테스트용 PostgreSQL 관리 (포터블 zip 설치본).
//   npm run pg:init    데이터 폴더를 만들고 DB와 사용자를 만든다 (처음 한 번)
//   npm run pg:start   127.0.0.1 에서만 듣게 시작
//   npm run pg:stop    멈춤
//   npm run pg:status  상태
// 값은 .env 에서 읽는다: DATABASE_URL(사용자·비밀번호·포트·DB 이름), PG_BIN, PG_DATA.
// 맥미니(server/)에는 이 파일이 없다. 맥미니는 Homebrew PostgreSQL 서비스를 쓴다.
import { execFileSync } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const WIN_DIR = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const cmd = process.argv[2];

const url = new URL(process.env.DATABASE_URL || 'postgres://gps:@127.0.0.1:55432/gps');
const user = decodeURIComponent(url.username || 'gps');
const password = decodeURIComponent(url.password || '');
const port = url.port || '5432';
const database = url.pathname.replace(/^\//, '') || 'gps';
const pgBin = process.env.PG_BIN || 'C:\\src\\pgsql17\\bin';
const dataDir = path.resolve(WIN_DIR, process.env.PG_DATA || 'data/pg');
const logFile = path.join(path.dirname(dataDir), 'pg.log');

const bin = (name) => {
  const p = path.join(pgBin, `${name}.exe`);
  if (!fs.existsSync(p)) {
    console.error(`${p} 가 없습니다. .env 의 PG_BIN 을 PostgreSQL bin 폴더로 지정하세요.`);
    process.exit(1);
  }
  return p;
};

// stdio를 'ignore'로 둔다. 파이프를 넘기면 pg_ctl이 띄운 postgres가 파이프를 물려받아
// pg_ctl이 끝나도 이 프로세스가 기다리며 멈춘다.
const run = (name, args, { quiet = false } = {}) =>
  execFileSync(bin(name), args, { stdio: quiet ? 'ignore' : ['ignore', 'inherit', 'inherit'], windowsHide: true });

function isRunning() {
  try { run('pg_ctl', ['-D', dataDir, 'status'], { quiet: true }); return true; } catch { return false; }
}

function start() {
  if (isRunning()) { console.log('이미 실행 중입니다.'); return; }
  run('pg_ctl', ['-D', dataDir, '-l', logFile, '-w', '-t', '60', 'start'], { quiet: true });
  console.log(`PostgreSQL 시작: 127.0.0.1:${port} (로그 ${logFile})`);
}

function init() {
  if (!password) { console.error('DATABASE_URL 에 비밀번호를 넣으세요 (postgres://gps:비밀번호@127.0.0.1:55432/gps).'); process.exit(1); }
  if (fs.existsSync(path.join(dataDir, 'PG_VERSION'))) { console.log(`이미 초기화됨: ${dataDir}`); return; }
  fs.mkdirSync(path.dirname(dataDir), { recursive: true });
  // 슈퍼유저 비밀번호는 임시 파일로만 넘기고 바로 지운다
  const pwFile = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'gps-pw-')), 'pw');
  fs.writeFileSync(pwFile, password, { mode: 0o600 });
  try {
    // DATABASE_URL의 사용자를 이 테스트 클러스터의 슈퍼유저로 만든다 (맥미니에서는 일반 사용자)
    run('initdb', ['-D', dataDir, '-U', user, `--pwfile=${pwFile}`, '-A', 'scram-sha-256', '-E', 'UTF8', '--no-locale']);
  } finally {
    fs.rmSync(path.dirname(pwFile), { recursive: true, force: true });
  }
  // 맥미니 밖으로 DB 포트를 열지 않는다는 규칙과 같게, 이 PC 밖으로도 열지 않는다
  fs.appendFileSync(path.join(dataDir, 'postgresql.conf'),
    `\n# server-win/scripts/pg.mjs\nlisten_addresses = '127.0.0.1'\nport = ${port}\n`);
  start();
  execFileSync(bin('createdb'), ['-h', '127.0.0.1', '-p', port, '-U', user, database],
    { stdio: ['ignore', 'inherit', 'inherit'], env: { ...process.env, PGPASSWORD: password }, windowsHide: true });
  console.log(`DB ${database} 생성 완료. 다음: npm run migrate → npm run create-admin -- 이메일`);
}

switch (cmd) {
  case 'init': init(); break;
  case 'start': start(); break;
  case 'stop':
    if (!isRunning()) { console.log('실행 중이 아닙니다.'); break; }
    run('pg_ctl', ['-D', dataDir, '-m', 'fast', '-w', 'stop'], { quiet: true });
    console.log('PostgreSQL 멈춤');
    break;
  case 'status': console.log(isRunning() ? `실행 중 (127.0.0.1:${port}, ${dataDir})` : '멈춤'); break;
  default:
    console.error('사용법: node scripts/pg.mjs init|start|stop|status');
    process.exit(1);
}
