// 관리자 계정 만들기 (공개 가입은 없다). 맥미니에서 실행:
//   npm run create-admin -- you@example.com
// 비밀번호는 화면에 보이지 않게 입력받는다. 같은 이메일이 있으면 비밀번호를 바꾼다.
import readline from 'node:readline';
import { loadConfig } from '../config.mjs';
import { createPgDb } from '../db.mjs';
import { migrate } from '../migrate.mjs';
import { hashPassword } from '../auth.mjs';

function askHidden(prompt) {
  return new Promise((resolve) => {
    const rl = readline.createInterface({ input: process.stdin, output: process.stdout, terminal: true });
    rl._writeToOutput = (s) => { if (s.includes(prompt)) rl.output.write(s); };
    rl.question(prompt, (answer) => { rl.close(); process.stdout.write('\n'); resolve(answer); });
  });
}

const email = (process.argv[2] || '').trim().toLowerCase();
if (!email.includes('@')) {
  console.error('사용법: npm run create-admin -- you@example.com');
  process.exit(1);
}
const pw = await askHidden('비밀번호 (10자 이상): ');
const pw2 = await askHidden('비밀번호 확인: ');
if (pw !== pw2) { console.error('두 비밀번호가 다릅니다'); process.exit(1); }

const config = loadConfig();
const db = await createPgDb(config.databaseUrl);
await migrate(db);
const hash = await hashPassword(pw);
await db.query(
  `insert into admins (email, password_hash) values ($1, $2)
   on conflict (email) do update set password_hash = excluded.password_hash`, [email, hash]);
await db.query(`delete from sessions where admin_id = (select id from admins where email = $1)`, [email]);
console.log(`관리자 ${email} 저장 완료`);
await db.end();
