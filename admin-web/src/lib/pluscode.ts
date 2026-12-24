// Open Location Code(Plus Code) 인코드·디코드·짧은 코드 복원.
// 규격: https://github.com/google/open-location-code/blob/main/docs/specification.md
// npm 'open-location-code'는 오래된 CommonJS 패키지라 필요한 부분만 직접 구현했다.
// 아래 숫자는 판정 상수가 아니라 Plus Code 규격 값이다.

const ALPHABET = '23456789CFGHJMPQRVWX'
const BASE = 20
const SEPARATOR = '+'
const SEPARATOR_POS = 8
const PADDING = '0'
const PAIR_LENGTH = 10
const GRID_LENGTH = 5
const GRID_COLS = 4
const GRID_ROWS = 5
const MAX_DIGITS = PAIR_LENGTH + GRID_LENGTH
const PAIR_PRECISION = BASE ** 3 // 8000
const LAT_PRECISION = PAIR_PRECISION * GRID_ROWS ** GRID_LENGTH // 25,000,000
const LNG_PRECISION = PAIR_PRECISION * GRID_COLS ** GRID_LENGTH // 8,192,000

export interface CodeArea {
  latLo: number
  lngLo: number
  latHi: number
  lngHi: number
  /** 칸의 중심 */
  lat: number
  lng: number
  codeLength: number
}

/** 코드 형식이 맞는지 (전체·짧은 코드 모두) */
export function isValid(input: string): boolean {
  if (!input) return false
  const code = input.toUpperCase()
  const sep = code.indexOf(SEPARATOR)
  if (sep === -1 || sep !== code.lastIndexOf(SEPARATOR)) return false
  if (sep > SEPARATOR_POS || sep % 2 === 1) return false
  if (code.length === 1) return false
  const pad = code.indexOf(PADDING)
  if (pad !== -1) {
    // 패딩은 구분자 앞에서만, 짝수 개, 짝수 위치에서 시작, 코드 끝은 구분자
    if (sep < SEPARATOR_POS) return false
    if (pad === 0 || pad % 2 === 1) return false
    const padding = code.slice(pad, sep)
    if (!/^0+$/.test(padding) || padding.length % 2 === 1) return false
    if (!code.endsWith(SEPARATOR)) return false
  }
  if (code.length - sep - 1 === 1) return false
  for (const ch of code.replace(SEPARATOR, '').replace(/0+/, '')) {
    if (!ALPHABET.includes(ch)) return false
  }
  return true
}

/** 구분자 앞이 8자리보다 짧은 코드 (예: GH8V+4HG). 기준점이 있어야 풀 수 있다 */
export function isShort(code: string): boolean {
  return isValid(code) && code.indexOf(SEPARATOR) < SEPARATOR_POS
}

/** 전체 코드 (예: 8Q88GH8V+4HG) */
export function isFull(code: string): boolean {
  if (!isValid(code) || isShort(code)) return false
  const c = code.toUpperCase()
  if (ALPHABET.indexOf(c[0]) * BASE >= 180) return false
  if (c.length > 1 && ALPHABET.indexOf(c[1]) * BASE >= 360) return false
  return true
}

/** 좌표를 Plus Code로 바꾼다. codeLength 기본 10 (약 14m 칸), 11이면 약 3m */
export function encode(lat: number, lng: number, codeLength = PAIR_LENGTH): string {
  if (codeLength < 2 || (codeLength < PAIR_LENGTH && codeLength % 2 === 1)) {
    throw new Error('Plus Code 길이가 잘못됐습니다')
  }
  codeLength = Math.min(codeLength, MAX_DIGITS)
  const lat2 = Math.min(90, Math.max(-90, lat))
  let lng2 = lng
  while (lng2 < -180) lng2 += 360
  while (lng2 >= 180) lng2 -= 360

  // 부동소수 오차를 줄이려고 정수로 바꿔 계산한다
  let latVal = Math.floor(Math.round((lat2 + 90) * LAT_PRECISION * 1e3) / 1e3)
  let lngVal = Math.floor(Math.round((lng2 + 180) * LNG_PRECISION * 1e3) / 1e3)
  if (latVal >= 180 * LAT_PRECISION) latVal = 180 * LAT_PRECISION - 1
  if (lngVal >= 360 * LNG_PRECISION) lngVal -= 360 * LNG_PRECISION

  let code = ''
  if (codeLength > PAIR_LENGTH) {
    for (let i = 0; i < GRID_LENGTH; i++) {
      const ndx = (latVal % GRID_ROWS) * GRID_COLS + (lngVal % GRID_COLS)
      code = ALPHABET[ndx] + code
      latVal = Math.floor(latVal / GRID_ROWS)
      lngVal = Math.floor(lngVal / GRID_COLS)
    }
  } else {
    latVal = Math.floor(latVal / GRID_ROWS ** GRID_LENGTH)
    lngVal = Math.floor(lngVal / GRID_COLS ** GRID_LENGTH)
  }
  for (let i = 0; i < PAIR_LENGTH / 2; i++) {
    code = ALPHABET[lngVal % BASE] + code
    code = ALPHABET[latVal % BASE] + code
    latVal = Math.floor(latVal / BASE)
    lngVal = Math.floor(lngVal / BASE)
  }
  code = code.slice(0, SEPARATOR_POS) + SEPARATOR + code.slice(SEPARATOR_POS)
  if (codeLength >= SEPARATOR_POS) return code.slice(0, codeLength + 1)
  return code.slice(0, codeLength) + PADDING.repeat(SEPARATOR_POS - codeLength) + SEPARATOR
}

