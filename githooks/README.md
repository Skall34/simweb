# Hooks git versionnes (simweb)

Installation une fois par clone :

```
git config core.hooksPath githooks
```

## pre-push

Avant chaque push (branche **ou tag**) :

1. lance `simbridge/tests/run_all_tests.sh` (suites C# du client SimBridge +
   loopback UDP du protocole + lint PHP de `api/` et `includes/`) ;
2. si le push contient un fichier `.php`, `.sql`, `.ini` ou un fichier de
   `docker-test/`, lance la batterie de non-régression du site
   `docker-test/run_tests.sh` (Docker Desktop doit être démarré, environ
   10 minutes). Mode d'emploi : `docker-test/CAS_DE_TESTS.md`.

Si un test échoue, le push est annulé.
Bypass exceptionnel : `git push --no-verify`.

La suite 1 tourne aussi en CI dans `.github/workflows/test.yml`.
