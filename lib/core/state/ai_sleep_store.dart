import 'dart:async';
import 'dart:convert';

import '../ai/ai_client.dart';
import 'akiba_settings.dart';

/// Veille des modèles IA branchée sur les réglages persistants.
///
/// Le client IA repart d'une carte vide à chaque lancement ; cette mémoire lui
/// rend les modèles encore en veille, pour qu'une relance ne sollicite pas de
/// nouveau un modèle qui vient d'échouer deux fois.
class SettingsAiSleepStore implements AiSleepStore {
  SettingsAiSleepStore(this._settings) {
    _restore();
  }

  final AkibaSettings _settings;
  final Map<String, DateTime> _sleeping = <String, DateTime>{};

  /// Rend la veille persistante active pour tous les clients créés ensuite.
  static void attach(AkibaSettings settings) {
    AiSleepStore.instance = SettingsAiSleepStore(settings);
  }

  void _restore() {
    final String raw = _settings.raw('ai_model_sleeping');
    if (raw.trim().isEmpty) return;
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return;
    }
    if (decoded is! Map) return;
    decoded.forEach((Object? key, Object? value) {
      if (key is! String || value is! String) return;
      final DateTime? until = DateTime.tryParse(value);
      if (until != null) _sleeping[key] = until;
    });
  }

  @override
  Map<String, DateTime> read() => Map<String, DateTime>.of(_sleeping);

  @override
  void write(Map<String, DateTime> sleeping) {
    _sleeping
      ..clear()
      ..addAll(sleeping);
    // La veille ne change qu'à quelques reprises par session : une écriture
    // par changement suffit. Un échec de stockage ne bloque jamais l'appel.
    unawaited(
      _settings.set(
        'ai_model_sleeping',
        jsonEncode(<String, String>{
          for (final MapEntry<String, DateTime> entry in sleeping.entries)
            entry.key: entry.value.toUtc().toIso8601String(),
        }),
      ),
    );
  }
}
