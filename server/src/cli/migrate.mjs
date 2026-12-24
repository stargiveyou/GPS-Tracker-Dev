// DB 마이그레이션만 적용한다 (서버 시작 때도 자동으로 적용된다). npm run migrate
import { loadConfig } from '../config.mjs';
import { createPgDb } from '../db.mjs';
import { migrate } from '../migrate.mjs';

const db = await createPgDb(loadConfig().databaseUrl);
await migrate(db);
await db.end();
