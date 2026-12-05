# Batterie de non-régression simweb

`run_tests.sh` teste le site dans des conteneurs Docker locaux (PHP 8.2 + MariaDB 11.8).
**Ne jamais la lancer contre la prod.** Elle n'utilise que la base locale et recrée ses données à chaque passage.

Le script fait foi : chaque cas y porte un code (`F1`, `A6`, `L4`...) et un libellé lisible.
`rapport_tests.html`, produit à chaque passage, liste tous les cas avec leur résultat.

## Lancer la batterie
1. Démarrer Docker Desktop. Il faut aussi `php`, `curl` et `python` sur le poste.
2. Dans Git Bash, depuis la racine du dépôt : `bash docker-test/run_tests.sh`
3. Résultat attendu : `== Résultat: N OK, 0 KO ==`. Le code de retour est 0 si tout passe.

Le premier passage crée `docker-test/config.ini` depuis `config.ini.example` (valeurs fictives).
Le conteneur web monte le dépôt lui-même : les logs du site (`scripts/logs/`) reçoivent les traces des tests.
Les mails partent vers `fake_smtp.py` (faux serveur, aucun vrai envoi) : sections 14 (crons financiers) et 21 (sonde mail).
Durée normale : environ 3 minutes. Une section 14 qui dure plusieurs minutes signale un faux SMTP injoignable (cas `C1m`).

## Quand elle tourne
- `githooks/pre-push` la lance dès qu'un push contient un fichier `.php`, `.sql`, `.ini` ou un fichier de `docker-test/`.
  Un seul KO bloque le push.
- Une fois par clone : `git config core.hooksPath githooks`.

## Règles pour ajouter un test
- **Rouge avant vert** : un test de correction doit échouer sur l'ancien code. Le vérifier avant de commiter.
- **Données au format de la prod** : partir de ce que l'ancien code écrit vraiment (l'exécuter), pas de ce que le nouveau code attend.
- **Parcours complets** : tester l'enchaînement réel des actions d'un utilisateur (connexion depuis SimAddon, navigation sur le site, envoi du vol...), pas seulement la fonction modifiée.
- Données fictives uniquement (`*.invalid`, callsigns `TST*`/`TEST*`) : le dépôt est public.
- Chaque section nettoie ce qu'elle crée.
