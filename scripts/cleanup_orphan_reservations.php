<?php
/*
-------------------------------------------------------------
 Script : cleanup_orphan_reservations.php
 Emplacement : scripts/

 Description :
 Script CRON de nettoyage des réservations orphelines.
 Détecte les réservations en statut 'in_flight' ou 'reserved' dont le vol
 correspondant a déjà été enregistré dans CARNET_DE_VOL_GENERAL.
 
 Cas traités :
 - Le client ACARS a soumis le vol mais n'a pas appelé api_complete_reservation
   (timeout réseau, crash du client, etc.)
 - La réservation reste bloquée en 'in_flight' alors que le vol est terminé

 Logique de matching :
 - Même pilote (pilote_id)
 - Même avion (immat = FLOTTE.immat via appareil_id)
 - Aéroports correspondant à la ligne (dans les deux sens)
 - Vol enregistré après la date de réservation

 Avions restés « en vol » (06/12/2026) :
 - Un vol en cours (Live_FLIGHTS) sans nouvelle position de SimAddon depuis 2 h est retiré, et
   son avion libéré (FLOTTE.en_vol = 0) si aucun autre vol en cours ne l'utilise.
 - Un avion marqué en_vol = 1 sans aucun vol en cours dans Live_FLIGHTS est libéré.
 - Un mail à l'administrateur (VA_ADMIN_EMAIL) liste les avions libérés ; aucun mail sinon.
 - Pendant un vol, SimAddon envoie sa position toutes les 30 s (api_update_status.php), même en pause.
 - Sans la migration 016 (colonne derniere_maj) : seul le second cas est traité, l'absence est tracée.

 Fréquence recommandée : toutes les 10-15 minutes (en prod : toutes les heures)

 Utilisation :
 - À lancer régulièrement via CRON (CLI) : php cleanup_orphan_reservations.php
 - Vérifier le log en cas d'anomalie.

 Auteur :
 - Équipe de développement SimWeb
-------------------------------------------------------------
*/

require_once __DIR__ . '/../includes/config.php';
require_once __DIR__ . '/../includes/db_connect.php';
require_once __DIR__ . '/../includes/log_func.php';
require_once __DIR__ . '/../includes/mail_utils.php';
require_once __DIR__ . '/../lang.php'; // t() pour le mail à l'administrateur

$logFile = __DIR__ . '/logs/cleanup_orphan_reservations.log';
$timestamp = date('Y-m-d H:i:s');

logMsg("[$timestamp] === Début du script cleanup_orphan_reservations ===", $logFile);

