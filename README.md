# AKIBA

> **Dernière mise à jour** : 03/12/2026 · version `1.0.0+1` · Étapes **1.1 → 52**
> documentées, APK release compilée (`build/app/outputs/flutter-apk/app-release.apk`).

**AKIBA** est une tirelire numérique en **FCFA**, pensée pour un usage réel :
hors ligne d'abord, chiffrée sur l'appareil, lisible en une seconde. Elle suit
l'argent du quotidien — comptes Mobile Money (Flooz, Mixx by Yas), banque,
liquide —, les dépenses par catégorie, l'épargne par coffres, les dettes et les
créances, et produit un rapport mensuel en PDF.

L'application est écrite en **Flutter** (Android en cible de référence), les
données vivent dans une base **SQLite chiffrée SQLCipher**, et la sauvegarde
passe soit par le **Google Drive** de la personne, soit par un **petit serveur
auto-hébergé** (« Home Lab ») fourni dans `config_serveur/`. Aucun serveur
central ne reçoit les données en clair : les enveloppes de sauvegarde sont
**AES-256-GCM** de bout en bout.

---

## Aperçu de l'application

Captures prises sur un téléphone Android, interface en français et thème clair
(images versionnées dans `akiba_spec/captures/`) :

| Accueil | Comptes, dettes et dernières transactions |
| --- | --- |
| ![Accueil](akiba_spec/captures/01_accueil.png) | ![Comptes](akiba_spec/captures/02_comptes.png) |

---

## Sommaire

