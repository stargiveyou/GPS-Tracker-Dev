// contracts/rules.json(판정 상수 원본, 리더만 수정)을 app/assets/rules.json으로 복사한다.
//
// 사용법 (app/ 에서): dart run tool/sync_rules.dart
//
// 앱은 번들에 넣은 assets/rules.json만 읽는다. 원본과 사본이 바이트 단위로 같은지는
// test/rules_sync_test.dart가 확인한다.
import 'dart:io';

const sourcePath = '../contracts/rules.json';
const targetPath = 'assets/rules.json';

void main() {
  final source = File(sourcePath);
  if (!source.existsSync()) {
    stderr.writeln('원본이 없습니다: $sourcePath (app/ 폴더에서 실행하세요)');
    exitCode = 1;
    return;
  }
  final bytes = source.readAsBytesSync();
  final target = File(targetPath);
  if (target.existsSync() && _same(target.readAsBytesSync(), bytes)) {
    stdout.writeln('이미 같습니다: $targetPath');
    return;
  }
  target.parent.createSync(recursive: true);
  target.writeAsBytesSync(bytes, flush: true);
  stdout.writeln('복사했습니다: $sourcePath -> $targetPath (${bytes.length} 바이트)');
}

bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
