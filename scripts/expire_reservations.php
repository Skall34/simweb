<?php
require_once __DIR__ . '/../includes/config.php';
require_once __DIR__ . '/../includes/db_connect.php';
require_once __DIR__ . '/../includes/log_func.php';
require_once __DIR__ . '/../includes/mail_utils.php';

// This script releases reservations older than configured hours (default 24h)
// and reservations stuck 'in_flight' (default 48h after the start of the flight, M-13)
try {
    $stmt = $pdo->query("SELECT valeur FROM VARIABLES_CONFIG WHERE nom = 'reservation_timeout_hours' LIMIT 1");
    $row = $stmt->fetch();
    $hours = $row ? intval($row['valeur']) : 24;

    $threshold = date('Y-m-d H:i:s', strtotime("-{$hours} hours"));

    // in_flight : vol jamais terminé (plantage du simulateur ou de SimAddon)
    $stmt = $pdo->query("SELECT valeur FROM VARIABLES_CONFIG WHERE nom = 'reservation_inflight_timeout_hours' LIMIT 1");
    $row = $stmt->fetch();
    $hoursInFlight = $row ? intval($row['valeur']) : 48;
    if ($hoursInFlight < 1) $hoursInFlight = 48;

    $thresholdInFlight = date('Y-m-d H:i:s', strtotime("-{$hoursInFlight} hours"));

    // find reservations older than threshold and still reserved
    $sel = $pdo->prepare("SELECT * FROM RESERVATIONS WHERE statut = 'reserved' AND date_reservation <= ?");
    $sel->execute([$threshold]);
    $rows = $sel->fetchAll(PDO::FETCH_ASSOC);

    // in_flight started before the in_flight threshold (date_reservation if date_debut is missing)
    $sel = $pdo->prepare("SELECT * FROM RESERVATIONS WHERE statut = 'in_flight' AND COALESCE(date_debut, date_reservation) <= ?");
    $sel->execute([$thresholdInFlight]);
    $rows = array_merge($rows, $sel->fetchAll(PDO::FETCH_ASSOC));

    $expiredDetails = [];
    foreach ($rows as $r) {
        $pdo->beginTransaction();
        try {
            // mark reservation expired (only if its status did not change since the SELECT)
            $upd = $pdo->prepare("UPDATE RESERVATIONS SET statut = 'expired', date_fin = NOW() WHERE id = ? AND statut = ?");
            $upd->execute([$r['id'], $r['statut']]);
            if ($upd->rowCount() === 0) {
                $pdo->rollBack();
                continue;
            }

            // free aircraft immat if no other active reservation uses it
            if (!empty($r['immat'])) {
                $chk = $pdo->prepare("SELECT COUNT(*) FROM RESERVATIONS WHERE immat = ? AND id <> ? AND statut IN ('reserved','in_flight')");
                $chk->execute([$r['immat'], $r['id']]);
                if ((int)$chk->fetchColumn() === 0) {
                    $upd2 = $pdo->prepare("UPDATE FLOTTE SET reservee = 0 WHERE immat = ?");
                    $upd2->execute([$r['immat']]);
                }
            }

            $pdo->commit();
            logMsg("Expire reservation id={$r['id']} statut={$r['statut']} immat={$r['immat']}", __DIR__ . '/logs/expire_reservations.log');
            // collect detail for mail
            $expiredDetails[] = $r;
        } catch (Exception $e) {
            if ($pdo->inTransaction()) $pdo->rollBack();
            logMsg("Failed to expire reservation id={$r['id']}: " . $e->getMessage(), __DIR__ . '/logs/expire_reservations.log');
        }
    }

    $expiredCount = count($expiredDetails);
    $timestamp = date('Y-m-d H:i:s');
    echo "Expired " . $expiredCount . " reservations (threshold: $threshold, in_flight: $thresholdInFlight)\n";
    logMsg("[$timestamp] Script execution - Threshold: $threshold - In flight threshold: $thresholdInFlight - Expired count: $expiredCount", __DIR__ . '/logs/expire_reservations.log');

    // Only send a summary email if at least one reservation was expired.
    if ($expiredCount <= 0) {
        echo "Aucune reservation expiree.\n";
        logMsg("[$timestamp] Aucune reservation expiree pour ce run", __DIR__ . '/logs/expire_reservations.log');
    } else {
        // Log detaille de chaque reservation expiree
        $expiredIds = array_map(function($x){ return $x['id']; }, $expiredDetails);
        $idsStr = implode(',', $expiredIds);
        
        // Log avec details pour chaque reservation
        foreach ($expiredDetails as $d) {
            $resId = $d['id'];
            $immat = $d['immat'] ?? 'N/A';
            $piloteId = $d['pilote_id'] ?? 'N/A';
            $ligneId = $d['ligne_id'] ?? 'N/A';
            $dateRes = $d['date_reservation'] ?? 'N/A';
            logMsg("[$timestamp] Expired: ID=$resId | Immat=$immat | Pilote=$piloteId | Ligne=$ligneId | Reserved=$dateRes", __DIR__ . '/logs/expire_reservations.log');
        }
        
        $debugMsg = "[$timestamp] Total expirees: $expiredCount | IDs: [$idsStr] | Rapport quotidien sera envoye a minuit.";
        echo $debugMsg . "\n";
        logMsg($debugMsg, __DIR__ . '/logs/expire_reservations.log');
    }
} catch (Exception $e) {
    echo "Error: " . $e->getMessage() . "\n";
}
