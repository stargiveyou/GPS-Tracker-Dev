// Kakao Maps JS SDK를 한 번만 동적으로 불러온다 (autoload=false → kakao.maps.load).
// 키는 VITE_KAKAO_JS_KEY (admin-web/.env.local). 카카오 개발자 콘솔 웹 플랫폼에 지금 주소(origin)가 등록돼 있어야 한다.

export type KakaoMaps = typeof kakao.maps

export class KakaoKeyMissingError extends Error {
  constructor() {
    super('카카오 JS 키가 없습니다. admin-web/.env.local 에 VITE_KAKAO_JS_KEY 를 넣고 개발 서버를 다시 시작하세요')
    this.name = 'KakaoKeyMissingError'
  }
}

export function kakaoKey(): string | undefined {
  const k = import.meta.env.VITE_KAKAO_JS_KEY
  return k && k.trim() ? k.trim() : undefined
}

export function hasKakaoKey(): boolean {
  return !!kakaoKey()
}

/** services: 주소·장소 검색(Geocoder, Places) */
const LIBRARIES = 'services'
let loading: Promise<KakaoMaps> | null = null

function loaded(): KakaoMaps | null {
  const w = window as unknown as { kakao?: { maps?: KakaoMaps } }
  return w.kakao?.maps?.LatLng ? w.kakao.maps : null
}

/** SDK를 불러온 뒤 kakao.maps 를 돌려준다. 여러 번 불러도 스크립트는 한 번만 붙는다 */
export function loadKakaoMaps(): Promise<KakaoMaps> {
  const ready = loaded()
  if (ready) return Promise.resolve(ready)
  if (loading) return loading
  const key = kakaoKey()
  if (!key) return Promise.reject(new KakaoKeyMissingError())

  loading = new Promise<KakaoMaps>((resolve, reject) => {
    const script = document.createElement('script')
    script.src = `https://dapi.kakao.com/v2/maps/sdk.js?appkey=${encodeURIComponent(key)}&autoload=false&libraries=${LIBRARIES}`
    script.async = true
    script.onload = () => {
      const w = window as unknown as { kakao?: { maps?: { load: (cb: () => void) => void } } }
      if (!w.kakao?.maps?.load) {
        fail(new Error('카카오맵 SDK가 올바르게 불러와지지 않았습니다. 키와 웹 플랫폼 도메인 등록을 확인하세요'))
        return
      }
      w.kakao.maps.load(() => resolve(loaded()!))
    }
    script.onerror = () => fail(new Error(
      `카카오맵을 불러오지 못했습니다. 인터넷 연결과, 카카오 개발자 콘솔 웹 플랫폼에 ${window.location.origin} 이 등록됐는지 확인하세요`))
    function fail(e: Error) {
      script.remove()
      loading = null // 다음에 다시 시도할 수 있게
      reject(e)
    }
    document.head.appendChild(script)
  })
  return loading
}
