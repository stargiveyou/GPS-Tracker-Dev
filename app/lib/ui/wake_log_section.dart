// 디버그 화면의 깨우기 기록과 시험 구역 버튼 (디버그 빌드 전용).
// 부르는 쪽(debug_screen.dart)이 `if (kDebugMode)`로 감싸 릴리스 빌드에는 이 위젯이 들어가지 않는다.
// 기록에는 좌표가 없다 (시각, 원인, 정확도, 속도, 구역 중심까지 거리, 판정 이벤트 종류).
import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../background/wake_log.dart';

class WakeLogSection extends StatefulWidget {
  const WakeLogSection({super.key, required this.log});

  final WakeLog log;

  @override
  State<WakeLogSection> createState() => _WakeLogSectionState();
}

class _WakeLogSectionState extends State<WakeLogSection> {
  List<WakeLogEntry> _entries = [];
  String? _message;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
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

  String _line(WakeLogEntry e) => [
        if (e.accuracyM != null) '정확도 ${e.accuracyM!.round()}m',
        if (e.speedMps != null) '속도 ${(e.speedMps! * 3.6).toStringAsFixed(0)}km/h',
        if (e.zoneDistanceM != null) '구역 중심 ${e.zoneDistanceM!.round()}m',
        if (e.precise == false) '대략적 위치',
        if (e.events.isNotEmpty) e.events.join(', '),
        if (e.note != null) e.note!,
      ].join(' · ');

  @override
  Widget build(BuildContext context) {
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
