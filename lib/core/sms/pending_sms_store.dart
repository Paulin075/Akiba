import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../data/akiba_store.dart';
import '../../data/models/transaction_record.dart';
import 'sms_parser.dart';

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
///   comptable et occuperait la file indéfiniment) ; une entrée datée du futur
///   (horloge décalée) reste en revanche affichée ;
/// - aucune écriture si la base est indisponible (repli silencieux).
abstract final class PendingSmsStore {
  /// Clé de la table `settings` (donc dans la base chiffrée).
  static const String settingsKey = 'pending_sms_queue';
  static const String handledKeysSetting = 'handled_sms_keys';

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
    // Une date dans le futur (horloge décalée) n'invalide pas l'entrée : seule
    // l'ancienneté fait oublier un extrait.
    final List<PendingSms> active = items
        .where(
          (PendingSms item) =>
              reference.difference(item.receivedAt) <= maxAge,
        )
        .toList(growable: false);
    for (final PendingSms item in items) {
      if (!active.any((PendingSms candidate) => candidate.id == item.id)) {
        await markHandled(store, item.body);
      }
    }
    return active;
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
    // Toujours « maintenant » : une relecture datée (SMS de la boîte) ne doit
    // pas faire passer les entrées déjà en file pour des entrées futures, ni
    // les marquer comme traitées.
    List<PendingSms> items = await load(store);
    final String key = deduplicationKey(text);
    final Set<String> handled = await _handledKeys(store);
    bool known =
        handled.contains(key) ||
        items.any((PendingSms item) => deduplicationKey(item.body) == key);
    final String? reference = SmsParser.parseOne(text)?.reference;
    if (!known && reference != null) {
      try {
        final List<TransactionRecord> transactions = await store.transactions(
          limit: 10000,
        );
        known = transactions.any((TransactionRecord transaction) {
          final String note = (transaction.note ?? '').toUpperCase();
          return RegExp(
            '\\b${RegExp.escape(reference.toUpperCase())}\\b',
          ).hasMatch(note);
        });
      } catch (_) {
        // A newly detected SMS must still be reviewable if history is unavailable.
      }
      if (known) await markHandled(store, text);
    }
    if (!known) {
      items = <PendingSms>[
        PendingSms(
          id: 'sms-${stamp.microsecondsSinceEpoch}-${text.length}',
          body: text,
          receivedAt: stamp,
        ),
        ...items,
      ];
      if (items.length > maxItems) {
        for (final PendingSms discarded in items.skip(maxItems)) {
          await markHandled(store, discarded.body);
        }
        items = items.sublist(0, maxItems);
      }
      await _write(store, items);
    }
    return items;
  }

  /// Retire une entrée traitée (validée ou ignorée) ; renvoie la file à jour.
  static Future<List<PendingSms>> remove(AkibaStore store, String id) async {
    final List<PendingSms> current = await load(store);
    PendingSms? removed;
    for (final PendingSms item in current) {
      if (item.id == id) {
        removed = item;
        break;
      }
    }
    if (removed != null) await markHandled(store, removed.body);
    final List<PendingSms> items = <PendingSms>[
      for (final PendingSms item in current)
        if (item.id != id) item,
    ];
    await _write(store, items);
    return items;
  }

  /// Vide la file (suppression de compte, tests).
  static Future<void> clear(AkibaStore store) async {
    for (final PendingSms item in await load(store)) {
      await markHandled(store, item.body);
    }
    await _write(store, const <PendingSms>[]);
  }

  /// Cleared/confirmed/ignored messages stay handled without keeping their
  /// bodies. References are preferred; a digest is the fallback.
  static Future<void> markHandled(AkibaStore store, String body) async {
    final String key = deduplicationKey(body);
    final Set<String> keys = await _handledKeys(store);
    if (!keys.add(key)) return;
    final List<String> bounded = keys.toList(growable: false);
    await _writeHandledKeys(
      store,
      bounded.length <= 2000 ? bounded : bounded.sublist(bounded.length - 2000),
    );
  }

  static Future<bool> wasHandled(AkibaStore store, String body) async =>
      (await _handledKeys(store)).contains(deduplicationKey(body));

  static String deduplicationKey(String body) {
    final SmsDraft? draft = SmsParser.parseOne(body);
    final String? reference = draft?.reference?.trim().toUpperCase();
    if (reference != null && reference.isNotEmpty) {
      final String operator = (draft?.operator ?? 'unknown').toLowerCase();
      return 'ref:$operator:$reference';
    }
    final String normalized = body
        .toLowerCase()
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return 'body:${sha256.convert(utf8.encode(normalized))}';
  }

  static Future<Set<String>> _handledKeys(AkibaStore store) async {
    try {
      final String? raw = await store.setting(handledKeysSetting);
      final Object? decoded = raw == null ? null : jsonDecode(raw);
      return decoded is List ? decoded.whereType<String>().toSet() : <String>{};
    } catch (_) {
      return <String>{};
    }
  }

  static Future<void> _writeHandledKeys(
    AkibaStore store,
    List<String> keys,
  ) async {
    try {
      await store.setSetting(handledKeysSetting, jsonEncode(keys));
    } catch (_) {
      // Same fallback as the pending queue when storage is unavailable.
    }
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
