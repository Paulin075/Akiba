import 'package:akiba/core/backup/home_lab_setup.dart';
import 'package:akiba/core/state/akiba_settings.dart';
import 'package:akiba/data/akiba_store.dart';
import 'package:flutter_test/flutter_test.dart';

/// Régression : les sauvegardes partaient avec le jeton seul, donc le serveur
/// rangeait **tout le monde** dans `data/backups/default/` et la dernière
/// sauvegarde écrasait les autres. Le jeton envoyé porte maintenant le nom de
/// la personne (`JETON:nom`), déduit du profil : aucune saisie n'est demandée
/// dans « Profil → Sauvegardes ».
void main() {
  late AkibaSettings settings;

  setUp(() async {
    settings = AkibaSettings(const EmptyAkibaStore());
    await settings.load();
  });

  test('le prénom et le nom du profil nomment le dossier', () async {
    await settings.set('first_name', 'Awa');
    await settings.set('last_name', 'Koffi');

    expect(labFolderName(settings), 'Awa_Koffi');
    expect(labBearerToken('jeton-secret', settings), 'jeton-secret:Awa_Koffi');
  });

  test('le dossier déjà utilisé sur le serveur reste prioritaire', () async {
    await settings.set('first_name', 'Awa');
    // Dossier retrouvé automatiquement à la restauration : il reste celui de
    // la personne même si le prénom du profil est modifié ensuite.
    await settings.set('lab_user', 'foyer-awa');

    expect(labBearerToken('jeton-secret', settings), 'jeton-secret:foyer-awa');
  });

  test('le prénom et le nom sont relus dans le dossier du serveur', () async {
    expect(labProfileFromFolder('Akouvi_Kossi'), <String>['Akouvi', 'Kossi']);
    expect(labProfileFromFolder('Akouvi'), <String>['Akouvi', '']);
    expect(labProfileFromFolder('Awa_Koffi_2'), <String>['Awa', 'Koffi 2']);
    expect(labProfileFromFolder('default'), <String>['', '']);
    expect(labProfileFromFolder('  '), <String>['', '']);
  });

  test('un jeton déjà suffixé est envoyé tel quel', () async {
    await settings.set('lab_user', 'awa');

    expect(
      labBearerToken('jeton-secret:mamadou', settings),
      'jeton-secret:mamadou',
    );
  });

  test('sans aucun nom, le jeton reste seul (dossier default)', () async {
    expect(labFolderName(settings), '');
    expect(labBearerToken('jeton-secret', settings), 'jeton-secret');
  });

  test('un jeton vide ne devient pas « :nom »', () async {
    await settings.set('first_name', 'Awa');

    expect(labBearerToken('   ', settings), '');
  });
}
