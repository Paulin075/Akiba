import 'package:akiba/core/notifications/app_notifications.dart';
import 'package:akiba/core/sms/pending_sms_store.dart';
import 'package:akiba/core/sms/sms_entry_intent.dart';
import 'package:akiba/core/sms/sms_parser.dart';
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

/// Vrai SMS Moov Money recu le 29/11/2026 : plusieurs lignes, montant suivi de
/// centimes, expéditeur numerique (aucun nom d'operateur dans l'expediteur),
/// et un solde apres l'operation.
const String _moov =
    'INFO: Cumulez des POINTS DE FIDELITE à chaque transaction et '
    'convertissez-les en ARGENT\n'
    'Transfert recu. \n'
    'Montant: 200,00 FCFA\n'
    'Expéditeur: 22899703820\n'
    'Date: 29/11/2026 22:34:31.\n'
    'Nouveau solde Moov Money: 234,22 FCFA.\n'
    'Txn ID: 041113198345';

void main() {
  group('Heure des SMS', () {
    test('l’heure écrite dans le SMS est reprise', () {
      const String body =
          'Transfert reussi.\nMontant: 5 000 FCFA\nBeneficiaire: 22899703820\n'
          'Date: 30/11/2026 15:07:22.\nTxn ID: 041115330162';

      final SmsDraft draft = SmsParser.parseOne(body)!;
      expect(draft.occurredAt?.day, 30);
      expect(draft.occurredAt?.hour, 15);
      expect(draft.occurredAt?.minute, 7);
    });

    test('sans heure dans le SMS, l’heure de réception est utilisée', () {
      const String body =
          'Transfert recu.\nMontant: 200 FCFA\nExpéditeur: 22899703820\n'
          'Date: 29/11/2026.\nTxn ID: 041113198345';

      final SmsDraft draft = SmsParser.parseOne(
        body,
        now: DateTime(2026, 11, 29, 18, 42),
      )!;
      expect(draft.occurredAt?.day, 29);
      expect(draft.occurredAt?.hour, 18);
      expect(draft.occurredAt?.minute, 42);
    });
  });

  group('SMS financier réel (Moov Money)', () {
    test('est reconnu avec le montant du transfert, pas le solde', () {
      expect(SmsDetector.isFinancialSms(_moov), isTrue);

      final SmsDraft draft = SmsParser.parseOne(_moov)!;
      // Le premier montant en FCFA est celui du transfert : le solde qui suit
      // ne doit pas prendre sa place.
      expect(draft.amount, 200);
      expect(draft.direction, SmsDirection.income);
      expect(draft.operator, 'Flooz');

      final SmsEntryIntent intent = SmsEntryIntent.fromDraft(draft)!;
      expect(intent.amount, 200);
      expect(intent.income, isTrue);
      expect(intent.brandName, 'flooz');
      expect(intent.reference, '041113198345');
    });

    test('un retrait prime sur le reçu publicitaire placé avant', () {
      const String body =
          'Moov Money: Cumulez ... transfert reçu!\n'
          'Retrait de 5 000 FCFA effectué. Référence TX998877.';
      expect(SmsParser.parseOne(body)?.direction, SmsDirection.expense);
    });

    test(
      'un transfert envoyé est une sortie même si reçu est mentionné avant',
      () {
        const String body =
            'Moov Money: Vous avez reçu des points fidélité.\n'
            'Transfert envoyé de 2 000 FCFA. Txn ID: TX445566.';
        expect(SmsParser.parseOne(body)?.direction, SmsDirection.expense);
      },
    );

    test('un envoi d’argent au compte est une sortie', () {
      const String body =
          'MIXX BY YAS: Vous avez envoyé de l’argent, montant 2 000 FCFA. '
          'Référence MX776655.';
      expect(SmsParser.parseOne(body)?.direction, SmsDirection.expense);
    });

    test('envoi d’argent à un correspondant est une sortie', () {
      const String body =
          'Flooz : Envoi d’argent à Koffi de 1 500 FCFA. Ref FL554433.';
      expect(SmsParser.parseOne(body)?.direction, SmsDirection.expense);
    });

    // Vrai SMS Moov Money d'un envoi d'argent (30/11/2026). « Transfert
    // reussi » et « Beneficiaire » n'étaient pas reconnus : le message était
    // rejeté en silence et la page Notifications s'ouvrait vide alors que la
    // notification avait bien été postée.
    const String sent =
        'INFO: Cumulez des POINTS DE FIDELITE à chaque transaction et '
        'convertissez-les en ARGENT\n'
        'Transfert reussi. \n'
        'Montant: 300,00 FCFA \n'
        'Beneficiaire: 22899703820 \n'
        'Date: 30/11/2026 14:47:43.\n'
        'Nouveau solde Moov Money: 34,22 FCFA \n'
        'Txn ID: 041115330162';

    test('un envoi Moov « transfert reussi » est une sortie reconnue', () {
      expect(SmsDetector.isFinancialSms(sent), isTrue);

      final SmsDraft draft = SmsParser.parseOne(sent)!;
      expect(draft.amount, 300);
      expect(draft.direction, SmsDirection.expense);
      expect(draft.operator, 'Flooz');
      expect(draft.reference, '041115330162');
      // Le numéro du bénéficiaire n'est pas un nom de tiers.
      expect(draft.counterpart, isNull);
    });

    test(
      'le pendant « transfert recu » du même opérateur reste une entrée',
      () {
        const String received =
            'INFO: Cumulez des POINTS DE FIDELITE à chaque transaction et '
            'convertissez-les en ARGENT\n'
            'Transfert recu. \n'
            'Montant: 300,00 FCFA\n'
            'Expéditeur: 22899703820\n'
            'Date: 30/11/2026 14:19:06.\n'
            'Nouveau solde Moov Money: 334,22 FCFA.\n'
            'Txn ID: 041115209294';
        expect(SmsParser.parseOne(received)?.direction, SmsDirection.income);
      },
    );
  });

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
          'Flooz : Retrait de 25000 FCFA. '
          'Référence FL${i.toString().padLeft(5, '0')}.',
          receivedAt: now.subtract(
            Duration(minutes: PendingSmsStore.maxItems + 5 - i),
          ),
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

    test(
      'un SMS de la boîte daté plus tôt ne fait pas disparaître les récents',
      () async {
        // La relecture de la boîte ajoute des SMS avec leur date de réception,
        // donc parfois avant une entrée déjà en file : celle-ci doit rester.
        final AkibaStore store = _MemoryStore();
        final DateTime now = DateTime.now();

        await PendingSmsStore.add(store, _mixx, receivedAt: now);
        final List<PendingSms> queue = await PendingSmsStore.add(
          store,
          _flooz,
          receivedAt: now.subtract(const Duration(minutes: 5)),
        );

        expect(queue, hasLength(2));
        expect(await PendingSmsStore.load(store), hasLength(2));
      },
    );

    test('clear vide la file', () async {
      final AkibaStore store = _MemoryStore();
      await PendingSmsStore.add(store, _flooz);
      await PendingSmsStore.clear(store);
      expect(await PendingSmsStore.load(store), isEmpty);

      // Effacer ne doit pas faire réapparaître le message au prochain scan.
      final List<PendingSms> replay = await PendingSmsStore.add(
        store,
        'Flooz: retrait enregistré 2 000 FCFA. Reference FL1234567.',
      );
      expect(replay, isEmpty);
      expect(await PendingSmsStore.wasHandled(store, _flooz), isTrue);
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
