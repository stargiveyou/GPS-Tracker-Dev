// 관리자 비밀번호(scrypt)와 세션(쿠키 토큰의 sha256만 DB에 저장)
import crypto from 'node:crypto';
import { promisify } from 'node:util';
import { HttpError, parseCookies } from './http.mjs';

const scrypt = promisify(crypto.scrypt);
const N = 16384, R = 8, P = 1, KEYLEN = 64;
export const COOKIE_NAME = 'gps_session';

export async function hashPassword(password) {
  if (typeof password !== 'string' || password.length < 10) {
    throw new Error('비밀번호는 10자 이상이어야 합니다');
  }
  const salt = crypto.randomBytes(16);
  const key = await scrypt(password, salt, KEYLEN, { N, r: R, p: P });
  return `scrypt$${N}$${R}$${P}$${salt.toString('base64')}$${key.toString('base64')}`;
}

export async function verifyPassword(password, stored) {
  const parts = String(stored).split('$');
  if (parts.length !== 6 || parts[0] !== 'scrypt') return false;
  const [, n, r, p, saltB64, keyB64] = parts;
  const expected = Buffer.from(keyB64, 'base64');
  const key = await scrypt(String(password), Buffer.from(saltB64, 'base64'), expected.length,
    { N: Number(n), r: Number(r), p: Number(p) });
  return crypto.timingSafeEqual(key, expected);
}

const DUMMY_HASH = 'scrypt$16384$8$1$AAAAAAAAAAAAAAAAAAAAAA==$' + Buffer.alloc(64).toString('base64');
const sha256 = (s) => crypto.createHash('sha256').update(s).digest('hex');

// 로그인 실패 제한 (IP별, 메모리)
export function createLoginLimiter({ maxFailures, windowMin }) {
  const hits = new Map();
  const windowMs = windowMin * 60 * 1000;
  return {
    check(ip) {
      const h = hits.get(ip);
      if (h && h.resetAt > Date.now() && h.count >= maxFailures) {
        throw new HttpError(429, '로그인 시도가 너무 많습니다. 잠시 후 다시 시도하세요');
      }
    },
    fail(ip) {
      const now = Date.now();
      const h = hits.get(ip);
      if (!h || h.resetAt <= now) hits.set(ip, { count: 1, resetAt: now + windowMs });
      else h.count += 1;
    },
    reset(ip) { hits.delete(ip); },
  };
}

export async function login(db, email, password, ttlDays) {
  const normalized = String(email || '').trim().toLowerCase();
  const { rows } = await db.query('select id, email, password_hash from admins where email = $1', [normalized]);
  const admin = rows[0];
  const ok = await verifyPassword(String(password || ''), admin ? admin.password_hash : DUMMY_HASH);
  if (!admin || !ok) return null;
  const token = crypto.randomBytes(32).toString('base64url');
  await db.query(
    `insert into sessions (token_hash, admin_id, expires_at) values ($1, $2, now() + make_interval(days => $3))`,
    [sha256(token), admin.id, ttlDays]);
  await db.query('delete from sessions where expires_at < now()');
  return { token, admin: { id: admin.id, email: admin.email } };
}

export async function logout(db, req) {
  const token = parseCookies(req.headers.cookie)[COOKIE_NAME];
  if (token) await db.query('delete from sessions where token_hash = $1', [sha256(token)]);
}

export async function currentAdmin(db, req) {
  const token = parseCookies(req.headers.cookie)[COOKIE_NAME];
  if (!token) return null;
  const { rows } = await db.query(
    `select a.id, a.email from sessions s join admins a on a.id = s.admin_id
      where s.token_hash = $1 and s.expires_at > now()`, [sha256(token)]);
  return rows[0] || null;
}

export function sessionCookie(token, { ttlDays, secure }) {
  const parts = [`${COOKIE_NAME}=${token}`, 'HttpOnly', 'Path=/api/admin', 'SameSite=Strict', `Max-Age=${ttlDays * 86400}`];
  if (secure) parts.push('Secure');
  return parts.join('; ');
}

export function clearCookie({ secure }) {
  const parts = [`${COOKIE_NAME}=`, 'HttpOnly', 'Path=/api/admin', 'SameSite=Strict', 'Max-Age=0'];
  if (secure) parts.push('Secure');
  return parts.join('; ');
}
