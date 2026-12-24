// db/migrations/*.sql 을 이름순으로, 아직 적용하지 않은 것만 하나씩 트랜잭션으로 적용한다.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const MIGRATIONS_DIR = path.join(path.dirname(fileURLToPath(import.meta.url)), '..', 'db', 'migrations');

export async function migrate(db, { log = console.log, dir = MIGRATIONS_DIR } = {}) {
  await db.query(`create table if not exists schema_migrations (
    name text primary key, applied_at timestamptz not null default now())`);
  const done = new Set((await db.query('select name from schema_migrations')).rows.map((r) => r.name));
  const files = fs.readdirSync(dir).filter((f) => f.endsWith('.sql')).sort();
  for (const f of files) {
    if (done.has(f)) continue;
    const sql = fs.readFileSync(path.join(dir, f), 'utf8');
    await db.tx(async (q) => {
      for (const stmt of splitSql(sql)) await q.query(stmt);
      await q.query('insert into schema_migrations (name) values ($1)', [f]);
    });
    log(`applied ${f}`);
  }
}

// 확장 쿼리 프로토콜은 문장 하나씩만 받으므로 ; 기준으로 나눈다 ($$ 본문과 주석은 건너뜀)
export function splitSql(sql) {
  const out = []; let cur = ''; let i = 0; let dollar = null;
  while (i < sql.length) {
    if (!dollar && sql.startsWith('--', i)) { const e = sql.indexOf('\n', i); i = e === -1 ? sql.length : e + 1; continue; }
    if (!dollar && sql[i] === "'") {
      let j = i + 1;
      while (j < sql.length && !(sql[j] === "'" && sql[j + 1] !== "'")) j += sql[j] === "'" ? 2 : 1;
      cur += sql.slice(i, j + 1); i = j + 1; continue;
    }
    const m = sql.slice(i).match(/^\$[a-zA-Z_]*\$/);
    if (m) {
      if (!dollar) dollar = m[0]; else if (m[0] === dollar) dollar = null;
      cur += m[0]; i += m[0].length; continue;
    }
    if (!dollar && sql[i] === ';') { if (cur.trim()) out.push(cur.trim()); cur = ''; i++; continue; }
    cur += sql[i]; i++;
  }
  if (cur.trim()) out.push(cur.trim());
  return out;
}
