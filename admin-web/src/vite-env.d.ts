/// <reference types="vite/client" />

interface ImportMetaEnv {
  /** 카카오 JavaScript 키 (admin-web/.env.local, 커밋 금지) */
  readonly VITE_KAKAO_JS_KEY?: string
  /** 개발 서버 프록시 대상 (vite.config.ts에서만 씀) */
  readonly VITE_API_ORIGIN?: string
}

interface ImportMeta {
  readonly env: ImportMetaEnv
}
