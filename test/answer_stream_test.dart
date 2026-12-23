import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:portable_ai_flutter/services/llm_service.dart';

void main() {
  Future<String> clean(List<String> tokens) =>
      LlmService.untilStopPattern(Stream.fromIterable(tokens)).join();

  group('untilStopPattern', () {
    test('does not repeat the end of the answer', () async {
      expect(await clean(['Paris is the capital.', '<|end|>']),
          'Paris is the capital.');
      expect(await clean(['Paris is the capital.', '<|user|>', 'More?']),
          'Paris is the capital.');
    });

    test('drops what follows the stop pattern', () async {
      expect(await clean(['Paris.<|end|>\n<|user|>\nAnd Rome?']), 'Paris.');
    });

    test('finds a stop pattern split over tokens', () async {
      final answer = 'A long answer. ' * 10;
      expect(await clean([answer, '<|', 'en', 'd|', '>', 'more']),
          answer.trimRight());
    });

    test('keeps the spaces inside a long answer', () async {
      final words = List.generate(200, (i) => 'word$i ');
      expect(await clean(words), words.join().trimRight());
    });

    test('ends the source at the stop pattern', () async {
      var cancelled = false;
      final source = StreamController<String>(
        onCancel: () => cancelled = true,
      );
      source.add('Done.</s>');
      expect(await LlmService.untilStopPattern(source.stream).join(), 'Done.');
      expect(cancelled, isTrue);
    });
  });

  group('stopBeforeCancel', () {
    test('asks the engine to stop and waits until it has', () async {
      var sourceCancelled = false;
      var stopCalled = false;
      final source = StreamController<int>(
        onCancel: () => sourceCancelled = true,
      );
      final subscription = LlmService.stopBeforeCancel(
        source.stream,
        () => stopCalled = true,
      ).listen((_) {});

      var ended = false;
      final cancel = subscription.cancel().then((_) => ended = true);
      await pumpEventQueue();
      expect(stopCalled, isTrue);
      expect(sourceCancelled, isFalse);
      expect(ended, isFalse);

      await source.close();
      await cancel;
      expect(ended, isTrue);
    });

    test('passes on events and errors', () async {
      final source = StreamController<int>()
        ..add(1)
        ..addError('failed')
        ..add(2);
      unawaited(source.close());
      final events = <Object>[];
      final done = Completer<void>();
      LlmService.stopBeforeCancel(source.stream, () {}).listen(
        events.add,
        onError: events.add,
        onDone: done.complete,
      );
      await done.future;
      expect(events, [1, 'failed', 2]);
    });
  });
}
