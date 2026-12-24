// 설명 본문(마크다운) → 읽을 글 (M6 D1, lib/ui/speech_text.dart). 리더 결정: 본문만, 마크다운 기호는 빼고 읽는다.
import 'package:flutter_test/flutter_test.dart';
import 'package:proximity_guide/config/speech_policy.dart';
import 'package:proximity_guide/ui/speech_text.dart';

void main() {
  group('markdownToSpeech', () {
    test('제목·강조·인라인 코드 기호를 빼고, 제목 끝에 마침표를 붙여 쉬어 읽게 한다', () {
      expect(
        markdownToSpeech('# 홍성 *역사* 관\n\n**조선 시대**에 지은 `객사` 건물입니다.'),
        '홍성 역사 관.\n조선 시대에 지은 객사 건물입니다.',
      );
      expect(markdownToSpeech('## 둘째 제목 ##'), '둘째 제목.');
      expect(markdownToSpeech('__굵게__ 와 _기울임_ 과 ~~취소~~'), '굵게 와 기울임 과 취소');
    });

    test('문단 안의 줄바꿈은 띄어쓰기, 문단 사이는 줄바꿈 하나', () {
      expect(markdownToSpeech('첫 줄\n이어지는 줄\n\n\n둘째 문단'), '첫 줄 이어지는 줄\n둘째 문단');
      expect(markdownToSpeech('윈도 줄바꿈\r\n이어짐'), '윈도 줄바꿈 이어짐');
    });

    test('목록 기호(- * + 1. 1) 체크박스)를 빼고 항목마다 문장으로', () {
      expect(
        markdownToSpeech('- 하나\n* 둘이요.\n+ 셋\n1. 넷\n2) 다섯\n- [x] 여섯'),
        '하나.\n둘이요.\n셋.\n넷.\n다섯.\n여섯.',
      );
    });

    test('링크는 글만, 사진과 주소는 읽지 않는다', () {
      expect(markdownToSpeech('자세한 것은 [군청 누리집](https://example.org/a_b)을 보세요.'), '자세한 것은 군청 누리집을 보세요.');
      expect(markdownToSpeech('![정문 사진](/media/a.jpg)\n\n정문입니다.'), '정문입니다.');
      expect(markdownToSpeech('주소 https://example.org/x?y=1 와 <https://example.org> 끝'), '주소 와 끝');
      expect(markdownToSpeech('[참조 링크][1]\n\n[1]: https://example.org'), '참조 링크');
    });

    test('인용·가로줄·코드 블록·HTML을 뺀다', () {
      expect(markdownToSpeech('> 옛 기록에 따르면\n> 이렇다.'), '옛 기록에 따르면 이렇다.');
      expect(markdownToSpeech('앞\n\n---\n\n뒤'), '앞\n뒤');
      expect(markdownToSpeech('앞\n\n```dart\nprint(1);\n```\n\n뒤'), '앞\n뒤');
      expect(markdownToSpeech('<b>굵은</b> 글<br>과 <!-- 메모 --> 끝'), '굵은 글과 끝');
    });

    test('표: 구분 줄은 빼고 칸을 쉼표로 잇는다', () {
      expect(markdownToSpeech('| 이름 | 시대 |\n| --- | :---: |\n| 객사 | 조선 |'), '이름, 시대.\n객사, 조선.');
    });

    test('백슬래시로 막은 기호는 기호 그대로 남긴다', () {
      expect(markdownToSpeech(r'별표 \*하나\* 와 \# 기호'), '별표 *하나* 와 # 기호');
    });

    test('곱셈·밑줄이 낱말 안에 있으면 지우지 않는다', () {
      expect(markdownToSpeech('3*4 크기, 파일_이름'), '3*4 크기, 파일_이름');
    });

    test('읽을 것이 없으면 빈 문자열 (버튼을 두지 않는다)', () {
      expect(markdownToSpeech(''), '');
      expect(markdownToSpeech('   \n\n'), '');
      expect(markdownToSpeech('![사진만](/media/a.jpg)\n\n---'), '');
    });
  });

  group('splitForSpeech', () {
    test('짧은 문단은 한 덩어리로 합친다', () {
      expect(splitForSpeech('하나.\n둘.\n셋.', maxChars: 100), ['하나.\n둘.\n셋.']);
    });

    test('한도를 넘으면 문단 → 문장 → 띄어쓰기 순으로 자르고, 덩어리는 모두 한도 이하', () {
      final long = List.filled(30, '조선 시대 객사 건물입니다.').join(' ');
      final chunks = splitForSpeech('첫 문단.\n$long', maxChars: 60);
      expect(chunks.length, greaterThan(5));
      for (final c in chunks) {
        expect(c.length, lessThanOrEqualTo(60));
      }
      expect(chunks.join(' ').replaceAll('\n', ' ').replaceAll(RegExp(r'\s+'), ' '),
          '첫 문단. $long'.replaceAll(RegExp(r'\s+'), ' '),
          reason: '자르기만 하고 글은 잃지 않는다');
    });

    test('띄어쓰기 없는 긴 글도 한도로 자른다', () {
      final chunks = splitForSpeech('가' * 25, maxChars: 10);
      expect(chunks, ['가' * 10, '가' * 10, '가' * 5]);
    });

    test('정책 한도는 Android TTS 입력 한도(4000자)보다 훨씬 작다', () {
      expect(SpeechPolicy.bodyChunkMaxChars, lessThan(4000));
      expect(SpeechPolicy.bodyChunkMaxChars, greaterThan(0));
    });
  });
}
