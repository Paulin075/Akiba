import 'package:akiba/core/notifications/app_notifications.dart';
import 'package:akiba/core/sms/pending_sms_store.dart';
import 'package:akiba/core/state/akiba_settings.dart';
import 'package:akiba/data/akiba_store.dart';
import 'package:flutter_test/flutter_test.dart';

/// Magasin sans base, avec des réglages en mémoire : suffit pour la file SMS.
class _MemoryStore extends EmptyAkibaStore {
  final Map<String, String> _values = <String, String>{};

  @override
  Future<String?> setting(String key) async => _values[key];

  @override
  Future<int> settingInt(String key, {int fallback = 0}) async =>
      int.tryParse(_values[key] ?? '') ?? fallback;

  @override
  Future<void> setSetting(String key, String value) async {
    _values[key] = value;
  }
}

const String _flooz =
    'Flooz : Vous avez recu 25000 FCFA de la part de KOFFI. '
    'Reference FL1234567.';

const String _mixx =
    'MIXX BY YAS: Retrait de 5000 FCFA effectue. Reference MX998877.';

void main() {
  group('PendingSmsStore', () {
    test('ajoute, déduplique et retire une extraction', () async {
      final AkibaStore store = _MemoryStore();

      List<PendingSms> queue = await PendingSmsStore.add(store, _flooz);
      expect(queue, hasLength(1));
      expect(queue.first.body, _flooz);

      // Même texte à un espace près : pas de doublon (le récepteur Android
      // peut livrer deux fois le même SMS).
      queue = await PendingSmsStore.add(store, '  $_flooz  ');
      expect(queue, hasLength(1));

      queue = await PendingSmsStore.add(store, _mixx);
      expect(queue, hasLength(2));
      // Le plus récent est en tête (affiché en premier dans la modale).
      expect(queue.first.body, _mixx);

      queue = await PendingSmsStore.remove(store, queue.first.id);
      expect(queue, hasLength(1));
      expect(queue.first.body, _flooz);

      final List<PendingSms> reloaded = await PendingSmsStore.load(store);
      expect(reloaded, hasLength(1));
    });

    test('plafonne la file et oublie les extraits trop anciens', () async {
      final AkibaStore store = _MemoryStore();
      final DateTime now = DateTime.now();

      for (int i = 0; i < PendingSmsStore.maxItems + 5; i++) {
        await PendingSmsStore.add(
          store,
          '$_flooz Réf $i',
          receivedAt: now.subtract(Duration(minutes: i)),
        );
      }
      expect(
        await PendingSmsStore.load(store),
        hasLength(PendingSmsStore.maxItems),
      );

      final AkibaStore other = _MemoryStore();
      await PendingSmsStore.add(
        other,
        _flooz,
        receivedAt: now.subtract(const Duration(days: 8)),
      );
      expect(await PendingSmsStore.load(other, now: now), isEmpty);
    });

    test('clear vide la file', () async {
      final AkibaStore store = _MemoryStore();
      await PendingSmsStore.add(store, _flooz);
      await PendingSmsStore.clear(store);
      expect(await PendingSmsStore.load(store), isEmpty);
    });
  });

  group('Notification de reprise de sauvegarde', () {
    tearDown(() {
      AppNotifications.senderOverride = null;
      AppNotifications.permissionCheckOverride = null;
    });

    test('message court, sans montant, quand la connexion revient', () async {
      final AkibaStore store = _MemoryStore();
      final AkibaSettings settings = AkibaSettings(store);
      await settings.load();

      String? title;
      String? body;
      AppNotifications.senderOverride = (String t, String b) async {
        title = t;
        body = b;
        return true;
      };
      AppNotifications.permissionCheckOverride = () async => true;

      final bool sent = await AppNotifications.backupRestored(settings);
      expect(sent, isTrue);
      expect(title, 'Sauvegarde effectuée');
      expect(body, contains('connexion est revenue'));
      expect(body, isNot(contains('FCFA')));
      expect(body, isNot(contains('XOF')));
    });

    test('rien n’est envoyé sans autorisation système', () async {
      final AkibaSettings settings = AkibaSettings(_MemoryStore());
      await settings.load();

      bool called = false;
      AppNotifications.senderOverride = (String t, String b) async {
        called = true;
        return true;
      };
      AppNotifications.permissionCheckOverride = () async => false;

      expect(await AppNotifications.backupRestored(settings), isFalse);
      expect(called, isFalse);
    });
  });
}
