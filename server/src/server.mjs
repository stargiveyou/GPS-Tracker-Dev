// 실행: node --env-file=.env src/server.mjs  (npm start)
import http from 'node:http';
import { loadConfig } from './config.mjs';
import { createPgDb } from './db.mjs';
import { migrate } from './migrate.mjs';
import { createApp } from './app.mjs';
import { loadRules, uploadTargetBytes } from './rules.mjs';
import { createKakaoDirections } from './services/directions.mjs';
import { createMediaStore } from './services/media.mjs';

const config = loadConfig();
// 판정 상수(반경 범위, 프리셋)가 없으면 검증을 할 수 없으니 시작하지 않는다
let rules;
try {
  rules = loadRules(config.rulesPath);
} catch (e) {
  console.error(`서버를 시작하지 않습니다. ${e.message}`);
  process.exit(1);
}
// 사진 설정(IMAGE_QUALITY, IMAGE_MAX_EDGE 등)이 잘못됐으면 DB에 붙기 전에 멈춘다
let media;
try {
  media = createMediaStore({
    mediaDir: config.mediaDir, maxEdge: config.imageMaxEdge, quality: config.imageQuality,
    maxInputPixels: config.imageMaxInputPixels, targetBytes: uploadTargetBytes(rules), fit: config.imageFit,
  });
} catch (e) {
  console.error(`서버를 시작하지 않습니다. ${e.message}`);
  process.exit(1);
}
const db = await createPgDb(config.databaseUrl);
await migrate(db);

const app = createApp({
  db,
  config,
  rules,
  directions: createKakaoDirections({ restKey: config.kakaoRestKey }),
  media,
});

const server = http.createServer(app);
server.requestTimeout = 60_000;
server.listen(config.port, config.host, () => {
  console.log(`gps api listening on http://${config.host}:${config.port}`);
  if (!config.kakaoRestKey) console.warn('KAKAO_REST_KEY가 없어 경로 계산은 모두 "확인 필요"로 저장됩니다');
});

const shutdown = () => {
  server.close(async () => { await app.idle(); await db.end(); process.exit(0); });
  setTimeout(() => process.exit(1), 10_000).unref();
};
process.on('SIGTERM', shutdown);
process.on('SIGINT', shutdown);
