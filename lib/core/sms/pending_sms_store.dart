import 'dart:convert';

import '../../data/akiba_store.dart';

/// Un SMS financier détecté mais **pas encore confirmé**.
///
/// Le texte brut est conservé dans la table `settings` de la base chiffrée
/// (SQLCipher) : il n'existe donc jamais en clair sur le disque, et il survit à
/// une notification effacée ou à une application quittée sans validation.
class PendingSms {
  const PendingSms({
    required this.id,
    required this.body,
    required this.receivedAt,
  });

  final String id;

  /// Texte d'origine du SMS (jamais affiché tel quel dans l'interface).
  final String body;

  final DateTime receivedAt;

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'body': body,
    'at': receivedAt.toUtc().toIso8601String(),
  };

  static PendingSms? fromJson(Object? json) {
    if (json is! Map) return null;
    final Object? id = json['id'];
    final Object? body = json['body'];
    if (id is! String || body is! String || body.trim().isEmpty) return null;
    return PendingSms(
      id: id,
      body: body,
      receivedAt:
          DateTime.tryParse('${json['at'] ?? ''}')?.toLocal() ?? DateTime.now(),
    );
  }
}

/// File persistante des extractions SMS en attente de confirmation.
///
/// Règles :
/// - au plus [maxItems] entrées, les plus récentes d'abord ;
/// - un même texte n'est jamais enregistré deux fois ;
/// - au-delà de [maxAge] jours, une entrée est oubliée (elle n'a plus de sens
///   comptable et occuperait la file indéfiniment) ;
/// - aucune écriture si la base est indisponible (repli silencieux).
abstract final class PendingSmsStore {
  /// Clé de la table `settings` (donc dans la base chiffrée).
  static const String settingsKey = 'pending_sms_queue';

  static const int maxItems = 20;

  static const Duration maxAge = Duration(days: 7);

  static Future<List<PendingSms>> load(
    AkibaStore store, {
    DateTime? now,
  }) async {
    final DateTime reference = now ?? DateTime.now();
    List<PendingSms> items;
    try {
      items = _decode(await store.setting(settingsKey));
    } catch (_) {
      return const <PendingSms>[];
    }
    return items
        .where(
          (PendingSms item) => reference.difference(item.receivedAt) <= maxAge,
        )
        .toList(growable: false);
  }

  /// Ajoute un SMS détecté ; renvoie la file à jour.
  ///
  /// Un texte déjà présent (même à un espace près) n'est pas dupliqué : le
  /// récepteur Android peut livrer deux fois le même message lors d'un
  /// changement de configuration.
  static Future<List<PendingSms>> add(
    AkibaStore store,
    String body, {
    DateTime? receivedAt,
  }) async {
    final String text = body.trim();
    if (text.isEmpty) return load(store);
    final DateTime stamp = receivedAt ?? DateTime.now();
    List<PendingSms> items = await load(store, now: stamp);
    final bool known = items.any((PendingSms item) => item.body.trim() == text);
    if (!known) {
      items = <PendingSms>[
        PendingSms(
          id: 'sms-${stamp.microsecondsSinceEpoch}-${text.length}',
          body: text,
          receivedAt: stamp,
        ),
        ...items,
      ];
      if (items.length > maxItems) items = items.sublist(0, maxItems);
      await _write(store, items);
    }
    return items;
  }

  /// Retire une entrée traitée (validée ou ignorée) ; renvoie la file à jour.
  static Future<List<PendingSms>> remove(AkibaStore store, String id) async {
    final List<PendingSms> items = <PendingSms>[
      for (final PendingSms item in await load(store))
        if (item.id != id) item,
    ];
    await _write(store, items);
    return items;
  }

  /// Vide la file (suppression de compte, tests).
  static Future<void> clear(AkibaStore store) async {
    await _write(store, const <PendingSms>[]);
  }

  static Future<void> _write(AkibaStore store, List<PendingSms> items) async {
    try {
      await store.setSetting(
        settingsKey,
        jsonEncode(<Object?>[
          for (final PendingSms item in items) item.toJson(),
        ]),
      );
    } catch (_) {
      // Base absente : la file reste en mémoire de session uniquement.
    }
  }

  static List<PendingSms> _decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return <PendingSms>[];
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is! List) return <PendingSms>[];
      return <PendingSms>[
        for (final Object? item in decoded)
          if (PendingSms.fromJson(item) case final PendingSms sms) sms,
      ];
    } catch (_) {
      return <PendingSms>[];
    }
  }
}
