// 테스트 전용 최소 PostgreSQL 클라이언트 (유닉스 소켓, trust 인증, 확장 쿼리 프로토콜).
// 운영에서는 src/db.mjs가 npm 패키지 pg를 쓴다. 이 파일은 pg를 설치할 수 없는
// 환경에서도 실제 PostgreSQL로 테스트하려고 둔다. 결과 형식은 pg와 맞춘다.
import net from 'node:net';

const TYPE = { bool: 16, int8: 20, int2: 21, int4: 23, oid: 26, json: 114, float4: 700, float8: 701,
  textArr: 1009, timestamp: 1114, timestamptz: 1184, uuidArr: 2951, jsonb: 3802 };

function parseArray(s) {
  if (s === '{}') return [];
  const out = []; let i = 1; let cur = ''; let quoted = false; let wasQuoted = false;
  while (i < s.length) {
    const c = s[i];
    if (quoted) {
      if (c === '\\') { cur += s[i + 1]; i += 2; continue; }
      if (c === '"') { quoted = false; i++; continue; }
      cur += c; i++; continue;
    }
    if (c === '"') { quoted = true; wasQuoted = true; i++; continue; }
    if (c === ',' || c === '}') {
      out.push(!wasQuoted && cur === 'NULL' ? null : cur);
      cur = ''; wasQuoted = false; i++; continue;
    }
    cur += c; i++;
  }
  return out;
}

function parseValue(text, oid) {
  switch (oid) {
    case TYPE.bool: return text === 't';
    case TYPE.int2: case TYPE.int4: case TYPE.oid: return parseInt(text, 10);
    case TYPE.float4: case TYPE.float8: return parseFloat(text);
    case TYPE.json: case TYPE.jsonb: return JSON.parse(text);
    case TYPE.timestamptz: case TYPE.timestamp:
      return new Date(text.replace(' ', 'T').replace(/([+-]\d\d)$/, '$1:00'));
    case TYPE.textArr: case TYPE.uuidArr: return parseArray(text);
    default: return text; // int8, numeric, uuid, text: 문자열 (pg와 같음)
  }
}

function prepareValue(v) {
  if (v === null || v === undefined) return null;
  if (Array.isArray(v)) {
    return '{' + v.map((x) => (x === null || x === undefined ? 'NULL'
      : '"' + String(x).replace(/\\/g, '\\\\').replace(/"/g, '\\"') + '"')).join(',') + '}';
  }
  if (v instanceof Date) return v.toISOString();
  if (Buffer.isBuffer(v)) return '\\x' + v.toString('hex');
  if (typeof v === 'object') return JSON.stringify(v);
  return String(v);
}

function msg(type, ...parts) {
  const body = Buffer.concat(parts);
  const head = Buffer.alloc(5);
  head.write(type, 0, 'latin1');
  head.writeInt32BE(body.length + 4, 1);
  return Buffer.concat([head, body]);
}
const cstr = (s) => Buffer.from(s + '\0', 'utf8');
const i16 = (n) => { const b = Buffer.alloc(2); b.writeInt16BE(n); return b; };
const i32 = (n) => { const b = Buffer.alloc(4); b.writeInt32BE(n); return b; };

export class MiniPg {
  static connect({ socketDir, port, user, database }) {
    const c = new MiniPg();
    return c.#open(`${socketDir}/.s.PGSQL.${port}`, user, database).then(() => c);
  }

  #sock; #buf = Buffer.alloc(0); #waiter = null; #chain = Promise.resolve();

  #open(path, user, database) {
    return new Promise((resolve, reject) => {
      this.#sock = net.connect({ path });
      this.#sock.on('error', reject);
      this.#sock.on('data', (d) => { this.#buf = Buffer.concat([this.#buf, d]); this.#drain(); });
      this.#sock.on('connect', () => {
        const body = Buffer.concat([i32(196608), cstr('user'), cstr(user), cstr('database'), cstr(database), Buffer.from([0])]);
        this.#sock.write(Buffer.concat([i32(body.length + 4), body]));
        this.#waiter = { rows: [], fields: [], err: null, done: (e) => (e ? reject(e) : resolve()) };
      });
    });
  }

  #drain() {
    while (this.#buf.length >= 5) {
      const len = this.#buf.readInt32BE(1);
      if (this.#buf.length < len + 1) return;
      const type = String.fromCharCode(this.#buf[0]);
      const body = this.#buf.subarray(5, len + 1);
      this.#buf = this.#buf.subarray(len + 1);
      this.#handle(type, body);
    }
  }

  #handle(type, body) {
    const w = this.#waiter;
    if (!w) return;
    if (type === 'R') {
      const code = body.readInt32BE(0);
      if (code !== 0) w.err = new Error(`miniPg: auth method ${code} not supported (use trust)`);
    } else if (type === 'T') {
      const n = body.readInt16BE(0); let o = 2; w.fields = [];
      for (let k = 0; k < n; k++) {
        const end = body.indexOf(0, o); const name = body.toString('utf8', o, end); o = end + 1;
        const oid = body.readInt32BE(o + 6); o += 18;
        w.fields.push({ name, oid });
      }
    } else if (type === 'D') {
      const n = body.readInt16BE(0); let o = 2; const row = {};
      for (let k = 0; k < n; k++) {
        const l = body.readInt32BE(o); o += 4;
        const f = w.fields[k];
        if (l === -1) { row[f.name] = null; continue; }
        row[f.name] = parseValue(body.toString('utf8', o, o + l), f.oid); o += l;
      }
      w.rows.push(row);
    } else if (type === 'C') {
      const tag = body.toString('utf8', 0, body.length - 1);
      const m = tag.match(/(\d+)$/); w.rowCount = m ? Number(m[1]) : 0;
    } else if (type === 'E') {
      const f = {}; let o = 0;
      while (body[o] !== 0) { const k = String.fromCharCode(body[o]); const end = body.indexOf(0, o + 1); f[k] = body.toString('utf8', o + 1, end); o = end + 1; }
      const e = new Error(f.M); e.code = f.C; e.detail = f.D; e.constraint = f.n; e.severity = f.S;
      w.err = w.err || e;
    } else if (type === 'Z') {
      this.#waiter = null;
      w.done(w.err, { rows: w.rows, rowCount: w.rowCount ?? w.rows.length, fields: w.fields });
    }
  }

  query(text, params = []) {
    const run = () => new Promise((resolve, reject) => {
      const vals = params.map(prepareValue);
      const bindParams = vals.map((v) => (v === null ? i32(-1) : (() => { const b = Buffer.from(v, 'utf8'); return Buffer.concat([i32(b.length), b]); })()));
      const out = Buffer.concat([
        msg('P', cstr(''), cstr(text), i16(0)),
        msg('B', cstr(''), cstr(''), i16(0), i16(vals.length), ...bindParams, i16(0)),
        msg('D', Buffer.from('P'), cstr('')),
        msg('E', cstr(''), i32(0)),
        msg('S'),
      ]);
      this.#waiter = { rows: [], fields: [], err: null, done: (e, r) => (e ? reject(e) : resolve(r)) };
      this.#sock.write(out);
    });
    const p = this.#chain.then(run, run);
    this.#chain = p.catch(() => {});
    return p;
  }

  end() { this.#sock.end(msg('X')); }
}
