// 공통 HTTP 클라이언트. 앱의 모든 요청(API, /media 사진)은 이 클라이언트를 거친다.
//
// - 모든 요청에 `ngrok-skip-browser-warning: 1`을 붙인다 (ngrok 경고 페이지 대신 실제 응답).
// - 위치는 보내지 않는다. 앱이 서버에 보내는 것은 GET 요청과 If-None-Match뿐이다.
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../data/bundle.dart';

const ngrokSkipHeader = 'ngrok-skip-browser-warning';

/// 모든 요청에 ngrok 헤더를 붙이는 http.Client 감싸개.
class NgrokClient extends http.BaseClient {
  NgrokClient([http.Client? inner]) : _inner = inner ?? http.Client();
  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.headers[ngrokSkipHeader] = '1';
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}

class ApiException implements Exception {
  ApiException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;
  @override
  String toString() => 'ApiException($statusCode): $message';
}

class VersionInfo {
  const VersionInfo({required this.version, required this.minAppVersion});
  final int version;
  final String? minAppVersion;
}

/// GET /api/bundle 결과. notModified면 bundle이 null이다 (304).
class BundleResponse {
  const BundleResponse.updated(Bundle this.bundle) : notModified = false;
  const BundleResponse.notModified()
      : bundle = null,
        notModified = true;
  final Bundle? bundle;
  final bool notModified;
}

class ApiClient {
  ApiClient({required String baseUrl, http.Client? client})
      : _base = Uri.parse(baseUrl.endsWith('/') ? baseUrl : '$baseUrl/'),
        _http = NgrokClient(client);

  final Uri _base;
  final http.Client _http;

  Uri _uri(String path) => _base.resolve(path.startsWith('/') ? path.substring(1) : path);

  /// 사진 등 /media 아래 파일 주소.
  Uri mediaUri(String path) => _uri('media/${path.startsWith('/') ? path.substring(1) : path}');

  /// GET 하나. [abortTrigger]가 끝나면 진행 중인 요청을 취소한다 (http AbortableRequest, RequestAbortedException).
  Future<http.Response> _get(Uri uri, Map<String, String> headers, Future<void>? abortTrigger) async {
    final req = http.AbortableRequest('GET', uri, abortTrigger: abortTrigger)..headers.addAll(headers);
    return http.Response.fromStream(await _http.send(req));
  }

  /// [abortTrigger]가 끝나면 요청을 취소한다 (동기화 전체 시간 제한).
  Future<VersionInfo> getVersion({Future<void>? abortTrigger}) async {
    final res = await _get(_uri('/api/version'), {'Accept': 'application/json'}, abortTrigger);
    if (res.statusCode != 200) throw ApiException(_errorMessage(res), statusCode: res.statusCode);
    final j = _json(res);
    return VersionInfo(
      version: (j['version'] as num).toInt(),
      minAppVersion: j['min_app_version'] as String?,
    );
  }

  /// [etag]가 있으면 If-None-Match로 보낸다. 같은 버전이면 서버는 304를 준다.
  /// [abortTrigger]가 끝나면 요청을 취소한다 (동기화 전체 시간 제한).
  Future<BundleResponse> getBundle({String? etag, Future<void>? abortTrigger}) async {
    final res = await _get(
        _uri('/api/bundle'),
        {
          'Accept': 'application/json',
          'If-None-Match': ?etag,
        },
        abortTrigger);
    if (res.statusCode == 304) return const BundleResponse.notModified();
    if (res.statusCode != 200) throw ApiException(_errorMessage(res), statusCode: res.statusCode);
    return BundleResponse.updated(Bundle.fromJson(_json(res)));
  }

  /// /media 파일 받기 (사진 캐시용, A4 이후). [abortTrigger]가 끝나면 요청을 취소한다 (사진당 시간 제한).
  Future<http.Response> getMedia(String path, {Future<void>? abortTrigger}) =>
      _get(mediaUri(path), const {}, abortTrigger);

  void close() => _http.close();

  static Map<String, dynamic> _json(http.Response res) {
    try {
      return jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    } on FormatException {
      // ngrok 경고 페이지(HTML) 같은 것이 오면 여기로 온다.
      throw ApiException('JSON이 아닌 응답', statusCode: res.statusCode);
    }
  }

  static String _errorMessage(http.Response res) {
    try {
      final j = jsonDecode(utf8.decode(res.bodyBytes));
      if (j is Map && j['error'] is String) return j['error'] as String;
    } on FormatException {
      // 본문이 JSON이 아니면 상태 코드만 쓴다.
    }
    return 'HTTP ${res.statusCode}';
  }
}