try {
    // Récupère toutes les réservations actives (reserved ou in_flight)
    $sql = "
        SELECT 
            r.id AS reservation_id,
            r.pilote_id,
            r.immat,
            r.statut,
            r.date_reservation,
            r.date_debut,
            lr.icao_dep,
            lr.icao_arr,
            p.callsign
        FROM RESERVATIONS r
        INNER JOIN LIGNES_REGULIERES lr ON r.ligne_id = lr.id
        INNER JOIN PILOTES p ON r.pilote_id = p.id
        WHERE r.statut IN ('reserved', 'in_flight')
    ";
    
    $stmt = $pdo->query($sql);
    $reservations = $stmt->fetchAll(PDO::FETCH_ASSOC);
    
    $cleanedCount = 0;
    $checkedCount = count($reservations);
    
    foreach ($reservations as $res) {
        // Cherche un vol correspondant dans CARNET_DE_VOL_GENERAL
        // On match sur : pilote, avion (via FLOTTE), aéroports de la ligne (dans les deux sens)
        // Vol doit être postérieur à la date de réservation
        
        $dateRef = $res['date_debut'] ?? $res['date_reservation'];
        
        $sqlVol = "
            SELECT c.id, c.date_vol, c.heure_arrivee, c.depart, c.destination
            FROM CARNET_DE_VOL_GENERAL c
            INNER JOIN FLOTTE f ON c.appareil_id = f.id
            WHERE c.pilote_id = :pilote_id
              AND f.immat = :immat
              AND (
                  (c.depart = :icao_dep AND c.destination = :icao_arr)
                  OR (c.depart = :icao_arr2 AND c.destination = :icao_dep2)
              )
              AND c.date_vol >= :date_ref
                            AND c.annule = 0
            ORDER BY c.date_vol DESC, c.id DESC
            LIMIT 1
        ";
        
        $stmtVol = $pdo->prepare($sqlVol);
        $stmtVol->execute([
            'pilote_id' => $res['pilote_id'],
            'immat' => $res['immat'],
            'icao_dep' => $res['icao_dep'],
            'icao_arr' => $res['icao_arr'],
            'icao_arr2' => $res['icao_arr'],
            'icao_dep2' => $res['icao_dep'],
            'date_ref' => $dateRef
        ]);
        
        $vol = $stmtVol->fetch(PDO::FETCH_ASSOC);
        
        if ($vol) {
            // Un vol correspondant existe ! On complète la réservation
            // Construire la date_fin à partir du vol (date_vol + heure_arrivee)
            $dateFin = $vol['date_vol'];
            if (!empty($vol['heure_arrivee'])) {
                $dateFin .= ' ' . $vol['heure_arrivee'];
            } else {
                $dateFin .= ' 23:59:59'; // Fallback si pas d'heure
            }
            
            $pdo->beginTransaction();
            try {
                // Marquer la réservation comme complétée avec la vraie date de fin du vol
                $updRes = $pdo->prepare("UPDATE RESERVATIONS SET statut = 'completed', date_fin = ? WHERE id = ?");
                $updRes->execute([$dateFin, $res['reservation_id']]);
                
                // Libérer l'avion
                $updFlotte = $pdo->prepare("UPDATE FLOTTE SET reservee = 0 WHERE immat = ?");
                $updFlotte->execute([$res['immat']]);
                
                $pdo->commit();
                $cleanedCount++;
                
                logMsg("[$timestamp] Réservation #{$res['reservation_id']} complétée (pilote: {$res['callsign']}, avion: {$res['immat']}, vol #{$vol['id']} du {$vol['date_vol']})", $logFile);
                
            } catch (Exception $e) {
                if ($pdo->inTransaction()) $pdo->rollBack();
                logMsg("[$timestamp] ERREUR réservation #{$res['reservation_id']}: " . $e->getMessage(), $logFile);
            }
        }
    }
    
    $msg = "[$timestamp] Terminé - Vérifiées: $checkedCount, Nettoyées: $cleanedCount";
    logMsg($msg, $logFile);
    echo $msg . "\n";
    
} catch (Exception $e) {
    $errMsg = "[$timestamp] ERREUR FATALE: " . $e->getMessage();
    logMsg($errMsg, $logFile);
    echo $errMsg . "\n";
    exit(1);
}

// ---------------------------------------------------------------------------
// Avions restés « en vol » (06/12/2026) : voir l'en-tête.
// ---------------------------------------------------------------------------
const VOL_BLOQUE_HEURES = 2;

