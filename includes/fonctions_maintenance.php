<?php
/*
-------------------------------------------------------------
 Fichier : fonctions_maintenance.php
 Emplacement : includes/

 Description :
 Fonctions partagées pour la gestion de la maintenance des appareils.
 Utilisé par scripts/maintenance.php, api/api_import_vol_direct.php et pages/tresorier.php.
-------------------------------------------------------------
*/

/**
 * Part de la maintenance crash à la charge de la compagnie : l'assurance prend en charge 90 %
 * (comme pour le coût appareil du vol crashé, includes/calcul_cout.php). JF, 11/12/2026.
 */
const PART_COMPAGNIE_CRASH = 0.10;

/**
 * Coût de la maintenance crash payé par la compagnie, après l'assurance.
 * Seul calcul du montant : l'import d'un vol (api_import_vol_direct.php) et le cron maintenance.php l'utilisent.
 *
 * @param float $cout_maintenance     Coût de maintenance du type d'appareil (FLEET_TYPE.cout_maintenance)
 * @param float $multiplicateur_crash Multiplicateur crash (VARIABLES_CONFIG.multiplicateur_crash)
 * @return float Montant à la charge de la compagnie, arrondi au centime
 */
function coutMaintenanceCrash($cout_maintenance, $multiplicateur_crash) {
    return round((float)$cout_maintenance * (float)$multiplicateur_crash * PART_COMPAGNIE_CRASH, 2);
}

/**
 * Expression SQL : total des dépenses de maintenance d'un appareil (usure, rétro, crash).
 * La maintenance crash est rangée de deux façons dans finances_depenses.reference_id :
 * - par le cron maintenance.php (pilote SYSTEM) : id de l'appareil ;
 * - par l'import d'un vol (api_import_vol_direct.php) : id du vol (admin_annulation_vol.php s'en sert
 *   pour rembourser le crash d'un vol annulé). Ce crash compte pour l'appareil du vol, si le vol n'est pas annulé.
 *
 * @param string $alias Alias SQL de la table FLOTTE dans la requête appelante (ex. 'f')
 * @return string Expression SQL (COALESCE(...), jamais NULL)
 */
function sqlCoutMaintenanceAvion($alias = 'f') {
    $a = preg_replace('/[^A-Za-z0-9_]/', '', $alias);
    return "COALESCE((SELECT SUM(fdm.montant) FROM finances_depenses fdm WHERE"
        . " (fdm.reference_id = $a.id AND (fdm.type IN ('maintenance', 'maintenance_retro')"
        . " OR (fdm.type = 'maintenance_crash' AND fdm.commentaire LIKE '%Pilote: SYSTEM,%')))"
        . " OR (fdm.type = 'maintenance_crash' AND fdm.commentaire NOT LIKE '%Pilote: SYSTEM,%'"
        . " AND fdm.reference_id IN (SELECT cdm.id FROM CARNET_DE_VOL_GENERAL cdm WHERE cdm.appareil_id = $a.id AND cdm.annule = 0))), 0)";
}

/**
 * Enregistre une entrée dans MAINTENANCES_LOG.
 *
 * @param PDO    $pdo           Connexion PDO
 * @param int    $appareil_id   ID de l'appareil (FLOTTE.id)
 * @param string $type          Type de maintenance : 'usure', 'crash', 'sortie', 'sortie_crash'
 * @param int    $etat_avant    État de l'appareil avant maintenance
 * @param int    $etat_apres    État de l'appareil après maintenance
 * @param float|null $cout      Coût de la maintenance (null si pas de coût)
 * @param string $commentaire   Commentaire descriptif
 * @param string $logFile       Chemin du fichier de log
 */
function logMaintenance($pdo, $appareil_id, $type, $etat_avant, $etat_apres, $cout, $commentaire, $logFile) {
    try {
        $stmt = $pdo->prepare("
            INSERT INTO MAINTENANCES_LOG (appareil_id, type_maintenance, etat_avant, etat_apres, cout, commentaire)
            VALUES (:appareil_id, :type_maintenance, :etat_avant, :etat_apres, :cout, :commentaire)
        ");
        $stmt->execute([
            'appareil_id' => $appareil_id,
            'type_maintenance' => $type,
            'etat_avant' => $etat_avant,
            'etat_apres' => $etat_apres,
            'cout' => $cout,
            'commentaire' => $commentaire
        ]);
    } catch (PDOException $e) {
        logMsg("Erreur log MAINTENANCES_LOG : " . $e->getMessage(), $logFile);
    }
}
