// A model's answer is heard as it comes, and says how far it is.

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/local_article_model.dart';

Map<String, dynamic> _reads(int processed, int total) => {
      'choices': [
        {
          'finish_reason': null,
          'index': 0,
          'delta': {'role': 'assistant', 'content': null},
        },
      ],
      'prompt_progress': {'total': total, 'cache': 0, 'processed': processed, 'time_ms': 1200},
    };

Map<String, dynamic> _says(String words) => {
      'choices': [
        {
          'finish_reason': null,
          'index': 0,
          'delta': {'content': words},
        },
      ],
    };

Map<String, dynamic> _ends(String why) => {
      'choices': [
        {'finish_reason': why, 'index': 0, 'delta': <String, dynamic>{}},
      ],
    };

void main() {
  test('it goes forward as the words are read, then as the answer is written', () {
    final parts = <double>[];
    final answer = ModelAnswer(most: 384, progress: parts.add);
    for (final read in [512, 1024, 1536, 2048, 2400]) {
      answer.hear(_reads(read, 2400));
    }
    final read = parts.last;
    expect(read, inInclusiveRange(0.6, 0.8), reason: 'writing it takes time too');
    for (final words in ['{"title"', ': "Bees', ' and', ' us"}']) {
      answer.hear(_says(words));
    }
    expect(parts.last, greaterThan(read));
    expect(parts.last, lessThan(1));
    answer.hear(_ends('stop'));
    expect(parts.last, 1);
    expect(parts, [...parts]..sort());
    expect(answer.whole(), {'title': 'Bees and us'});
  });

  test('a long answer does not say it is there before it is', () {
    var part = 0.0;
    final answer = ModelAnswer(most: 100, progress: (now) => part = now);
    answer.hear(_reads(300, 300));
    for (var i = 0; i < 100; i++) {
      answer.hear(_says('a'));
    }
    expect(part, inInclusiveRange(0.9, 0.98));
  });

  test('one cut off, unfinished or refused is no answer', () {
    final cut = ModelAnswer(most: 384)..hear(_says('{"title": "Be'));
    expect(cut.whole, throwsA(isA<LocalModelGone>()), reason: 'its writer went: it is asked again');
    final long = ModelAnswer(most: 384)
      ..hear(_says('{"title": "Be'))
      ..hear(_ends('length'));
    expect(long.whole, throwsStateError);
    expect(
      () => ModelAnswer(most: 384).hear({
        'error': {'code': 500, 'message': 'no room', 'type': 'server_error'},
      }),
      throwsStateError,
    );
  });
}
