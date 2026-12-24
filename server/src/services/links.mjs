// 구글 지도 공유 링크의 리다이렉트를 따라가 최종 주소를 돌려준다.
// 서버가 임의 주소를 요청하지 않도록 구글 지도 호스트만 따라간다.
const ALLOWED_HOSTS = new Set([
  'maps.app.goo.gl', 'goo.gl', 'g.co',
  'google.com', 'www.google.com', 'maps.google.com',
  'google.co.kr', 'www.google.co.kr', 'maps.google.co.kr',
]);

export function isAllowedMapUrl(u) {
  return (u.protocol === 'https:' || u.protocol === 'http:') && ALLOWED_HOSTS.has(u.hostname.toLowerCase());
}

export async function resolveMapLink(input, { fetchImpl = fetch, maxHops = 6, timeoutMs = 8000 } = {}) {
  let url;
  try { url = new URL(String(input).trim()); } catch { throw Object.assign(new Error('링크 형식이 아닙니다'), { status: 400 }); }
  if (!isAllowedMapUrl(url)) throw Object.assign(new Error('구글 지도 링크만 해석할 수 있습니다'), { status: 400 });

  for (let hop = 0; hop < maxHops; hop++) {
    const res = await fetchImpl(url, {
      redirect: 'manual',
      signal: AbortSignal.timeout(timeoutMs),
      headers: { 'User-Agent': 'Mozilla/5.0 (GPS-Location-Tracker admin)' },
    });
    const location = res.headers.get('location');
    if (res.status >= 300 && res.status < 400 && location) {
      const next = new URL(location, url);
      if (!isAllowedMapUrl(next)) return { final_url: next.href, ...extractCoords(next.href) };
      url = next;
      continue;
    }
    break;
  }
  return { final_url: url.href, ...extractCoords(url.href) };
}

// 최종 주소에 좌표가 있으면 뽑는다. 없으면 관리자 웹이 Plus Code나 지도 클릭으로 처리한다.
export function extractCoords(href) {
  let s = href;
  try { s = decodeURIComponent(href); } catch { /* 그대로 */ }
  const valid = (lat, lng) => Math.abs(lat) <= 90 && Math.abs(lng) <= 180;
  let m = s.match(/!3d(-?\d+(?:\.\d+)?)!4d(-?\d+(?:\.\d+)?)/);
  if (!m) m = s.match(/@(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)/);
  if (!m) m = s.match(/[?&](?:q|ll|query)=(-?\d+(?:\.\d+)?),\s*(-?\d+(?:\.\d+)?)/);
  if (m) {
    const lat = Number(m[1]); const lng = Number(m[2]);
    if (valid(lat, lng)) return { lat, lng };
  }
  const pc = s.match(/([23456789CFGHJMPQRVWX]{4,8}\+[23456789CFGHJMPQRVWX]{2,3})/i);
  return pc ? { plus_code: pc[1].toUpperCase() } : {};
}
