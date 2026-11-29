import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import 'package:akiba/core/backup/backup_service.dart';
import 'package:akiba/core/database/akiba_database.dart';
import 'package:akiba/core/database/akiba_secure_key.dart';
import 'package:akiba/data/models/account.dart';
import 'package:akiba/data/models/account_brand.dart';
import 'package:akiba/data/models/savings_pot.dart';
import 'package:akiba/data/models/third_party.dart';
import 'package:akiba/data/models/transaction_record.dart';
import 'package:akiba/data/sqlite_akiba_store.dart';

/// Restaurer une sauvegarde sur une installation neuve (application
/// désinstallée puis réinstallée) ne doit jamais échouer sur une contrainte
/// SQLite : les mouvements pointent vers un compte, un tiers et un coffre, et
/// `PRAGMA foreign_keys = ON` exige que ces lignes existent déjà.
void main() {
  final DateTime now = DateTime(2026, 11, 29, 9, 30);
  final List<int> key = List<int>.generate(32, (int i) => i + 7);

  late Directory source;
  late Directory fresh;
  late Database sourceDb;
  late Database freshDb;

  setUp(() async {
    source = Directory.systemTemp.createTempSync('akiba_restore_src');
    fresh = Directory.systemTemp.createTempSync('akiba_restore_fresh');
    sourceDb = AkibaDatabase.openEncrypted(
      p.join(source.path, 'akiba.db'),
      keyHex: AkibaSecureKey.generateHexKey(),
    );
    freshDb = AkibaDatabase.openEncrypted(
      p.join(fresh.path, 'akiba.db'),
      keyHex: AkibaSecureKey.generateHexKey(),
    );
  });

  tearDown(() {
    sourceDb.close();
    freshDb.close();
    source.deleteSync(recursive: true);
    fresh.deleteSync(recursive: true);
  });

  test('la restauration sur un appareil neuf garde coffre et tiers liés', () async {
    final SqliteAkibaStore origin = SqliteAkibaStore(sourceDb);
    await origin.saveAccount(
      Account(
        id: 'flooz',
        name: 'Flooz',
        brand: AccountBrand.flooz,
        createdAt: now,
      ),
    );
    await origin.saveSavingsPot(
      SavingsPot(
        id: 'pot-urgence',
        name: 'Fonds d’urgence',
        kind: SavingsKind.emergency,
        createdAt: now,
      ),
    );
    await origin.saveThirdParty(
      ThirdParty(id: 'tiers-1', name: 'Awa', createdAt: now),
    );
    await origin.saveTransaction(
      TransactionRecord(
        id: 'tx-epargne',
        accountId: 'flooz',
        amount: -1000,
        kind: TransactionKind.savings,
        occurredAt: now,
        createdAt: now,
        savingsPotId: 'pot-urgence',
      ),
    );
    await origin.saveTransaction(
      TransactionRecord(
        id: 'tx-tiers',
        accountId: 'flooz',
        amount: 5000,
        kind: TransactionKind.income,
        occurredAt: now,
        createdAt: now,
        thirdPartyId: 'tiers-1',
      ),
    );

    final Map<String, dynamic> envelope = await BackupService.withKey(
      origin,
      key,
    ).createEnvelope(deviceId: 'akiba-GMT');

    // Appareil réinstallé : base vide, mêmes réglages par défaut.
    final SqliteAkibaStore restored = SqliteAkibaStore(freshDb);
    final Map<String, int> counts = await BackupService.withKey(
      restored,
      key,
    ).restore(envelope);

    expect(counts['accounts'], 1);
    expect(counts['transactions'], 2);
    expect((await restored.savingsPots()).single.id, 'pot-urgence');
    expect((await restored.thirdParties()).single.id, 'tiers-1');
    final List<TransactionRecord> rows = await restored.transactions();
    expect(rows.length, 2);
    final TransactionRecord savings = rows.firstWhere(
      (TransactionRecord row) => row.id == 'tx-epargne',
    );
    expect(savings.savingsPotId, 'pot-urgence');
    final TransactionRecord thirdParty = rows.firstWhere(
      (TransactionRecord row) => row.id == 'tx-tiers',
    );
    expect(thirdParty.thirdPartyId, 'tiers-1');
  });
}
