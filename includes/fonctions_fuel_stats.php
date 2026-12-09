<?php
/*
-------------------------------------------------------------
 Fonctions : fonctions_fuel_stats.php
 Emplacement : includes/

 Description :
 Fonctions pures de calcul des statistiques de consommation carburant
 à partir des vols du CARNET_DE_VOL_GENERAL (consommation moyenne
 en kg/NM et kg/h par fleet_type), utilisées par api/api_fuel_stats.php.

 Unités :
 - fuel_depart / fuel_arrivee : kg (envoyés par SimAddon ; JF, 26/11/2026)
 - distance : miles nautiques (haversine, même rayon que ComputeFlightDistance)
 - durées : secondes (TIME_TO_SEC(temps_vol))

 Auteur :
 - Équipe de développement SimWeb
-------------------------------------------------------------
*/

if (!function_exists('fuel_stats_quartiles')) {

    /**
     * Quartiles Q1/Q3 d'une liste triée (méthode des médiannes de Tukey).
     * @param array $sortedVals valeurs numériques
     * @return array [Q1, Q3]
     */
    function fuel_stats_quartiles(array $sortedVals): array
    {
        $n = count($sortedVals);
        if ($n === 0) return [0.0, 0.0];
        sort($sortedVals);
        $median = function (array $a): float {
            $m = count($a);
            if ($m === 0) return 0.0;
            sort($a);
            $mid = intdiv($m, 2);
            return ($m % 2 === 1) ? (float)$a[$mid] : ((float)$a[$mid - 1] + (float)$a[$mid]) / 2.0;
        };
        $mid = intdiv($n, 2);
        $lower = array_slice($sortedVals, 0, $mid);
        $upper = ($n % 2 === 1) ? array_slice($sortedVals, $mid + 1) : array_slice($sortedVals, $mid);
        return [$median($lower), $median($upper)];
    }

    /**
     * Agrège des lignes de vols en statistiques de consommation par fleet_type.
     * Écarte les vols sans conso ou sans distance, puis applique un trim IQR
     * (Q1 - 1,5*IQR .. Q3 + 1,5*IQR) sur le ratio kg/NM de chaque vol.
     *
     * @param array $rows lignes ['fleet_type_id'=>int, 'fuel_kg'=>float, 'dist_nm'=>?float, 'duree_s'=>?float]
     * @return array [fleet_type_id => ['nb_vols','total_fuel_kg','total_nm','total_hours','conso_kg_per_nm','conso_kg_per_h']]
     */
    function fuel_stats_aggregate_rows(array $rows): array
    {
        $groups = [];
        foreach ($rows as $r) {
            $fuel  = floatval($r['fuel_kg'] ?? 0);
            $dist  = isset($r['dist_nm']) && $r['dist_nm'] !== null ? floatval($r['dist_nm']) : 0.0;
            $duree = isset($r['duree_s']) && $r['duree_s'] !== null ? floatval($r['duree_s']) : 0.0;
            if ($fuel <= 0 || $dist <= 0) continue;
            $fid = intval($r['fleet_type_id'] ?? 0);
            $groups[$fid][] = ['fuel' => $fuel, 'dist' => $dist, 'duree' => $duree];
        }

        $out = [];
        foreach ($groups as $fid => $items) {
            $ratios = [];
            foreach ($items as $it) $ratios[] = $it['fuel'] / $it['dist'];
            list($q1, $q3) = fuel_stats_quartiles($ratios);
            $iqr = $q3 - $q1;
            $lo = $q1 - 1.5 * $iqr;
            $hi = $q3 + 1.5 * $iqr;
            $kept = array_values(array_filter($items, function ($it) use ($lo, $hi) {
                $ratio = $it['fuel'] / $it['dist'];
                return $ratio >= $lo && $ratio <= $hi;
            }));
            if (count($kept) === 0) $kept = $items; // ne jamais tout rejeter

            // conso horaire : seulement le carburant des vols qui ont une durée (09/12/2026) ;
            // avant, un vol sans durée ajoutait son carburant sans ses heures et gonflait le kg/h
            $totalFuel = 0.0; $totalNm = 0.0; $totalH = 0.0; $fuelAvecDuree = 0.0;
            foreach ($kept as $it) {
                $totalFuel += $it['fuel'];
                $totalNm   += $it['dist'];
                if ($it['duree'] > 0) {
                    $totalH        += $it['duree'] / 3600.0;
                    $fuelAvecDuree += $it['fuel'];
                }
            }
            $out[$fid] = [
                'nb_vols'        => count($kept),
                'total_fuel_kg'  => round($totalFuel, 2),
                'total_nm'       => round($totalNm, 1),
                'total_hours'    => round($totalH, 2),
                'conso_kg_per_nm' => $totalNm > 0 ? round($totalFuel / $totalNm, 4) : null,
                'conso_kg_per_h'  => $totalH > 0  ? round($fuelAvecDuree / $totalH, 2)  : null,
                'fuel_kg_avec_duree' => $fuelAvecDuree, // interne : pour l'agrégat global, pas dans le JSON
            ];
        }
        return $out;
    }

    /**
     * Construit la réponse JSON complète : liste des fleet_types + leurs stats
     * + agrégat global (somme des totaux par groupe, donc pondéré).
     *
     * @param array $fleetTypes lignes ['id','label','type','nb_appareils']
     * @param array $rows lignes de vols (voir fuel_stats_aggregate_rows)
     * @param float|null $prixLitre prix du litre d'essence (VARIABLES_CONFIG)
     * @return array payload JSON
     */
    function fuel_stats_build_response(array $fleetTypes, array $rows, ?float $prixLitre): array
    {
        $stats = fuel_stats_aggregate_rows($rows);

        $fleetOut = [];
        $totFuel = 0.0; $totNm = 0.0; $totH = 0.0; $totVols = 0; $totFuelH = 0.0;
        foreach ($fleetTypes as $ft) {
            $fid = intval($ft['id']);
            $s = $stats[$fid] ?? null;
            $entry = [
                'id'             => $fid,
                'label'          => strval($ft['label'] ?? ('Fleet #' . $fid)),
                'type'           => strval($ft['type'] ?? ''),
                'nb_appareils'   => intval($ft['nb_appareils'] ?? 0),
                'nb_vols'        => $s['nb_vols'] ?? 0,
                'total_nm'       => $s['total_nm'] ?? 0.0,
                'total_fuel_kg'  => $s['total_fuel_kg'] ?? 0.0,
                'total_hours'    => $s['total_hours'] ?? 0.0,
                'conso_kg_per_nm' => $s['conso_kg_per_nm'] ?? null,
                'conso_kg_per_h'  => $s['conso_kg_per_h'] ?? null,
            ];
            $fleetOut[] = $entry;
            $totFuel += $entry['total_fuel_kg'];
            $totNm   += $entry['total_nm'];
            $totH    += $entry['total_hours'];
            $totVols += $entry['nb_vols'];
            $totFuelH += $s['fuel_kg_avec_duree'] ?? 0.0;
        }

        return [
            'generated_at' => date('c'),
            'units'        => ['fuel' => 'kg', 'distance' => 'NM'],
            'prix_kg'      => $prixLitre,
            'prix_litre'   => $prixLitre, // ancien nom, gardé pour les anciennes versions de fuel-planner
            'fleet_types'  => $fleetOut,
            'global'       => [
                'nb_vols'        => $totVols,
                'total_fuel_kg'  => round($totFuel, 2),
                'total_nm'       => round($totNm, 1),
                'total_hours'    => round($totH, 2),
                'conso_kg_per_nm' => $totNm > 0 ? round($totFuel / $totNm, 4) : null,
                'conso_kg_per_h'  => $totH > 0  ? round($totFuelH / $totH, 2)  : null,
            ],
        ];
    }
}
