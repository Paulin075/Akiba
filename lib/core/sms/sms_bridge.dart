import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

/// Pont entre le récepteur SMS Android et l'application Flutter.
///
/// Le récepteur natif (`SmsReceiver.kt`) ne lit rien d'autre que le SMS reçu et
/// ne stocke rien sur disque : il dépose le texte dans l'`Intent` de la
/// notification. Au clic, `MainActivity` le remet à Flutter par ce canal, et
/// l'application ouvre la fiche préremplie. Aucune écriture en base n'est faite
/// ici.
abstract final class SmsBridge {
  static const MethodChannel _method = MethodChannel('akiba/sms');
  static const EventChannel _events = EventChannel('akiba/sms_events');

  /// Le récepteur n'existe que sur Android.
  static bool get supported => !kIsWeb && Platform.isAndroid;

  /// Texte SMS en attente d'ouverture (notification touchée, application
  /// fermée), ou `null`. Une seule consommation par SMS.
  static Future<String?> consumePending() async {
    if (!supported) return null;
    try {
      final String? body = await _method.invokeMethod<String>(
        'consumePendingSms',
      );
      final String trimmed = (body ?? '').trim();
      return trimmed.isEmpty ? null : trimmed;
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Historique récent pour M13. Android exige READ_SMS, déjà demandé par
  /// l'option de détection SMS; les messages restent sur l'appareil.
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

  /// SMS reçus pendant que l'application tourne, via le récepteur natif.
  static Stream<String> get messages {
    if (!supported) return const Stream<String>.empty();
    return _events
        .receiveBroadcastStream()
        .map((Object? event) => '${event ?? ''}'.trim())
        .where((String body) => body.isNotEmpty)
        .handleError((Object _) {});
  }
}
