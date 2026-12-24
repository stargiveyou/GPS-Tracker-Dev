// 설명 본문(마크다운)을 소리 내어 읽을 글로 바꾼다 (M6 D1, 리더 결정 2026-12-14: 본문만, 마크다운 기호는 빼고 읽는다).
//
// 순수 함수만 둔다 (테스트: test/ui/speech_text_test.dart).
//   - 제목(#), 강조(* _ ** __ ~~), 인라인 코드(`), 코드 블록(```), 인용(>), 목록 기호(- * + 1.), 가로줄(---),
//     표 구분 줄(|---|), HTML 태그를 뺀다. 표의 칸은 쉼표로 잇는다.
//   - 링크 [글](주소)는 글만 읽는다. 사진 ![설명](주소)과 주소(http..., <http...>)는 읽지 않는다.
//   - 백슬래시로 막은 기호(\*)는 기호 그대로 둔다.
//   - 제목·목록 항목처럼 문장 끝 기호가 없는 줄은 끝에 마침표를 붙여 엔진이 쉬어 읽게 한다.
//   - 문단 안의 줄바꿈은 띄어쓰기로, 문단 사이는 줄바꿈 하나로 잇는다.
// 지점 좌표나 사용자 위치는 다루지 않는다.

/// 백슬래시로 막은 기호를 잠시 바꿔 둘 문자 (유니코드 사용자 영역). 원래 글에는 거의 나오지 않는다.
const _escapeBase = 0xE000;
const _escapable = r'\`*_{}[]()#+-.!>~|<';

/// 마크다운 본문 → 읽을 글. 읽을 것이 없으면 빈 문자열.
String markdownToSpeech(String markdown) {
  var text = markdown.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  // 1. 백슬래시로 막은 기호를 감춘다 (아래 규칙이 지우지 않게).
  text = text.replaceAllMapped(RegExp(r'\\([\\`*_{}\[\]()#+\-.!>~|<])'), (m) {
    return String.fromCharCode(_escapeBase + _escapable.indexOf(m[1]!));
  });
  // 2. 코드 블록(``` 또는 ~~~)은 통째로 뺀다 (읽어도 뜻이 없다).
  text = text.replaceAll(RegExp(r'^[ \t]*(```|~~~)[^\n]*\n[\s\S]*?^[ \t]*\1[^\n]*$', multiLine: true), '');
  // 3. HTML 주석과 태그.
  text = text.replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');
  text = text.replaceAll(RegExp(r'<https?://[^>\s]*>'), '');
  text = text.replaceAll(RegExp(r'</?[A-Za-z][^<>\n]*>'), '');

  final blocks = <String>[];
  final paragraph = <String>[];
  void flushParagraph() {
    if (paragraph.isEmpty) return;
    blocks.add(paragraph.join(' '));
    paragraph.clear();
  }

  for (var line in text.split('\n')) {
    line = line.trim();
    if (line.isEmpty) {
      flushParagraph();
      continue;
    }
    // 가로줄, 표 구분 줄, setext 제목 밑줄(=== ---).
    if (RegExp(r'^([-*_=]\s*){3,}$').hasMatch(line) || RegExp(r'^\|?(\s*:?-+:?\s*\|)+\s*:?-*:?\s*\|?$').hasMatch(line)) {
      flushParagraph();
      continue;
    }
    // 인용 기호 (여러 겹).
    line = line.replaceFirst(RegExp(r'^(>\s*)+'), '');
    var standalone = false;
    final heading = RegExp(r'^#{1,6}\s+(.*?)\s*#*$').firstMatch(line);
    if (heading != null) {
      line = heading[1]!;
      standalone = true;
    } else {
      final item = RegExp(r'^([-*+]|\d{1,9}[.)])\s+(\[[ xX]\]\s+)?(.*)$').firstMatch(line);
      if (item != null) {
        line = item[3]!;
        standalone = true;
      } else if (line.startsWith('|') || '|'.allMatches(line).length >= 2) {
        // 표의 한 줄: 칸을 쉼표로 잇는다.
        final cells = line.split('|').map((c) => c.trim()).where((c) => c.isNotEmpty).toList();
        line = cells.join(', ');
        standalone = true;
      }
    }
    line = _inline(line);
    if (line.isEmpty) continue;
    if (standalone) {
      flushParagraph();
      blocks.add(_endSentence(line));
    } else {
      paragraph.add(line);
    }
  }
  flushParagraph();

  // 4. 감춘 기호를 되돌린다.
  return blocks
      .join('\n')
      .replaceAllMapped(RegExp('[-]'), (m) => _escapable[m[0]!.codeUnitAt(0) - _escapeBase])
      .trim();
}

