<?php
/*
-------------------------------------------------------------
 Script : api_fuel_stats.php
 Emplacement : api/

 Description :
 API REST en lecture seule retournant les statistiques de consommation
 carburant calculées depuis CARNET_DE_VOL_GENERAL, par fleet_type :
 consommation moyenne en kg/NM et en kg/h (réserve 30 min = 0,5 x conso horaire).

 Paramètres : aucun (GET)

 Réponse JSON :
 {
   "generated_at": "...", "units": {"fuel":"kg","distance":"NM"}, "prix_kg": 0.88, "prix_litre": 0.88 (ancien nom, même valeur),
   "fleet_types": [ {"id","label","type","nb_appareils","nb_vols","total_nm",
                     "total_fuel_kg","total_hours","conso_kg_per_nm","conso_kg_per_h"}, ... ],
   "global": { ...mêmes champs... }
 }
 - conso_kg_per_nm / conso_kg_per_h sont null si aucune donnée pour le fleet_type.
 - conso_kg_per_h = carburant des seuls vols qui ont une durée / leurs heures (09/12/2026 : un vol
   sans durée ne gonfle plus la conso horaire ; il compte toujours dans total_fuel_kg et le kg/NM).

 Fonctionnement :
 1. Liste les FLEET_TYPE avec le nombre d'appareils actifs de la FLOTTE.
 2. Récupère les vols non annulés (fuel_depart > fuel_arrivee) avec la distance
    orthodromique (haversine, NM) entre aéroports de départ/arrivée et la durée.
    Les crashs (note_du_vol = 1) sont écartés (16/12/2026) : depuis que l'arrivée à 0 kg est
    acceptée, ils comptaient tout le carburant du départ (le trim IQR ne les retirait pas).
 3. Agrège par fleet_type avec trim IQR des outliers (voir fonctions_fuel_stats.php).

 Utilisation (deux appelants : toute évolution de la réponse doit être vérifiée des deux côtés) :
 - Planificateur carburant desktop (repo skywings-fuel-planner).
 - Onglet « Fuel » de SimAddon (plugins/FuelPlannerPlugin) : lit generated_at, units, fleet_types[] (id, label,
   type, nb_vols, conso_kg_per_nm, conso_kg_per_h), global, prix_kg (ou prix_litre). Refuse toute la réponse
   si elle contient "error", si fleet_types est absent ou si units.fuel ne vaut pas exactement "kg".
   Copie locale : au plus une requête automatique par 24 h (nouvel essai 1 h après un échec), plus le bouton
   manuel (une par minute) et au plus 3 rafraîchissements par session pour un type d'avion inconnu.

 Auteur :
 - Équipe de développement SimWeb
-------------------------------------------------------------
*/
require_once __DIR__ . '/../includes/db_connect.php';
require_once __DIR__ . '/../includes/fonctions_fuel_stats.php';
header('Content-Type: application/json; charset=utf-8');

try {
    // 1. Fleet types + nombre d'appareils actifs
    $fleetTypes = $pdo->query("
        SELECT ft.id,
               ft.fleet_type AS label,
               ft.type,
               (SELECT COUNT(*) FROM FLOTTE f WHERE f.fleet_type = ft.id AND f.Actif = 1) AS nb_appareils
        FROM FLEET_TYPE ft
        ORDER BY ft.fleet_type
    ")->fetchAll(PDO::FETCH_ASSOC);

    // 2. Vols non annulés avec conso (kg), distance haversine (NM) et durée (s)
    $rows = $pdo->query("
        SELECT fl.fleet_type AS fleet_type_id,
               (c.fuel_depart - c.fuel_arrivee) AS fuel_kg,
               CASE
                 WHEN a1.latitude_deg IS NULL OR a2.latitude_deg IS NULL THEN NULL
                 ELSE 3440.065 * 2 * ASIN(SQRT(LEAST(1.0,
                      POWER(SIN(RADIANS(a2.latitude_deg - a1.latitude_deg) / 2), 2) +
                      COS(RADIANS(a1.latitude_deg)) * COS(RADIANS(a2.latitude_deg)) *
                      POWER(SIN(RADIANS(a2.longitude_deg - a1.longitude_deg) / 2), 2)
                 )))
               END AS dist_nm,
               TIME_TO_SEC(c.temps_vol) AS duree_s
        FROM CARNET_DE_VOL_GENERAL c
        JOIN FLOTTE fl ON fl.id = c.appareil_id
        LEFT JOIN AEROPORTS a1 ON a1.ident = c.depart
        LEFT JOIN AEROPORTS a2 ON a2.ident = c.destination
        WHERE c.annule = 0
          AND c.fuel_depart > c.fuel_arrivee
          AND c.fuel_depart > 0
          AND (c.note_du_vol IS NULL OR c.note_du_vol <> 1)
    ")->fetchAll(PDO::FETCH_ASSOC);

    // 3. Prix du carburant au kg (variable prix_litre_essence ; affichage d'un coût estimé côté client)
    $prixLitre = null;
    try {
        $st = $pdo->prepare("SELECT valeur FROM VARIABLES_CONFIG WHERE nom = 'prix_litre_essence'");
        $st->execute();
        $v = $st->fetchColumn();
        if ($v !== false) $prixLitre = round(floatval($v), 4);
    } catch (PDOException $e) {
        $prixLitre = null; // non bloquant
    }

    echo json_encode(fuel_stats_build_response($fleetTypes, $rows, $prixLitre), JSON_UNESCAPED_UNICODE);
} catch (PDOException $e) {
    http_response_code(500);
    error_log('api_fuel_stats : ' . $e->getMessage()); // détail dans le log PHP, pas pour le client public
    echo json_encode(['error' => 'Erreur lors du calcul des statistiques carburant.']);
}