- [Aperçu de l'application](#aperçu-de-lapplication)
1. [Fonctionnalités](#1-fonctionnalités)
2. [Architecture](#2-architecture)
3. [Arborescence du dépôt](#3-arborescence-du-dépôt)
4. [Prérequis et installation](#4-prérequis-et-installation)
5. [Lancer, tester, analyser](#5-lancer-tester-analyser)
6. [Construire l'APK Android](#6-construire-lapk-android)
7. [Configuration Google (facultative)](#7-configuration-google-facultative)
8. [Serveur de sauvegarde (`config_serveur/`)](#8-serveur-de-sauvegarde-config_serveur)
9. [Sauvegarde et restauration](#9-sauvegarde-et-restauration)
10. [Sécurité et vie privée](#10-sécurité-et-vie-privée)
11. [Documentation](#11-documentation)
12. [Dépannage](#12-dépannage)
13. [Licence](#13-licence)

---

## 1. Fonctionnalités

| Module | Ce que ça fait |
| --- | --- |
| **Accueil** | Solde total, actions rapides, « Mes comptes » (Flooz, Mixx by Yas, Liquide), pastille des SMS en attente, cartes d'épargne et de dettes |
| **Portefeuille** | Comptes (Mobile Money, banque, liquide, épargne) avec logos officiels ; appui sur le solde = ajustement explicite écrit comme mouvement |
| **Saisie rapide** | Dépense, entrée, transfert, tiers, catégorie, note, date ; montants en FCFA (mille, k, espaces) |
| **Budgets** | Enveloppes mensuelles par catégorie avec seuils d'alerte |
| **Épargne** | Coffres avec objectif, versement déduit du compte choisi, messages d'encouragement |
| **Dettes et créances** | Personnes, montants, échéances, rappels, remboursements partiels |
| **SMS financiers (M13)** | Détection locale des SMS Flooz / Mixx by Yas / banques. Le récepteur Android **dépose le texte dès la réception** dans une file native chiffrée (AES-256-GCM, clé du Keystore) : effacer la notification, ou ne jamais la toucher, ne perd plus l'opération. Flutter vide cette file au démarrage, à chaque retour au premier plan et à l'ouverture de la page Notifications. Un second filet relit jusqu'à 200 SMS des 30 derniers jours (uniquement si la permission `READ_SMS` est accordée, ce qui est rare : Android la restreint). File dédoublonnée ; une fiche préremplie s'ouvre, la personne valide ou ignore, jamais d'écriture automatique |
| **Assistant** | Discussion (texte ou dictée) pour interroger ses chiffres et créer des opérations, avec fournisseurs IA au choix et quota quotidien |
| **Analyses** | Répartition des dépenses, tendances, besoins priorisés, bilans mensuels |
| **Rapport mensuel** | Génération **locale** d'un PDF mis en page (chiffres, avis de l'assistant) ; partage par la feuille du système ou copie vers le serveur personnel |
| **Sauvegarde** | Google Drive (espace applicatif) ou serveur auto-hébergé, enveloppe chiffrée, historique, restauration sur un appareil neuf |
| **Sécurité** | Code PIN (PBKDF2), biométrie facultative, verrouillage au retour d'arrière-plan, base SQLCipher |
| **Apparence** | Thèmes clairs/sombres inspirés du pagne, animations réduites, français et anglais, FCFA et formats de date |
| **Comptes et services** | *Profil → Comptes et services* : renommer un compte, choisir son logo dans la galerie (redimensionné à 512 px, stocké dans la base chiffrée) et créer un type personnalisé (`AccountBrand.custom`, schéma v4) |

---

## 2. Architecture

```
┌──────────────────────────── appareil Android ────────────────────────────┐
│  Flutter (Dart)                                                          │
│   lib/features/*        écrans (accueil, portefeuille, profil, onboarding)│
│   lib/core/*            logique : chiffrement, sauvegarde, IA, PDF, SMS   │
│   lib/data/*            AkibaStore → SQLite chiffré (SQLCipher)           │
│                                                                          │
│  Kotlin (android/)      récepteur SMS, notifications, WorkManager         │
│  Coffre système         Keystore : jetons Google, jeton serveur, code PIN │
└───────────────┬──────────────────────────────┬───────────────────────────┘
                │ enveloppe chiffrée (AES-256-GCM)
                │                              │
      Google Drive (espace app)     Serveur personnel (config_serveur/)
      clé = compte Google           clé = code à 4 chiffres (PBKDF2)
```

Principes tenus par le code :

- **Hors ligne d'abord.** Aucune fonction de base ne dépend du réseau ; les
  modules en ligne (Drive, serveur, IA) échouent proprement et le disent.
- **Aucun chiffrement maison.** Enveloppes AES-256-GCM via `cryptography`,
  clés dérivées (PBKDF2) puis rangées dans le coffre du système.
- **Le serveur ne déchiffre rien.** Il reçoit un JSON chiffré, le range par
  dossier d'utilisateur et le rend tel quel.
- **Rien n'est écrit sans validation** quand un SMS est détecté.

### Base de données

- `lib/data/sqlite_akiba_store.dart` : accès unique aux données (comptes,
  mouvements, budgets, coffres, tiers, dettes, réglages).
- `PRAGMA foreign_keys = ON` : l'ordre d'insertion compte (parents avant
  enfants), notamment pour la restauration.
- Le fichier de base et la clé sont protégés par SQLCipher ; les clones de
  sauvegarde sont chiffrés séparément par la couche `lib/core/backup/`.

---

## 3. Arborescence du dépôt

```
akiba/
├── lib/                     application Flutter
│   ├── main.dart            démarrage, thème, verrou, tâches de fond
│   ├── core/                logique métier réutilisable
│   │   ├── ai/              fournisseurs IA, analyse de commandes, texte
│   │   ├── backup/          enveloppes, Drive, serveur, coffre des jetons
│   │   ├── database/        ouverture SQLCipher, migrations
│   │   ├── report/          rapport mensuel et PDF
│   │   ├── sms/             analyse des SMS, file d'attente
│   │   └── state/           réglages, révision des données
│   ├── data/                magasin SQLite, modèles, simulation
│   └── features/            écrans par domaine
├── android/                 projet Android (Kotlin, manifestes debug/release)
├── test/                    tests Flutter (unitaires et widgets)
├── config_serveur/          serveur de sauvegarde auto-hébergé (FastAPI)
├── akiba_spec/              cahier des charges, suivi, revue de sécurité
├── assets/                  logos, sons, polices, configuration OAuth
├── tool/                    utilitaires (icônes, secrets OAuth, SHA-1)
└── screenshots/             captures de vérification locales (hors dépôt Git)
```

---

## 4. Prérequis et installation

| Outil | Version utilisée |
| --- | --- |
| Flutter | stable, **Dart 3.12** (`environment: sdk: ^3.12.2`) |
| Java / Android SDK | JDK 17+, SDK Android 35, Gradle fourni par le projet |
| Python (serveur seulement) | 3.11+ (image Docker fournie) |
| Docker / Docker Compose | pour le serveur auto-hébergé |

Le dépôt est public :

```bash
git clone https://github.com/Paulin075/Akiba.git
cd akiba
flutter pub get
```

`flutter pub get` installe aussi la chaîne native : `sqlite3` est compilé avec
**SQLCipher** (déclaré dans `pubspec.yaml`, section `hooks.user_defines`).

---

## 5. Lancer, tester, analyser

```bash
# Téléphone ou émulateur connecté (adb devices doit le voir)
flutter devices
flutter run

# Vérification statique : doit toujours finir sur « No issues found! »
flutter analyze

# Suite complète
flutter test

# Un fichier précis
flutter test test/restore_foreign_keys_test.dart
```

Sur Windows, si `flutter test` échoue sur un fichier verrouillé
(`build\native_assets\windows\sqlcipher.dll`), relancer la commande suffit :
un processus précédent tenait encore la DLL.

### Installer un APK debug sur un téléphone

```bash
flutter build apk --debug
adb install -r build/app/outputs/flutter-apk/app-debug.apk
adb shell am start -n com.akiba.app/com.example.akiba.MainActivity
```

---

## 6. Construire l'APK Android

```bash
flutter build apk --debug     # diagnostic, boutons de debug, journal AKIBA_SMS
flutter build apk --release   # distribution (signature à configurer)
flutter build appbundle       # Play Store
```

Notes :

- Le récepteur de test SMS (`DebugSmsReceiver`) n'est déclaré que dans
  `android/app/src/debug/AndroidManifest.xml` : il **n'existe pas** dans un
  build release.
- La signature de release se configure via `android/key.properties` (lu par
  `android/app/build.gradle.kts`, jamais versionné) ; sans ce fichier, la build
  release reste **signée en debug** : elle s'installe par `adb install -r` en
  remplacement d'une APK debug, mais doit être signée d'une vraie clé avant
  toute publication. Fichier produit :
  `build/app/outputs/flutter-apk/app-release.apk`.
- `assets/config/google_oauth.json` contient l'identifiant client OAuth
  Android (pas de secret). Il est produit par `tool/sync_oauth_secrets.dart`.

---

## 7. Configuration Google (facultative)

La sauvegarde Google Drive et la restauration « avec compte Google » exigent un
client OAuth **Android** :

1. Console Google Cloud → API Drive activée → identifiant OAuth de type
   *Android*, avec le package `com.akiba.app` et l'empreinte SHA-1 du certificat
   utilisé (`tool/debug_sha1.dart` affiche celle du debug).
2. Placer le fichier dans `assets/config/google_oauth.json`.
3. `flutter pub get` puis reconstruire l'application.

Sans cette configuration, l'application reste pleinement utilisable : la
sauvegarde Drive par **dossier synchronisé** et le serveur personnel
fonctionnent sans compte Google.

---

## 8. Serveur de sauvegarde (`config_serveur/`)

Petit service **FastAPI** qui range les enveloppes chiffrées **par personne** :

```
data/backups/<nom>/
├── latest.json          # dernière enveloppe (lue à la restauration)
├── history/             # 30 dernières, horodatées
└── reports/             # rapports PDF envoyés depuis l'application
    ├── latest.pdf
    └── report_20261129T140856Z.pdf
```

**Le nom est déduit automatiquement** : l'application envoie `Authorization:
Bearer JETON:prénom_nom`, construit à partir du prénom et du nom du profil.
Aucune saisie n'est demandée. Le dossier est recalculé à **chaque** sauvegarde :
corriger le prénom ou le nom dans Profil déplace les suivantes vers
`<nouveau_prénom>_<nouveau_nom>/` ; l'ancien dossier reste sur le serveur,
intact et toujours restaurable.

Un appareil neuf retrouve seul son dossier grâce
à `GET /folders`, et le prénom/nom du profil sont restaurés puis complétés
depuis le nom du dossier. Sans nom connu, tout tombe dans
`data/backups/default/` — les sauvegardes de plusieurs personnes s'y écrasent.

### Démarrage rapide

```bash
cd config_serveur
# 1. Éditer docker-compose.yml : SHARED_TOKEN: "$(openssl rand -hex 32)"
# 2. Construire et démarrer
docker compose up -d --build
curl http://127.0.0.1:8080/ping      # {"status":"ok"}
```

Guide complet (CasaOS, Ubuntu, HTTPS public, dépannage) :
[`config_serveur/README_INSTALLATION.md`](config_serveur/README_INSTALLATION.md).
Commandes prêtes à copier :
[`config_serveur/commandes_activation.txt`](config_serveur/commandes_activation.txt).

### Points d'entrée

| Méthode | Chemin | Rôle |
| --- | --- | --- |
| `GET` | `/ping` | Vivacité, sans jeton (healthcheck Docker) |
| `GET` | `/health` | État, nom d'utilisateur reconnu, présence d'une sauvegarde et d'un rapport |
| `GET` | `/folders` | Dossiers nominatifs existants (noms et dates seulement) : permet de retrouver seul son dossier à la restauration |
| `GET` | `/` ou `/backup` | Dernière enveloppe chiffrée (`404` s'il n'y en a aucune) |
| `PUT` | `/` ou `/backup` | Enregistre l'enveloppe — ou un rapport PDF (`format: pdf-base64`) |
| `PUT` | `/report` | Enregistre un rapport PDF dans `<nom>/reports/` |
| `GET` | `/report` | Dernier rapport PDF (`application/pdf`) |

Dans l'application : **Profil → Sauvegardes → Centre de sauvegarde →
Home Lab**, champ *Adresse* (`192.168.1.50:8080`), *Jeton*, puis un **code à
4 chiffres** qui protège la sauvegarde du serveur. Le nom du dossier, lui, n'est
jamais saisi : il vient du profil.

---

## 9. Sauvegarde et restauration

| Cible | Clé de chiffrement | Où |
| --- | --- | --- |
| Google Drive | compte Google lié | espace applicatif du Drive, 5 dernières conservées |
| Dossier synchronisé | compte Google lié | fichier `.akiba` dans le dossier choisi |
| Serveur personnel | **code à 4 chiffres** (PBKDF2) | `<nom>/latest.json` + historique |

- L'enveloppe contient comptes, mouvements, budgets, coffres, tiers, dettes,
  réglages — **tout chiffré**.
- La restauration ne supprime rien : elle ajoute ce qui manque, et ignore les
  liens orphelins (un mouvement dont le coffre a disparu n'empêche plus la
  restauration).
- Sur un **appareil neuf**, deux chemins : compte Google, ou adresse + jeton +
  code à 4 chiffres du serveur personnel. AKIBA y retrouve **seul** le dossier
  de la personne (`GET /folders`), puis son prénom et son nom : le profil est
  restauré depuis la sauvegarde et complété depuis le nom du dossier, rien à
  ressaisir. Les sauvegardes antérieures au nom de dossier (restées dans
  `default/`) sont retrouvées automatiquement. Si plusieurs personnes ont un
  dossier sur le serveur, le code à 4 chiffres identifie le bon.
- La restauration **ne termine pas l'onboarding** : l'avancement du parcours
  (`onboarding_done`, `onboarding_step`) ne voyage pas dans les sauvegardes, il
  appartient au téléphone. Les étapes restantes s'enchaînent normalement, avec
  le prénom et le nom déjà remplis.
- Code à 4 chiffres oublié = enveloppe non rouvrable. L'application en crée une
  nouvelle avec un nouveau code ; l'ancienne reste sur le serveur, illisible.

---

## 10. Sécurité et vie privée

- **Aucune donnée envoyée en clair** : les sauvegardes sont chiffrées avant de
  quitter l'appareil, le serveur ne voit que des octets.
- **Pas de compte obligatoire**, pas de télémétrie, pas de publicité.
- Jetons (Google, serveur) et code de sauvegarde rangés dans le **coffre du
  système** (Keystore Android / DPAPI), jamais dans la base de réglages.
- Le serveur ne journalise ni montant ni contenu ; les messages d'erreur ne
  recopient jamais le jeton.
- Les SMS ne sont **jamais** enregistrés en clair : le texte attend soit dans
  la base chiffrée SQLCipher, soit dans la file native du récepteur (préférences
  privées, AES-256-GCM avec une clé non exportable du Keystore), et il est
  supprimé dès qu'il est remis à l'interface ou après sept jours.

Détails et historique des correctifs : `akiba_spec/REVUE_SECURITE.md`.

---

## 11. Documentation

| Fichier | Contenu |
| --- | --- |
| `Cahier des charges AKIBA.md` | besoin, personas, périmètre |
| `akiba_spec/DEJA_FAIT.md` | journal des étapes réalisées et vérifiées |
| `akiba_spec/RESTE_A_FAIRE.md` | reste à faire, par étape |
| `akiba_spec/IDEES_AMELIORATION.md` | pistes d'amélioration |
| `akiba_spec/REVUE_SECURITE.md` | revue de sécurité et corrections |
| `akiba_spec/tester_detection_sms.md` | tester la détection SMS sans dépôt réel |
| `config_serveur/README_INSTALLATION.md` | installer et sécuriser le serveur |
| `Documentation/` | notes et maquettes annexes |

---

## 12. Dépannage

| Symptôme | Cause probable | Correction |
| --- | --- | --- |
| `Restauration impossible (SqliteException)` | ordre d'insertion / contrainte de clé étrangère | corrigé ; mettre à jour l'application (test `test/restore_foreign_keys_test.dart`) |
| « Serveur injoignable » alors que le serveur tourne | adresse changée (DHCP) ou port occupé | vérifier `curl http://<ip>:8080/ping`, réserver l'IP sur la box |
| Le port 8080 répond une page inconnue | Apache/PostgreSQL installé sur le PC de dev | choisir un autre port (`8081:8080` dans `docker-compose.yml`) |
| `401` | jeton différent de `SHARED_TOKEN` | recopier le jeton, puis `docker compose up -d` (un `restart` ne relit pas l'environnement) |
| Sauvegardes mélangées entre deux personnes | même prénom + nom de profil, ou aucun nom (`default/`) | corriger le prénom et le nom dans Profil : le dossier du serveur en découle automatiquement |
| Rapport PDF absent du serveur | ancien serveur qui refusait `pdf-base64` | mettre à jour `config_serveur/main.py` et recréer le conteneur |
| Dépôt ou retrait SMS **non détecté**, aucune notification | autorisation **SMS** jamais accordée, ou retirée depuis les réglages d'Android | Profil → SMS → « Activer la détection » ; vérifier `adb shell dumpsys package com.akiba.app \| grep RECEIVE_SMS` (`granted=false` = rien ne peut arriver). `READ_SMS` à `granted=false` est normal et sans conséquence depuis l'Étape 52 |
| Notification arrivée mais opération **absente** de la page Notifications | notification effacée sans être touchée (`READ_SMS` était le seul filet et Android le refuse souvent : `granted=false`) | corrigé : le récepteur enregistre lui-même le SMS dans une file native chiffrée, vidée au démarrage et à chaque retour dans l'application — plus besoin de `READ_SMS`. Si l'opération manque encore, vérifier `adb shell run-as com.akiba.app ls shared_prefs` après le SMS (un `akiba_pending_sms.xml` doit apparaître) et le journal `AKIBA_SMS` |
| `flutter test` : fichier verrouillé `sqlcipher.dll` | processus précédent encore actif | relancer la commande |

---

## 13. Licence

Aucun fichier `LICENSE` n'est présent dans ce dépôt : le code est publié pour
consultation et réutilisation par son auteur. Ajoutez une licence explicite
(MIT, Apache-2.0, GPL…) si vous souhaitez autoriser officiellement la
réutilisation, la modification et la redistribution.
