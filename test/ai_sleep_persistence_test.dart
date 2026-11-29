import 'dart:async';

import 'package:akiba/core/ai/ai_client.dart';
import 'package:akiba/core/ai/ai_model_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const List<AiModel> models = <AiModel>[
    AiModel(id: 'm1', label: 'Un'),
    AiModel(id: 'm2', label: 'Deux'),
  ];

  Future<String> failingOnce({
    required String modelId,
    required String prompt,
    required Duration timeout,
  }) async {
    if (modelId == 'm1') throw TimeoutException('lent');
    return 'ok';
  }

  test('la veille est relue par un nouveau client', () async {
    final DateTime fixed = DateTime(2026, 11, 29, 8);
    final MemoryAiSleepStore store = MemoryAiSleepStore();

    final AkibaAiClient first = AkibaAiClient(
      models: models,
      now: () => fixed,
      sleepStore: store,
      transport: failingOnce,
    );
    await first.generate(task: AiTask.quickEntry, prompt: 'a');
    await first.generate(task: AiTask.quickEntry, prompt: 'b');
    expect(store.read().containsKey('m1'), isTrue);

    // Nouveau client (relance de l'application) : m1 reste en veille.
    final AkibaAiClient second = AkibaAiClient(
      models: models,
      now: () => fixed.add(const Duration(minutes: 2)),
      sleepStore: store,
      transport: failingOnce,
    );
    expect(second.isSleeping('m1'), isTrue);
    expect(second.chain.map((AiModel m) => m.id), <String>['m2']);
  });

  test('la veille expirée est effacée du stockage', () async {
    final DateTime fixed = DateTime(2026, 11, 29, 8);
    final MemoryAiSleepStore store = MemoryAiSleepStore()
      ..write(<String, DateTime>{
        'm1': fixed.add(const Duration(minutes: 10)),
      });

    final AkibaAiClient client = AkibaAiClient(
      models: models,
      now: () => fixed.add(const Duration(minutes: 11)),
      sleepStore: store,
      transport: failingOnce,
    );

    expect(client.isSleeping('m1'), isFalse);
    expect(store.read(), isEmpty);
  });
}
