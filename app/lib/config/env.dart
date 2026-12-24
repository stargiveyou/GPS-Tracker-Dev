// 환경 값. 빌드·실행 때 --dart-define-from-file=env.json 으로 받는다 (env.json은 커밋하지 않는다).
// 형식은 env.example.json 참고.
class Env {
  const Env._();

  /// ngrok 개발 도메인 (예: https://xxxx.ngrok-free.app). nginx가 /api, /media 로 나눈다.
  static const apiBaseUrl = String.fromEnvironment('API_BASE_URL');

  /// 카카오 네이티브 앱 키 (카카오맵 지도, 카카오내비). A4에서 쓴다.
  static const kakaoNativeAppKey = String.fromEnvironment('KAKAO_NATIVE_APP_KEY');

  static bool get hasApiBaseUrl => apiBaseUrl.isNotEmpty;
  static bool get hasKakaoKey => kakaoNativeAppKey.isNotEmpty;
}