/** 전체 코드를 칸으로 푼다. 짧은 코드는 recoverNearest로 먼저 복원한다 */
export function decode(input: string): CodeArea {
  if (!isFull(input)) throw new Error('전체 Plus Code가 아닙니다')
  const code = input.toUpperCase().replace(SEPARATOR, '').replace(/0+$/, '').slice(0, MAX_DIGITS)
  let lat = -90
  let lng = -180
  let latRes = BASE * BASE
  let lngRes = BASE * BASE
  const pairEnd = Math.min(code.length, PAIR_LENGTH)
  for (let i = 0; i < pairEnd; i += 2) {
    latRes /= BASE
    lngRes /= BASE
    lat += ALPHABET.indexOf(code[i]) * latRes
    lng += ALPHABET.indexOf(code[i + 1]) * lngRes
  }
  for (let i = PAIR_LENGTH; i < code.length; i++) {
    latRes /= GRID_ROWS
    lngRes /= GRID_COLS
    const d = ALPHABET.indexOf(code[i])
    lat += Math.floor(d / GRID_COLS) * latRes
    lng += (d % GRID_COLS) * lngRes
  }
  const latHi = Math.min(90, lat + latRes)
  const lngHi = Math.min(180, lng + lngRes)
  return {
    latLo: lat, lngLo: lng, latHi, lngHi,
    lat: Math.min((lat + latHi) / 2, 90),
    lng: Math.min((lng + lngHi) / 2, 180),
    codeLength: code.length,
  }
}

/** 짧은 코드를 기준점에서 가장 가까운 전체 코드로 복원한다. 전체 코드는 그대로 돌려준다 */
export function recoverNearest(shortCode: string, refLat: number, refLng: number): string {
  if (!isShort(shortCode)) {
    if (isFull(shortCode)) return shortCode.toUpperCase()
    throw new Error('Plus Code 형식이 아닙니다')
  }
  const code = shortCode.toUpperCase()
  const lat0 = Math.min(90, Math.max(-90, refLat))
  let lng0 = refLng
  while (lng0 < -180) lng0 += 360
  while (lng0 >= 180) lng0 -= 360

  const paddingLength = SEPARATOR_POS - code.indexOf(SEPARATOR)
  const resolution = BASE ** (2 - paddingLength / 2)
  const half = resolution / 2
  const area = decode(encode(lat0, lng0).slice(0, paddingLength) + code)

  let lat = area.lat
  let lng = area.lng
  if (lat0 + half < lat && lat - resolution >= -90) lat -= resolution
  else if (lat0 - half > lat && lat + resolution <= 90) lat += resolution
  if (lng0 + half < lng) lng -= resolution
  else if (lng0 - half > lng) lng += resolution
  return encode(lat, lng, area.codeLength)
}

/** 글 속에서 Plus Code 하나를 찾는다 (예: "GH8V+4HG 홍성군" → "GH8V+4HG") */
export function findPlusCode(text: string): string | null {
  const m = text.toUpperCase().match(/(?:^|[^0-9A-Z])([23456789CFGHJMPQRVWX0]{2,8}\+[23456789CFGHJMPQRVWX]{0,7})(?![0-9A-Z])/)
  if (!m) return null
  return isValid(m[1]) ? m[1] : null
}
