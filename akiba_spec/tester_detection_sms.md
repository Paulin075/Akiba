# Tester la détection des SMS financiers

Ce guide décrit les moyens de vérifier le module SMS (Flooz, Mixx by Yas,
banque) **sans faire un dépôt réel**. Tous passent par le même code : le texte
est analysé localement, entre dans la file chiffrée, met à jour la pastille de
l'accueil, puis ouvre la modale de validation. Rien n'est écrit en base avant
« Valider ».

> Le bouton **« SMS de test »** qui existait dans **Profil → SMS** (mode debug) a
> été **retiré** : l'écran Profil ne propose plus d'injecter un faux message.
> Le banc d'essai `adb` ci-dessous le remplace, et vérifie en plus le cas qui
> compte vraiment : l'application **fermée**.

Table des matières : **1.** banc d'essai `adb` (téléphone réel, application
fermée) · **2.** émulateur Android · **3.** vrai SMS.

---

## 1. Téléphone réel, **application fermée** (banc d'essai de débogage, `adb`)

C'est la preuve la plus complète : l'application est **tuée** (`force-stop`),
aucun bouton n'est touché, et le SMS arrive par le même code que le vrai
récepteur. Ce banc d'essai n'existe que dans un **build debug** : le récepteur
de test n'est pas déclaré dans l'APK publié.

```bash
# 1. Fermer complètement l'application
adb shell am force-stop com.akiba.app
adb shell pidof -s com.akiba.app        # doit ne rien afficher

# 2. Simuler la réception (build debug uniquement). Les guillemets protègent
#    le texte ; -f 0x20 réveille l'application arrêtée.
adb shell 'am broadcast -f 0x20 -a com.akiba.action.DEBUG_SMS \
  -p com.akiba.app --es sender FLOOZ \
  --es body "FLOOZ: Vous avez recu 25000 FCFA de KOFFI AMEGAN. Ref FL1234567."'

# 3. Vérifier la décision du récepteur
adb logcat -d | grep AKIBA_SMS
#   SMS financier reconnu, notification 4101 postée
#   expéditeur non financier, ignoré: <expéditeur>
#   notification non autorisée (permission ou réglage)

# 4. Voir la notification, puis appuyer dessus : l'application s'ouvre sur la
#    fiche préremplie (montant, opérateur, expéditeur, référence).
adb shell cmd statusbar expand-notifications
```

### Rien ne se passe : vérifier l'autorisation avant le code

Un SMS peut être « non reconnu » alors que le filtre est correct : sans
l'autorisation **RECEIVE_SMS**, Android ne livre rien au récepteur (aucune ligne
`AKIBA_SMS` dans le journal, aucune notification). L'état réel se lit sans
ouvrir l'application :

```bash
adb shell dumpsys package com.akiba.app | grep -E "RECEIVE_SMS: granted|POST_NOTIFICATIONS: granted"
#   RECEIVE_SMS: granted=false        → rien ne peut arriver
adb shell pm grant com.akiba.app android.permission.RECEIVE_SMS   # correction immédiate
```

Dans l'application, Profil → SMS → « Activer la détection » demande cette
autorisation ; l'écran relit désormais l'état système à chaque retour dans
l'application, pour ne plus afficher « Détection active » quand elle a été
retirée depuis les réglages d'Android.

`-f 0x20` (`FLAG_INCLUDE_STOPPED_PACKAGES`) est indispensable après un
`force-stop`, sinon Android ne livre pas le broadcast à l'application arrêtée.
Sur un téléphone en **Ne pas déranger**, la notification est silencieuse : c'est
le réglage du téléphone, pas un défaut de l'application.

Autres textes utiles (mêmes commandes, `body` remplacé) :

| Texte | Attendu |
| --- | --- |
| `MIXX BY YAS: Retrait de 5000 FCFA effectue. Frais 100 FCFA. Reference MX998877. Nouveau solde 12300 FCFA.` | Retrait, frais lus, opérateur Mixx by Yas |
| `ORABANK : Debit de 15000 FCFA sur votre compte le 27/11. Libelle : ACHAT. Reference ORB4455.` | Débit, banque Orabank, référence ORB4455 |
| `INFO: Cumulez des POINTS DE FIDELITE à chaque transaction et convertissez-les en ARGENT\nTransfert recu. \nMontant: 200,00 FCFA\nExpéditeur: 22899703820\nDate: 29/11/2026 22:34:31.\nNouveau solde Moov Money: 234,22 FCFA.\nTxn ID: 041113198345` (SMS Moov Money réel) | Entrée de 200 FCFA, support Flooz, référence `041113198345` (pas « ELITE » tiré de FIDELITE, pas le solde de 234,22) |
| `Bonjour, ton colis est arrive.` | Ignoré : aucune notification, journal « expéditeur non financier » ou « non reconnu » |

