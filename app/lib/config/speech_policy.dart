// 음성 안내(TTS)에 쓰는 앱 설정 값 (판정 상수가 아니다. M4 C4, 리더 결정: 숫자는 lib/config 아래 정책 파일에 둔다).
class SpeechPolicy {
  const SpeechPolicy._();

  /// 읽을 언어 (BCP-47). 기기에 이 언어 음성이 없으면 음성 없이 알림만 띄운다.
  static const language = 'ko-KR';

  /// 말하기 속도 (flutter_tts 기준 0.0~1.0, 0.5가 플랫폼 보통 속도). 운전 중 알아듣기 쉽게 보통 속도로 둔다.
  static const speechRate = 0.5;

  /// 음량 (0.0~1.0). 기기 음량을 그대로 따르도록 최대로 둔다.
  static const volume = 1.0;

  /// TTS 엔진 초기화(언어 확인 포함)를 기다리는 시간. 넘으면 이번 실행에서는 음성 없이 간다.
  static const initTimeout = Duration(seconds: 5);

  /// 문구 하나를 읽는 데 기다리는 최대 시간. 끝 신호가 오지 않아도 다음 문구로 넘어간다 (줄이 멈추지 않게).
  static const utteranceTimeout = Duration(seconds: 30);

  /// 엔진 초기화가 failed(한국어 음성 없음은 제외)일 때 다시 준비하기까지 기다리는 시간. 한 번만 다시 한다.
  /// 부팅 직후 TTS 서비스 연결이 늦는 경우를 위해, 지난 뒤 처음 오는 문구에서 다시 준비한다.
  static const initRetryDelay = Duration(minutes: 1);

  /// 엔진 stop()을 기다리는 시간. 헤드리스가 멈출 때 위치 서비스 중지 요청을 늦추지 않게 한다.
  static const stopTimeout = Duration(seconds: 2);

  // ---- 설명 본문 재생 (M6 D1, 화면 엔진) ----

  /// 본문을 한 번에 엔진에 넘기는 최대 글자 수. 긴 본문은 문단·문장 경계에서 나눠 차례로 읽는다.
  /// Android TextToSpeech의 입력 한도(getMaxSpeechInputLength, 보통 4000자)보다 훨씬 작게 두고, 멈춤 요청이
  /// 한 덩어리 안에서 바로 먹히도록 한 덩어리가 1분 안쪽(보통 속도 한국어 기준)이 되게 한다.
  static const bodyChunkMaxChars = 300;

  /// 본문 한 덩어리를 읽는 데 기다리는 최대 시간. [bodyChunkMaxChars]를 보통 속도로 읽는 시간보다 넉넉히 길다.
  /// 넘으면 엔진을 멈추고 재생을 끝낸다 (끝 신호가 오지 않아 버튼이 '멈춤'으로 남지 않게).
  static const bodyUtteranceTimeout = Duration(minutes: 2);

  /// 재생 버튼의 주행 판단에 쓰는 센서 속도의 유효 시간. 헤드리스가 넘긴 마지막 위치가 이보다 오래됐으면
  /// 속도를 모르는 것으로 본다 (isDrivingForDisplay: 모르면 주행 중). 투어 구역 안에서는 위치가 1초마다 온다.
  static const bodySpeedMaxAge = Duration(seconds: 10);
}
