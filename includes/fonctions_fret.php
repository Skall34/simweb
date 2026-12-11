<?php
/*
-------------------------------------------------------------
 Script : fonctions_fret.php
 Emplacement : includes/

 Description :
 Fret minimum des aéroports (JF, 11/12/2026 : les grands aéroports se vidaient et ne se remplissaient jamais).
 Utilisé par le cron du vendredi (scripts/update_fret.php) et par le bouton du menu super-admin.
-------------------------------------------------------------
*/

// En kg. Semaine la plus chargée vue dans les logs (07/2025 à 12/2026) : 152 t au départ d'un seul aéroport.
const FRET_MINIMUM_KG = 200000;

/**
 * Remonte au minimum tous les aéroports qui en ont moins. Sans effet sur les autres : relancer ne change rien.
 * @return int Nombre d'aéroports remontés
 */
function remonterFretMinimum(PDO $pdo): int {
    $stmt = $pdo->prepare("UPDATE AEROPORTS SET fret = :mini WHERE fret IS NULL OR fret < :seuil");
    $stmt->execute(['mini' => FRET_MINIMUM_KG, 'seuil' => FRET_MINIMUM_KG]);
    $n = $stmt->rowCount();
    if ($n > 0) {
        // Date de mise à jour des aéroports (lue par api_getLastAirportUpdate / SimAddon), comme le cron
        $pdo->prepare("INSERT INTO VARIABLES_CONFIG (nom, valeur) VALUES ('aeroports_last_admin_update', NOW()) ON DUPLICATE KEY UPDATE valeur = NOW()")->execute();
    }
    return $n;
}