Variantes à vérifier :

| Scénario | Comment | Attendu |
| --- | --- | --- |
| Extraits non confirmés au démarrage | Diffuser un SMS, quitter la modale sans valider, tuer l'appli, relancer | La pastille de l'accueil affiche le nombre d'extraits et la modale s'ouvre automatiquement |
| Doublon | Diffuser deux fois le même texte | Un seul extrait dans la file |
| Ignorer | « Ignorer cet extrait » | L'extrait disparaît, aucune écriture, la pastille diminue |
| Valider | « Valider et enregistrer » | La saisie rapide s'ouvre préremplie ; après validation, le mouvement apparaît sur l'accueil et l'extrait quitte la file |

---

## 2. Émulateur Android : vrai SMS système de bout en bout

L'émulateur accepte un SMS entrant par la console :

```bash
adb emu sms send +22890000000 "Flooz : Vous avez recu 25000 FCFA de la part de KOFFI. Reference FL1234567."
```

Puis vérifier :

1. une notification **« Nouveau SMS financier »** apparaît (sans montant) ;
2. en la touchant, l'application s'ouvre sur la modale préremplie ;
3. si la notification est effacée **avant** d'ouvrir l'application, le texte est
   perdu pour Android : c'est la limite connue (voir la piste 211 de
   `IDEES_AMELIORATION.md`), sauf si l'application a déjà été ouverte entre
   temps (l'extrait est alors dans la file chiffrée).

Cette commande n'existe que sur un **émulateur** ; elle échoue sur un téléphone
physique. Sur un téléphone, utiliser la méthode 1 (banc d'essai `adb`) ou un
vrai SMS (méthode 3).

---

## 3. Téléphone physique : vrai SMS

Un vrai SMS de dépôt/retrait Flooz, Mixx by Yas ou d'une banque suffit : il n'y
a aucune raison de faire un dépôt exprès. Un virement reçu, un retrait DAB ou un
paiement marchand déclenche le même message.

Prérequis : **Profil → SMS → Activer la détection** (autorisation système
`RECEIVE_SMS` + `POST_NOTIFICATIONS`).

---

## Logs et captures, limités à l'application

```bash
# Journal complet de l'application seulement (même en arrière-plan)
adb logcat --pid=$(adb shell pidof -s com.akiba.app)

# Suivi continu écrit dans un fichier
adb logcat -v time --pid=$(adb shell pidof -s com.akiba.app) > akiba.log

# Captures d'écran
adb exec-out screencap -p > capture.png
```

Rappels :

- Aucun journal AKIBA ne contient de montant ni de texte de SMS ;
- en cas de crash, `adb logcat -b crash` suffit ;
- `adb shell dumpsys notification | grep -i akiba` liste les notifications
  AKIBA encore présentes.

---

## Vérifier le reste du parcours après un SMS

1. **Accueil** : l'icône de notification (en haut à droite) remplace l'ancien
   bouton d'apparence ; la pastille compte les extraits.
2. **Portefeuille → Comptes** : toucher la **somme** d'un compte ouvre la
   modification du solde ; l'écart est écrit comme un mouvement « Ajustement ».
3. **Profil → Apparence** : le changement de thème y est toujours disponible.
4. **Profil → tout en bas → Supprimer mon compte** : demande confirmation,
   supprime Drive + Home Lab si joignables, efface la base locale et ramène à
   l'écran de bienvenue.

---

## Cas : la notification a été effacée sans être touchée

1. Faire un envoi ou un dépôt réel, attendre la notification AKIBA.
2. **Effacer la notification** (glisser vers le côté) **sans la toucher**.
3. Revenir dans AKIBA : l'opération doit figurer dans la page Notifications,
   avec l'heure exacte du SMS.

Pourquoi : le texte du SMS ne vit que dans l'Intent de la notification, et
celui-ci disparaît avec elle. La file est donc reconstruite depuis la boîte de
réception du téléphone, relue à chaque retour au premier plan et à chaque
ouverture de la page Notifications. Deux conditions :

- l'autorisation **SMS** doit être accordée (`READ_SMS` inclus) :
  `adb shell dumpsys package com.akiba.app | grep READ_SMS` doit afficher
  `granted=true` ;
- seuls les SMS **arrivés après le dernier scan** sont repris : l'historique
  ancien de la boîte n'est jamais importé.

Un SMS dont la notification a été touchée ouvre la page immédiatement ; la
relecture de la boîte vient ensuite, ce qui rattrape aussi un second SMS dont
la notification a été écrasée (une seule notification est utilisée, id 4101).
