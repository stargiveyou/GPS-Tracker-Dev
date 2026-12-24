/// <reference types="vitest/config" />
import { fileURLToPath } from 'node:url'
import react from '@vitejs/plugin-react'
import { defineConfig, loadEnv } from 'vite'

const contractsDir = fileURLToPath(new URL('../contracts', import.meta.url))
const srcDir = fileURLToPath(new URL('./src', import.meta.url))

// 개발 서버는 /api, /media 를 API 서버로 넘긴다. 운영에서는 nginx가 같은 경로를 나눈다 (server/nginx/gps.conf)
export default defineConfig(({ mode }) => {
  const env = loadEnv(mode, process.cwd(), '')
  const apiOrigin = env.VITE_API_ORIGIN || 'http://127.0.0.1:8787'
  const proxy = { target: apiOrigin, changeOrigin: true }
  return {
    plugins: [react()],
    resolve: {
      alias: {
        // 판정·검증 상수는 contracts/rules.json 하나만 기준으로 쓴다
        '@contracts': contractsDir,
        '@': srcDir,
      },
    },
    server: {
      port: 5173,
      proxy: { '/api': proxy, '/media': proxy },
      fs: { allow: ['.', contractsDir] },
    },
    build: {
      // nginx root: <gps>/admin-web/dist
      outDir: 'dist',
      emptyOutDir: true,
    },
    test: {
      environment: 'node',
      include: ['src/**/*.test.{ts,tsx}'],
    },
  }
})