/// 줄 안의 마크다운: 사진, 링크, 주소, 코드, 강조.
String _inline(String s) {
  s = s.replaceAll(RegExp(r'!\[[^\]]*\]\([^)]*\)'), ''); // 사진
  s = s.replaceAll(RegExp(r'!\[[^\]]*\]\[[^\]]*\]'), ''); // 참조식 사진
  s = s.replaceAllMapped(RegExp(r'\[([^\]]*)\]\([^)]*\)'), (m) => m[1]!); // 링크 → 글
  s = s.replaceAllMapped(RegExp(r'\[([^\]]*)\]\[[^\]]*\]'), (m) => m[1]!); // 참조식 링크
  if (RegExp(r'^\[[^\]]+\]:\s*\S+').hasMatch(s)) return ''; // 참조 정의 줄
  s = s.replaceAll(RegExp(r'(https?://|www\.)\S+'), ''); // 맨 주소
  s = s.replaceAllMapped(RegExp(r'`+([^`]*)`+'), (m) => m[1]!); // 인라인 코드
  s = s.replaceAllMapped(RegExp(r'(\*\*|__)(.+?)\1'), (m) => m[2]!); // 굵게
  s = s.replaceAllMapped(RegExp(r'~~(.+?)~~'), (m) => m[1]!); // 취소선
  s = s.replaceAllMapped(RegExp(r'(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?![\w*])'), (m) => m[1]!); // 기울임 *
  s = s.replaceAllMapped(RegExp(r'(?<![\w_])_(?!\s)(.+?)(?<!\s)_(?![\w_])'), (m) => m[1]!); // 기울임 _
  s = s.replaceAll(RegExp(r'[*_~`#]{2,}'), ''); // 짝이 맞지 않고 남은 기호 덩어리
  return s.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
}

/// 문장 끝 기호가 없으면 마침표를 붙인다.
String _endSentence(String s) => RegExp(r'[.?!…。:;,)\]"”’]$').hasMatch(s) ? s : '$s.';

/// 읽을 글을 [maxChars] 이하 덩어리로 나눈다. 문단 → 문장 → 띄어쓰기 순으로 자른다. 짧은 문단은 합친다.
List<String> splitForSpeech(String text, {required int maxChars}) {
  assert(maxChars > 0);
  final pieces = <String>[];
  for (final para in text.split('\n')) {
    final p = para.trim();
    if (p.isEmpty) continue;
    if (p.length <= maxChars) {
      pieces.add(p);
      continue;
    }
    for (final sentence in p.split(RegExp(r'(?<=[.?!…。])\s+'))) {
      var s = sentence.trim();
      while (s.length > maxChars) {
        var cut = s.lastIndexOf(' ', maxChars);
        if (cut <= 0) cut = maxChars; // 띄어쓰기가 없으면 글자 수로 자른다
        pieces.add(s.substring(0, cut).trim());
        s = s.substring(cut).trim();
      }
      if (s.isNotEmpty) pieces.add(s);
    }
  }
  // 이어 붙여도 한도 안이면 합친다 (덩어리 사이 쉼을 줄인다).
  final chunks = <String>[];
  for (final p in pieces) {
    if (chunks.isNotEmpty && chunks.last.length + 1 + p.length <= maxChars) {
      chunks[chunks.length - 1] = '${chunks.last}\n$p';
    } else {
      chunks.add(p);
    }
  }
  return chunks;
}
