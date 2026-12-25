// 깨우기 기록 CSV 내보내기 (M6 D4, 디버그 빌드 전용). 화면 엔진에서만 쓴다 (share_plus는 헤드리스에 등록하지 않는다).
//
// 임시 파일: 앱 임시 폴더/wake_log_export/wake_log_<시각>.csv에 쓰고 공유 시트에 넘긴다. 공유가 끝나면(share가
// 돌아오면: 사용자가 대상을 고르거나 닫음) 바로 지운다. 실패해도 지운다(finally).
// Android share_plus는 넘긴 파일을 임시 폴더/share_plus/에 복사해 그 사본을 받는 앱에 준다. 받는 앱이 늦게 읽을 수 있어
// 바로 지우지 않고, 다음 내보내기 때(share_plus가 폴더를 비움, 우리도 지움)·디버그 화면을 열 때·앱 시작 때(디버그 빌드)
// [cleanupWakeLogExports]가 지운다. iOS는 경로를 그대로 쓰고(복사 없음) 공유 창이 닫힌 뒤 돌아온다.
// 서버로 보내지 않는다. 좌표는 없다 (wake_log_csv.dart).
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../background/wake_log.dart';
import '../background/wake_log_csv.dart';
import '../config/debug_log_policy.dart';

/// 파일 하나를 공유 시트로 보낸다. 끝나면(대상을 고르거나 닫으면) 돌아온다.
typedef ShareFile = Future<void> Function(String path);

Future<void> sharePlusFile(String path) async {
  await SharePlus.instance.share(ShareParams(
    files: [XFile(path, mimeType: 'text/csv')],
    subject: '깨우기 기록 (디버그, 좌표 없음)',
  ));
}

Future<Directory> appTempDir() => getTemporaryDirectory();

bool _isExportFile(FileSystemEntity f) {
  final name = f.uri.pathSegments.isEmpty ? '' : f.uri.pathSegments.last;
  return f is File && name.startsWith(DebugLogPolicy.exportFilePrefix) && name.endsWith(DebugLogPolicy.exportFileExt);
}

/// 남은 내보내기 파일을 지운다 (우리 폴더, share_plus 사본 폴더의 우리 파일만). 지운 개수. 던지지 않는다.
Future<int> cleanupWakeLogExports(Directory temp) async {
  var n = 0;
  for (final sub in [DebugLogPolicy.exportDirName, DebugLogPolicy.sharePlusCacheDirName]) {
    final dir = Directory('${temp.path}/$sub');
    try {
      if (!await dir.exists()) continue;
      await for (final f in dir.list()) {
        if (_isExportFile(f)) {
          await f.delete();
          n++;
        }
      }
      if (sub == DebugLogPolicy.exportDirName && await dir.list().isEmpty) await dir.delete();
    } on Object {
      // 다음 번에 다시 지운다.
    }
  }
  return n;
}

/// 디버그 화면을 열 때·앱 시작 때 부르는 정리. 임시 폴더를 못 얻어도 던지지 않는다.
Future<void> cleanupWakeLogExportsInTemp({Future<Directory> Function() tempDir = appTempDir}) async {
  try {
    await cleanupWakeLogExports(await tempDir());
  } on Object {
    // 다음 번에 다시 지운다.
  }
}

String _stamp(DateTime t) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${t.year}${two(t.month)}${two(t.day)}_${two(t.hour)}${two(t.minute)}${two(t.second)}';
}

/// 기록을 CSV로 만들어 공유 시트로 보낸다. 기록 수를 돌려준다 (사용자가 공유를 닫았는지는 보지 않는다).
/// 임시 파일은 [share]가 돌아오면 지운다.
Future<int> exportWakeLog({
  required WakeLog log,
  ShareFile share = sharePlusFile,
  Future<Directory> Function() tempDir = appTempDir,
  DateTime Function() now = DateTime.now,
}) async {
  final entries = await log.load();
  final temp = await tempDir();
  await cleanupWakeLogExports(temp);
  final dir = Directory('${temp.path}/${DebugLogPolicy.exportDirName}');
  await dir.create(recursive: true);
  final file = File('${dir.path}/${DebugLogPolicy.exportFilePrefix}${_stamp(now())}${DebugLogPolicy.exportFileExt}');
  try {
    await file.writeAsBytes(wakeLogCsvBytes(entries), flush: true);
    await share(file.path);
  } finally {
    try {
      if (await file.exists()) await file.delete();
      if (await dir.exists() && await dir.list().isEmpty) await dir.delete();
    } on Object {
      // 다음 내보내기·디버그 화면 열기·앱 시작 때 cleanupWakeLogExports가 지운다.
    }
  }
  return entries.length;
}
