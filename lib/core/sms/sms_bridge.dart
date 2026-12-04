import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

/// Un lot de SMS financiers détectés par le récepteur Android.
///
/// Le natif dépose chaque SMS reconnu dans une file chiffrée
/// (`PendingSmsVault`, AES-256-GCM, clé du Keystore) : l'effacer ou ne jamais
/// toucher sa notification ne perd donc plus l'opération. Le texte n'est
/// conservé en clair nulle part sur le disque.
class SmsBatch {
  const SmsBatch({this.bodies = const <String>[], this.open = false});

  /// Textes à mettre dans la file de validation, du plus ancien au plus récent.
  final List<String> bodies;

  /// Vrai quand la personne a **touché la notification** : la page
  /// Notifications doit alors s'ouvrir. Une détection silencieuse (application
  /// ouverte dans une autre page) ne déplace pas l'écran, seule la pastille
  /// change.
  final bool open;

  static const SmsBatch empty = SmsBatch(bodies: <String>[], open: false);

  bool get isEmpty => bodies.isEmpty;
}

/// Pont entre le récepteur SMS Android et l'application Flutter.
///
/// Aucune écriture comptable n'est faite ici : les textes vont dans la file
/// « à confirmer », l'analyse Dart et la confirmation restent côté interface.
abstract final class SmsBridge {
  static const MethodChannel _method = MethodChannel('akiba/sms');
  static const EventChannel _events = EventChannel('akiba/sms_events');

  /// Le récepteur n'existe que sur Android.
  static bool get supported => !kIsWeb && Platform.isAndroid;

  /// Vide la file native (SMS reçus application fermée ou notification
  /// effacée) et dit si la page Notifications doit s'ouvrir.
  static Future<SmsBatch> consumePending() async {
    if (!supported) return SmsBatch.empty;
    try {
      final Object? raw = await _method.invokeMethod<Object?>(
        'consumePendingSms',
      );
      return _decode(raw);
    } on MissingPluginException {
      return SmsBatch.empty;
    } catch (_) {
      return SmsBatch.empty;
    }
  }

  /// Historique récent pour M13. Android exige READ_SMS, une permission
  /// restreinte que le système peut refuser : c'est un **repli**, la file
  /// native suffit aux SMS reçus après l'installation.
  static Future<List<Map<String, Object?>>> readRecent() async {
    if (!supported) return const <Map<String, Object?>>[];
    try {
      final List<Object?> rows =
          await _method.invokeListMethod<Object?>('readRecentSms') ??
          const <Object?>[];
      return rows
          .whereType<Map>()
          .map(
            (Map row) => <String, Object?>{
              'id': row['id'],
              'sender': row['sender'],
              'body': row['body'],
              'date': row['date'],
            },
          )
          .toList(growable: false);
    } catch (_) {
      return const <Map<String, Object?>>[];
    }
  }

  static Future<bool> canReadSms() async {
    if (!supported) return false;
    try {
      return await _method.invokeMethod<bool>('canReadSms') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// SMS détectés pendant que l'application tourne (le récepteur prévient
  /// directement, sans notification).
  static Stream<SmsBatch> get messages {
    if (!supported) return const Stream<SmsBatch>.empty();
    return _events
        .receiveBroadcastStream()
        .map(_decode)
        .where((SmsBatch batch) => batch.bodies.isNotEmpty)
        .handleError((Object _) {});
  }

  /// Décode `{open, items}` ; accepte aussi l'ancien format (un seul texte,
  /// qui venait forcément d'une notification touchée).
  static SmsBatch _decode(Object? raw) {
    if (raw is String) {
      final String body = raw.trim();
      return body.isEmpty
          ? SmsBatch.empty
          : SmsBatch(bodies: <String>[body], open: true);
    }
    if (raw is! Map) return SmsBatch.empty;
    final List<String> bodies = <String>[];
    final Object? items = raw['items'];
    if (items is List) {
      for (final Object? item in items) {
        final String body = '${item ?? ''}'.trim();
        if (body.isNotEmpty) bodies.add(body);
      }
    }
    return SmsBatch(bodies: bodies, open: raw['open'] == true);
  }
}
