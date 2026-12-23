# Batterie de non-régression simweb

`run_tests.sh` teste le site dans des conteneurs Docker locaux (PHP 8.2 + MariaDB 11.8).
**Ne jamais la lancer contre la prod.** Elle n'utilise que la base locale et recrée ses données à chaque passage.

Le script fait foi : chaque cas y porte un code (`F1`, `A6`, `L4`...) et un libellé lisible.
`rapport_tests.html`, produit à chaque passage, liste tous les cas avec leur résultat.

## Lancer la batterie
1. Démarrer Docker Desktop. Il faut aussi `php`, `curl` et `python` sur le poste.
2. Dans Git Bash, depuis la racine du dépôt : `bash docker-test/run_tests.sh`
3. Résultat attendu : `== Résultat: N OK, 0 KO ==`. Le code de retour est 0 si tout passe.

Batterie partielle pendant le travail : `SECTIONS="23 25" bash docker-test/run_tests.sh` joue les sections 0 et 1 (Docker, données) puis seulement celles demandées (environ 30 s au lieu de 4 min). Des sections sautées, le script garde les fonctions écrites sur une ligne et les identifiants `PID`, `PID2`, `AID` ; si une section a besoin d'autre chose défini plus haut, ajouter la section qui le définit.

Le premier passage crée `docker-test/config.ini` depuis `config.ini.example` (valeurs fictives).
Le conteneur web monte le dépôt lui-même : les logs du site (`scripts/logs/`) reçoivent les traces des tests.
Les mails partent vers `fake_smtp.py` (faux serveur, aucun vrai envoi) : sections 14 (crons financiers), 21 (sonde mail ; MP1 à MP9 en `transport = smtp`, MP10 à MP22 : repli sur `mail()`, mail accentué avec pièce jointe, refus d'adresse sans repli, `mail()` désactivé ; section 47 : inscription, lien de confirmation et mot de passe oublié reçus par `mail()` quand le SMTP refuse le quota, modes `auto`/`smtp`/`mail`, quota d'OVH simulé par le destinataire `ovhquota@` de `fake_smtp.py`, `sendmail_path` écrit dans `/tmp/via_mail.eml`), 22 (rotation des logs), 23 (mail de réservation en HTML), 25 (mail au pilote dans sa langue, case « Mon Compte » et son jeton CSRF, langue enregistrée, code sans la migration 015 et rollback) et 28 (mails d'un vol au pilote et à l'admin, envoyés après la réponse ; saisie manuelle limitée à son indicatif).
Section 28 : `fake_smtp.py 25 - muet` (troisième argument « muet ») accepte la connexion et ne répond jamais : le vol (SimAddon) et la page de saisie manuelle doivent répondre en moins de 5 s quand le serveur SMTP est bloqué. Les mails partant après la réponse, les tests attendent leur trace dans le log (`attendre_log`, 10 s au plus, seulement les lignes écrites depuis la requête). La limite horaire est vérifiée en posant 5 rejets en base, puis un 6e vol. La section n'attend jamais les réessais du SMTP bloqué : relancée moins de 40 s après la précédente, elle attend d'abord le reste de ces 40 s (`_fin28`), pour que ces réessais ne tombent pas dans son faux SMTP.
La section 1 applique la migration `015_pilotes_langue_mails.sql` si la colonne `PILOTES.langue` manque (base créée avant le lot 2), puis `016_verifications_email.sql` si la table `verifications_email` manque, et prend un jeton de formulaire d'inscription (`REGTOK`, 3 s d'attente une fois) que les sections qui postent `register.php` envoient dans `t_form`.
Section 45 (validation du compte par mail, 22/12/2026) : faux SMTP `simweb-smtp-verif` (dossier `_mail_verif`, supprimé en fin de section), 83 contrôles : jeton signé du formulaire, piège à robots, compte inactif, lien (GET sans effet, POST confirme), renvoi, nettoyage, transaction compte + jeton, boutons admin.
Section 46 (testeur, mêmes jour) : parcours réels (SimAddon, mot de passe oublié, formulaire renvoyé, double clic, admin, serveur SMTP muet), 38 contrôles.
Section 48 (plafond du site et un mail par adresse et par 2 minutes, 23/12/2026) : mot de passe oublié et renvoi du lien ; plafond de 20 demandes par heure (actions `forgot_global`, `verif_renvoi_global`), fenêtre d'une heure qui repart, lien de moins de 2 minutes (aucun nouveau mail) et de plus de 2 minutes (nouvelle tentative), envoi raté qui efface son lien, plafonds indépendants entre eux et de celui des inscriptions. Sans faux SMTP : PL5 et PL5d ne vérifient que le message d'échec d'envoi (SMTP refusé tout de suite).
En sections 23 et 25, `fake_smtp.py` reçoit un second argument (un dossier) et y écrit le dernier message accepté (`dernier.eml`) et un fichier par destinataire (`rcpt_<partie locale de l'adresse>.eml`, pour distinguer le mail admin du mail pilote) ; `lire_mail.py <fichier.eml> sujet|type|html|texte` le décode pour vérifier l'objet, le type MIME et le contenu des parties HTML et texte.
La section 22 lance `scripts/rotate_logs.php` dans une image `php:8.4-cli` avec l'extension zip (`simweb-php84-zip`, construite au premier passage), sur un dossier de logs jetable, jamais sur `scripts/logs/`. `ROTATE=chemin/vers/un/autre/rotate_logs.php` la rejoue sur une autre version du script (rouge sur l'ancien code).
Durée normale : environ 3 minutes (plus au premier passage, le temps de construire l'image `simweb-php84-zip` de la section 22). Une section 14 qui dure plusieurs minutes signale un faux SMTP injoignable (cas `C1m`).

## Quand elle tourne
- `githooks/pre-push` (JF, 07/12/2026) ne joue que les sections touchées par le push : `python docker-test/sections_a_jouer.py <base> <commit>` affiche `RIEN`, `TOUT` ou la liste. Une section est touchée si elle cite un fichier modifié, ou un fichier qui inclut un `includes/*` modifié, ou si son texte a changé ; pour `lang/*.php`, si elle cite une clé ou un texte modifié. Un fichier qu'aucune section ne cite, le schéma SQL ou l'en-tête de `run_tests.sh` : batterie complète. `TOUT=1 git push` force la batterie complète.
  Dépendances (09/12/2026) : une section choisie entraîne celles dont elle a besoin, calculées en lisant `run_tests.sh` (variable ou fonction sur plusieurs lignes définie par une section précédente). Ex. : la 16 entraîne la 11 (`PID2`, pilote TEST02), la 19 entraîne la 18 (`PW1`). Liste : `python docker-test/sections_a_jouer.py --deps` ; tests : `python docker-test/test_sections_a_jouer.py`. Une section jouée seule doit passer avec ses dépendances : `SECTIONS="<section et ses dépendances>"`.
  Un seul KO bloque le push.
- **Batterie complète : une seule fois, avant chaque livraison FTP.**
- Une fois par clone : `git config core.hooksPath githooks`.

## Règles pour ajouter un test
- **Budget : 30 s par section** (en rouge dans le suivi `_ia/outils/suivi_tests.py`). Pas d'attente de réessais ni de délais : vérifier ce qui se décide tout de suite, poser les données en base plutôt que rejouer N requêtes.
- **Rouge avant vert** : un test de correction doit échouer sur l'ancien code. Le vérifier avant de commiter.
- **Données au format de la prod** : partir de ce que l'ancien code écrit vraiment (l'exécuter), pas de ce que le nouveau code attend.
- **Parcours complets** : tester l'enchaînement réel des actions d'un utilisateur (connexion depuis SimAddon, navigation sur le site, envoi du vol...), pas seulement la fonction modifiée.
- Données fictives uniquement (`*.invalid`, callsigns `TST*`/`TEST*`) : le dépôt est public.
- Chaque section nettoie ce qu'elle crée.
