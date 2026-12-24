// 맥미니용 GitHub 저장소(https://github.com/stargiveyou/GPS-Tracker-Server, 공개)에 올릴 파일을 맞춘다.
//   node tools/sync-server-repo.mjs <저장소 clone 폴더>
// 하는 일: server/, admin-web/, contracts/, 맥미니 체크리스트 두 개를 clone 폴더로 복사하고 git status를 보여 준다.
// 커밋과 push는 하지 않는다 (사람이 확인한 뒤 한다). 비밀 값·의존성·빌드 결과·운영 데이터는 복사하지 않는다.
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const target = process.argv[2];
if (!target || !fs.existsSync(path.join(target, '.git'))) {
  console.error('사용법: node tools/sync-server-repo.mjs <GPS-Tracker-Server clone 폴더>');
  process.exit(1);
}

const DIRS = ['server', 'admin-web', 'contracts'];
const FILES = ['docs/tasks/macmini-server-checklist.md', 'docs/tasks/M1-W6-checklist.md'];
const SKIP_DIRS = new Set(['node_modules', 'dist', 'data', 'media', 'logs', '.git']);
const isSecret = (name) => name === 'backup.env' || name === '.pgpass' || (name.startsWith('.env') && name !== '.env.example');

function copyDir(rel) {
  const src = path.join(ROOT, rel);
  const dst = path.join(target, rel);
  fs.rmSync(dst, { recursive: true, force: true }); // 지운 파일도 반영되게 통째로 다시 복사
  const walk = (s, d) => {
    fs.mkdirSync(d, { recursive: true });
    for (const e of fs.readdirSync(s, { withFileTypes: true })) {
      if (e.isDirectory()) { if (!SKIP_DIRS.has(e.name)) walk(path.join(s, e.name), path.join(d, e.name)); }
      else if (!isSecret(e.name)) fs.copyFileSync(path.join(s, e.name), path.join(d, e.name));
    }
  };
  walk(src, dst);
}

for (const d of DIRS) copyDir(d);
for (const f of FILES) {
  fs.mkdirSync(path.dirname(path.join(target, f)), { recursive: true });
  fs.copyFileSync(path.join(ROOT, f), path.join(target, f));
}
console.log(execFileSync('git', ['-C', target, 'status', '--short'], { encoding: 'utf8' }) || '바뀐 파일 없음');
