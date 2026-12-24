// 의존성 없는 작은 HTTP 도구: 라우터, 본문 읽기, 응답, 오류
export class HttpError extends Error {
  constructor(status, message, extra = {}) {
    super(message);
    this.status = status;
    this.extra = extra;
  }
}

export function createRouter() {
  const routes = [];
  const add = (method, pattern, handler) => {
    const keys = [];
    const re = new RegExp('^' + pattern.replace(/:([a-zA-Z_]+)/g, (_, k) => { keys.push(k); return '([^/]+)'; }) + '/?$');
    routes.push({ method, re, keys, handler });
  };
  const match = (method, pathname) => {
    let allowed = false;
    for (const r of routes) {
      const m = pathname.match(r.re);
      if (!m) continue;
      allowed = true;
      if (r.method !== method && !(method === 'HEAD' && r.method === 'GET')) continue;
      const params = {};
      r.keys.forEach((k, i) => { params[k] = decodeURIComponent(m[i + 1]); });
      return { handler: r.handler, params };
    }
    return allowed ? { methodNotAllowed: true } : null;
  };
  return {
    get: (p, h) => add('GET', p, h), post: (p, h) => add('POST', p, h),
    put: (p, h) => add('PUT', p, h), patch: (p, h) => add('PATCH', p, h),
    delete: (p, h) => add('DELETE', p, h), match,
  };
}

export function readBody(req, limitBytes) {
  return new Promise((resolve, reject) => {
    const declared = Number(req.headers['content-length'] || 0);
    if (declared > limitBytes) { reject(new HttpError(413, '요청 본문이 너무 큽니다')); req.resume(); return; }
    const chunks = []; let size = 0;
    req.on('data', (c) => {
      size += c.length;
      if (size > limitBytes) { reject(new HttpError(413, '요청 본문이 너무 큽니다')); req.destroy(); return; }
      chunks.push(c);
    });
    req.on('end', () => resolve(Buffer.concat(chunks)));
    req.on('error', reject);
  });
}

export async function readJson(req, limitBytes = 1024 * 1024) {
  const type = req.headers['content-type'] || '';
  if (!type.startsWith('application/json')) throw new HttpError(415, 'Content-Type은 application/json이어야 합니다');
  const buf = await readBody(req, limitBytes);
  if (buf.length === 0) return {};
  try {
    const v = JSON.parse(buf.toString('utf8'));
    if (v === null || typeof v !== 'object' || Array.isArray(v)) throw new Error();
    return v;
  } catch {
    throw new HttpError(400, 'JSON 본문을 읽을 수 없습니다');
  }
}

// 응답은 모두 여기를 거친다 (성공, 오류, 304). Content-Length를 붙여 nginx gzip_min_length가 작은 응답을 압축하지 않게 한다.
// HEAD는 GET과 같은 길이를 알리고 본문은 Node가 보내지 않는다. 204·304는 본문이 없으므로 Content-Length를 붙이지 않는다
// (304에 0을 붙이면 원래 응답 길이가 0이라는 뜻이 된다, RFC 9110 8.6).
const NO_BODY_STATUS = new Set([204, 304]);

export function sendJson(res, status, body, headers = {}) {
  const noBody = NO_BODY_STATUS.has(status);
  const data = body === undefined || noBody ? '' : JSON.stringify(body);
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Cache-Control': 'no-store',
    'X-Content-Type-Options': 'nosniff',
    ...(noBody ? {} : { 'Content-Length': Buffer.byteLength(data) }),
    ...headers,
  });
  res.end(data);
}

export function parseCookies(header = '') {
  const out = {};
  for (const part of header.split(';')) {
    const i = part.indexOf('=');
    if (i < 0) continue;
    const k = part.slice(0, i).trim();
    if (k) out[k] = decodeURIComponent(part.slice(i + 1).trim());
  }
  return out;
}

// nginx와 ngrok이 X-Forwarded-For 끝에 붙인 값 중, 로컬이 아닌 마지막 주소가 실제 접속 주소다
export function clientIp(req, trustProxy) {
  const direct = req.socket.remoteAddress || '';
  if (!trustProxy) return direct;
  const chain = String(req.headers['x-forwarded-for'] || '').split(',').map((s) => s.trim()).filter(Boolean);
  const local = (ip) => ip === '127.0.0.1' || ip === '::1' || ip === '::ffff:127.0.0.1';
  for (let i = chain.length - 1; i >= 0; i--) if (!local(chain[i])) return chain[i];
  return direct;
}

// DB 오류를 HTTP 오류로 바꾼다
export function mapDbError(e) {
  if (e instanceof HttpError) return e;
  switch (e.code) {
    case '22023': return new HttpError(400, e.message);
    case 'P0002': return new HttpError(404, e.message);
    case '23505': return new HttpError(409, uniqueMessage(e.constraint), { constraint: e.constraint });
    case '23514': return new HttpError(400, checkMessage(e.constraint), { constraint: e.constraint });
    case '23503': return new HttpError(400, '연결된 항목이 없습니다');
    case '22P02': return new HttpError(400, '형식이 잘못된 값이 있습니다');
    default: return null;
  }
}

function uniqueMessage(c) {
  if (c === 'spots_code_uniq') return '이 코스에 같은 번호의 지점이 이미 있습니다';
  if (c === 'admins_email_key') return '이미 등록된 관리자 이메일입니다';
  return '이미 있는 값입니다';
}
function checkMessage(c) {
  if (c === 'spots_exit_gt_enter') return '이탈 반경은 진입 반경보다 커야 합니다';
  if (c === 'spots_enter_radius_check') return '진입 반경이 허용 범위를 벗어났습니다';
  if (c === 'spots_exit_radius_check') return '이탈 반경이 허용 범위를 벗어났습니다';
  return `값이 허용 범위를 벗어났습니다 (${c})`;
}