$liberes = [];   // lignes du mail à l'administrateur
try {
    // 1. Vols en cours sans nouvelle position depuis VOL_BLOQUE_HEURES
    $perimes = [];
    try {
        $stmt = $pdo->query("SELECT Callsign, Avion, ICAO_Dep, ICAO_Arr, derniere_maj FROM Live_FLIGHTS
                             WHERE derniere_maj < NOW() - INTERVAL " . VOL_BLOQUE_HEURES . " HOUR");
        $perimes = $stmt->fetchAll(PDO::FETCH_ASSOC);
    } catch (PDOException $e) {
        if ($e->getCode() !== '42S22') {
            throw $e;
        }
        logMsg("[$timestamp] [VOLS] colonne Live_FLIGHTS.derniere_maj absente (migration 016) : vols sans position non vérifiés", $logFile);
    }
    foreach ($perimes as $v) {
        // la condition de date est reprise : une position reçue entre-temps garde le vol
        $del = $pdo->prepare("DELETE FROM Live_FLIGHTS WHERE Callsign = :cs
                              AND derniere_maj < NOW() - INTERVAL " . VOL_BLOQUE_HEURES . " HOUR");
        $del->execute(['cs' => $v['Callsign']]);
        if ($del->rowCount() === 0) {
            continue;
        }
        $upd = $pdo->prepare("UPDATE FLOTTE SET en_vol = 0 WHERE immat = :immat AND en_vol <> 0
                              AND NOT EXISTS (SELECT 1 FROM Live_FLIGHTS lf WHERE lf.Avion = :immat_live)");
        $upd->execute(['immat' => $v['Avion'], 'immat_live' => $v['Avion']]);
        logMsg("[$timestamp] [VOLS] vol en cours retiré : {$v['Callsign']}, {$v['Avion']}, {$v['ICAO_Dep']} -> {$v['ICAO_Arr']}, dernière position {$v['derniere_maj']}"
            . ($upd->rowCount() > 0 ? ", avion libéré" : ", avion gardé (autre vol en cours)"), $logFile);
        $liberes[] = t('script_vol_bloque_line_stale', [
            'immat' => $v['Avion'], 'callsign' => $v['Callsign'], 'dep' => $v['ICAO_Dep'],
            'arr' => ($v['ICAO_Arr'] ?? '') !== '' ? $v['ICAO_Arr'] : '?',
            'date' => date('d/m/Y H:i', strtotime($v['derniere_maj'])),
        ]);
    }

    // 2. Avions « en vol » sans aucun vol en cours
    $orphelins = $pdo->query("SELECT f.immat FROM FLOTTE f
                              WHERE f.en_vol <> 0
                                AND NOT EXISTS (SELECT 1 FROM Live_FLIGHTS lf WHERE lf.Avion = f.immat)")
                     ->fetchAll(PDO::FETCH_COLUMN);
    foreach ($orphelins as $immat) {
        $upd = $pdo->prepare("UPDATE FLOTTE SET en_vol = 0 WHERE immat = :immat AND en_vol <> 0
                              AND NOT EXISTS (SELECT 1 FROM Live_FLIGHTS lf WHERE lf.Avion = :immat_live)");
        $upd->execute(['immat' => $immat, 'immat_live' => $immat]);
        if ($upd->rowCount() > 0) {
            logMsg("[$timestamp] [VOLS] avion libéré : $immat (en vol sans vol en cours)", $logFile);
            $liberes[] = t('script_vol_bloque_line_orphan', ['immat' => $immat]);
        }
    }

    $msg = "[$timestamp] [VOLS] Terminé - avions ou vols libérés : " . count($liberes);
    logMsg($msg, $logFile);
    echo $msg . "\n";

    if (!empty($liberes)) {
        $subject = t('script_vol_bloque_subject', ['count' => count($liberes)]);
        $body = t('script_vol_bloque_intro', ['hours' => VOL_BLOQUE_HEURES]) . "\n\n"
              . implode("\n", $liberes) . "\n\n"
              . t('script_vol_bloque_outro');
        $mailResult = sendSummaryMail($subject, $body, VA_ADMIN_EMAIL);
        if ($mailResult === true || $mailResult === null || (is_array($mailResult) && !empty($mailResult['success']))) {
            logMsg("[$timestamp] [VOLS] Mail envoyé à l'administrateur (" . count($liberes) . " ligne(s))", $logFile);
        } else {
            $err = is_array($mailResult) ? ($mailResult['error'] ?? json_encode($mailResult, JSON_UNESCAPED_UNICODE)) : (string)$mailResult;
            logMsg("[$timestamp] [VOLS] ERREUR mail à l'administrateur : $err", $logFile);
        }
    }
} catch (Exception $e) {
    $errMsg = "[$timestamp] [VOLS] ERREUR : " . $e->getMessage();
    logMsg($errMsg, $logFile);
    echo $errMsg . "\n";
    exit(1);
}
