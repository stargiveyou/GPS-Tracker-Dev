// 카카오모빌리티 자동차 길찾기. REST 키는 서버 환경 변수에만 있다.
// 응답의 vertexes는 [x(경도), y(위도), x, y, ...] 평면 배열이다.
const ENDPOINT = 'https://apis-navi.kakaomobility.com/v1/directions';

export function createKakaoDirections({ restKey, fetchImpl = fetch, timeoutMs = 10000 }) {
  return async function directions(from, to) {
    if (!restKey) throw new Error('KAKAO_REST_KEY가 설정되지 않았습니다');
    const url = new URL(ENDPOINT);
    url.searchParams.set('origin', `${from.lng},${from.lat}`);
    url.searchParams.set('destination', `${to.lng},${to.lat}`);
    url.searchParams.set('priority', 'RECOMMEND');
    const res = await fetchImpl(url, {
      headers: { Authorization: `KakaoAK ${restKey}` },
      signal: AbortSignal.timeout(timeoutMs),
    });
    if (!res.ok) throw new Error(`카카오 길찾기 HTTP ${res.status}`);
    const data = await res.json();
    const route = data?.routes?.[0];
    if (!route || route.result_code !== 0) throw new Error(`카카오 길찾기 결과 코드 ${route?.result_code}`);
    const path = [];
    for (const section of route.sections ?? []) {
      for (const road of section.roads ?? []) {
        const v = road.vertexes ?? [];
        for (let i = 0; i + 1 < v.length; i += 2) path.push([v[i], v[i + 1]]);
      }
    }
    return { distance_m: route.summary.distance, duration_s: route.summary.duration, path };
  };
}
