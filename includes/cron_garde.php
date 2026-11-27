<?php
/*
-------------------------------------------------------------
 Script : cron_garde.php
 Emplacement : includes/

 Description :
 Garde contre la double exécution des crons qui créent des écritures
 financières (M-04) : assurance mensuelle, salaires.

 - cron_prendre_verrou() : verrou MySQL nommé (GET_LOCK). Si le même cron
   tourne déjà (deux lancements simultanés), le second s'arrête.
 - cron_option_force() : vrai si le script est lancé avec --force
   (relance volontaire par un administrateur, en ligne de commande).

 Le contrôle « déjà fait pour la période » reste dans chaque script,
 car il dépend de la table écrite.
-------------------------------------------------------------
*/
require_once __DIR__ . '/log_func.php';

/**
 * Prend le verrou du cron ou arrête le script.
 * Le verrou est libéré automatiquement à la fin du script (fin de connexion).
 */
function cron_prendre_verrou(PDO $pdo, $nom, $logFile)
{
    $stmt = $pdo->prepare("SELECT GET_LOCK(?, 0)");
    $stmt->execute(['skywings_cron_' . $nom]);
    if ((int)$stmt->fetchColumn() !== 1) {
        logMsg("[$nom] ⚠ Déjà en cours d'exécution : ce lancement s'arrête sans rien faire.", $logFile);
        echo "[$nom] Déjà en cours d'exécution : arrêt.\n";
        exit(0);
    }
}

/**
 * Vrai si le script a été lancé avec --force (ligne de commande uniquement).
 */
function cron_option_force()
{
    global $argv;
    return PHP_SAPI === 'cli' && is_array($argv ?? null) && in_array('--force', $argv, true);
}
