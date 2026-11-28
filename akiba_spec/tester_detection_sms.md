# Tester la détection des SMS financiers

Ce guide décrit les trois moyens de vérifier le module SMS (Flooz, Mixx by Yas,
banque) **sans faire un dépôt réel**. Les trois passent par le même code : le
texte est analysé localement, entre dans la file chiffrée, met à jour la
pastille de l'accueil, puis ouvre la modale de validation. Rien n'est écrit en
base avant « Valider ».

---

## 1. Bouton « SMS de test » (le plus simple, mode debug)

1. Lancer l'application en mode debug (`flutter run`).
2. Aller dans **Profil → SMS**.
3. Toucher **« SMS de test »** (visible uniquement en mode debug, à côté de
   « Relire des SMS »).
4. Un SMS de démonstration est injecté dans le vrai circuit : la modale de
   validation s'ouvre avec le sens (dépôt / retrait), le montant, l'opérateur et
   la date lus.
5. Trois échantillons tournent à chaque appui : Flooz (dépôt), Mixx by Yas
   (retrait avec frais), Orabank (débit).

Variantes à vérifier :

| Scénario | Comment | Attendu |
| --- | --- | --- |
| Extraits non confirmés au démarrage | Injecter un SMS, quitter la modale sans valider, tuer l'appli, relancer | La pastille de l'accueil affiche le nombre d'extraits et la modale s'ouvre automatiquement |
| Doublon | Injecter deux fois le même texte | Un seul extrait dans la file |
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
physique. Sur un téléphone, utiliser la méthode 1 ou un vrai SMS (méthode 3).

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
