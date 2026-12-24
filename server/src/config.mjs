// 환경 변수에서 설정을 읽는다. 비밀 값은 .env에만 두고 커밋하지 않는다 (.env.example 참고).
import { resolveRulesPath } from './rules.mjs';

export function loadConfig(env = process.env) {
  const num = (k, d) => (env[k] === undefined || env[k] === '' ? d : Number(env[k]));
  const bool = (k, d) => (env[k] === undefined || env[k] === '' ? d : env[k] === 'true' || env[k] === '1');
  return {
    host: env.HOST || '127.0.0.1',
    port: num('PORT', 8787),
    databaseUrl: env.DATABASE_URL || 'postgres:///gps',
    mediaDir: env.MEDIA_DIR || './media',
    kakaoRestKey: env.KAKAO_REST_KEY || '',
    sessionTtlDays: num('SESSION_TTL_DAYS', 14),
    cookieSecure: bool('COOKIE_SECURE', true),       // ngrok은 https라 운영에서는 true
    trustProxy: bool('TRUST_PROXY', true),           // nginx 뒤에서만 돈다
    maxUploadMb: num('MAX_UPLOAD_MB', 15),
    imageMaxEdge: num('IMAGE_MAX_EDGE', 1600),
    imageQuality: num('IMAGE_QUALITY', 80),
    imageMaxInputPixels: 16383 * 16383, // 받는 사진의 가로×세로 상한 (sharp 기본값과 같음). 넘으면 400 '해상도가 너무 큽니다'
    // 사진 크기 맞추기 (M6 D2). 목표 크기는 rules.json admin_warnings.upload_target_kb (판정 상수가 아니라 탐색 설정)
    imageFit: {
      qualitySteps: [70, 60, 50], // imageQuality로 목표를 넘으면 차례로 쓰는 JPEG 품질 (높은 것부터)
      edgeScale: 0.8,             // 가장 낮은 품질에서도 넘으면 긴 변에 곱하는 비율
      minEdge: 800,               // 긴 변을 이보다 작게 줄이지 않는다 (px)
      maxAttempts: 8,             // 업로드 하나에 JPEG 인코딩을 이 횟수까지만 (첫 인코딩 포함)
    },
    routeDebounceMs: num('ROUTE_DEBOUNCE_MS', 2000),
    loginMaxFailures: num('LOGIN_MAX_FAILURES', 5),
    loginWindowMin: num('LOGIN_WINDOW_MIN', 15),
    rulesPath: resolveRulesPath(env.RULES_PATH),   // 판정 상수, 기본 ../contracts/rules.json (server/ 기준)
  };
}
