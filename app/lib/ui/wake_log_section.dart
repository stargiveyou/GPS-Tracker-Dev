// 디버그 화면의 깨우기 기록과 시험 구역 버튼 (디버그 빌드 전용).
// 부르는 쪽(debug_screen.dart)이 `if (kDebugMode)`로 감싸 릴리스 빌드에는 이 위젯이 들어가지 않는다.
// 기록에는 좌표가 없다 (시각, 원인, 정확도, 속도, 구역 중심까지 거리, 판정 이벤트 종류, 지점 번호와 그 지점까지 거리).
// 'CSV로 내보내기'(M6 D4)는 공유 시트로만 보낸다 (wake_log_export.dart). 서버로 보내지 않는다.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../background/wake_log.dart';
import 'wake_log_export.dart';

class WakeLogSection extends StatefulWidget {
  const WakeLogSection({
    super.key,
    required this.log,
    this.export = _exportToShareSheet,
    this.cleanup = cleanupWakeLogExportsInTemp,
  });

  final WakeLog log;

  /// CSV를 만들어 공유 시트로 보내고 기록 수를 돌려준다 (테스트에서 바꾼다).
  final Future<int> Function(WakeLog log) export;

  /// 앞서 내보낸 임시 파일 정리. 화면을 열 때 한 번 부른다 (테스트에서 바꾼다).
  final Future<void> Function() cleanup;

  static Future<int> _exportToShareSheet(WakeLog log) => exportWakeLog(log: log);

  @override
  State<WakeLogSection> createState() => _WakeLogSectionState();
}

class _WakeLogSectionState extends State<WakeLogSection> with AutomaticKeepAliveClientMixin {
  List<WakeLogEntry> _entries = [];
  String? _message;
  bool _busy = false;

  /// 목록을 스크롤해도 상태를 지키고, 정리(cleanup)가 화면을 열 때 한 번만 돌게 한다. 스크롤로 다시 만들어질 때마다
  /// 지우면 받는 앱이 아직 읽는 사본을 지울 수 있다.
  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    unawaited(widget.cleanup());
    _reload();
  }

  Future<void> _reload() async {
    final e = await widget.log.load();
    if (mounted) setState(() => _entries = e.reversed.toList());
  }

  Future<void> _registerHere(AppState app) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final acc = await app.registerTestZoneHere();
      _message = '시험 구역을 지금 위치 중심(반경 ${app.rules!.tourZoneMarginM.round()}m)으로 등록했습니다. '
          '위치 정확도 ${acc.round()}m. 좌표는 저장하지 않습니다.';
    } on Object catch (e) {
      _message = '등록 실패: $e';
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _exportCsv() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final n = await widget.export(widget.log);
      _message = '내보내기를 마쳤습니다 (기록 $n건, 좌표 없음).';
    } on Object catch (e) {
      _message = '내보내기 실패: ${e.runtimeType}';
    }
    if (mounted) setState(() => _busy = false);
  }

  static String _spot(WakeSpotEvent s) =>
      '${s.codes.join('/')} ${s.event}${s.distanceM == null ? '' : ' ${s.distanceM!.round()}m'}';

  String _line(WakeLogEntry e) => [
        if (e.accuracyM != null) '정확도 ${e.accuracyM!.round()}m',
        if (e.speedMps != null) '속도 ${(e.speedMps! * 3.6).toStringAsFixed(0)}km/h',
        if (e.zoneDistanceM != null) '구역 중심 ${e.zoneDistanceM!.round()}m',
        if (e.precise == false) '대략적 위치',
        if (e.events.isNotEmpty) e.events.join(', '),
        if (e.spots.isNotEmpty) '지점 ${e.spots.map(_spot).join(', ')}',
        if (e.note != null) e.note!,
      ].join(' · ');

  @override
  Widget build(BuildContext context) {
    super.build(context); // AutomaticKeepAliveClientMixin
    final app = AppScope.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: FilledButton.tonal(
            onPressed: _busy || app.platform == null ? null : () => _registerHere(app),
            child: const Text('시험 구역을 지금 위치 근처로 등록'),
          ),
        ),
        if (_message != null) Padding(padding: const EdgeInsets.all(16), child: Text(_message!)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(children: [
            Expanded(child: OutlinedButton(onPressed: _reload, child: const Text('기록 새로 읽기'))),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                onPressed: () async {
                  await widget.log.clear();
                  await _reload();
                },
                child: const Text('기록 지우기'),
              ),
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: OutlinedButton(
            key: const ValueKey('wake-log-export'),
            onPressed: _busy || _entries.isEmpty ? null : _exportCsv,
            child: const Text('CSV로 내보내기'),
          ),
        ),
        if (_entries.isEmpty) const ListTile(dense: true, title: Text('(기록 없음)')),
        for (final e in _entries)
          ListTile(
            dense: true,
            title: Text('${e.at.toLocal().toString().substring(0, 19)}  ${e.cause.wire}'),
            subtitle: Text(_line(e)),
          ),
      ],
    );
  }
}
