<?php
require_once __DIR__ . '/../includes/require_login.php';
require_once __DIR__ . '/../includes/db_connect.php';
require_once __DIR__ . '/../includes/log_func.php';
require_once __DIR__ . '/../includes/mail_utils.php';
require_once __DIR__ . '/../lang.php';

$pilote_id = $_SESSION['user']['id'];

// Jeton CSRF du formulaire de réservation (un par session ; perdu à la déconnexion : le formulaire est alors à renvoyer)
if (empty($_SESSION['reservation_csrf'])) {
    $_SESSION['reservation_csrf'] = bin2hex(random_bytes(32));
}
$csrfToken = $_SESSION['reservation_csrf'];

$ligne_id = isset($_GET['ligne_id']) ? intval($_GET['ligne_id']) : 0;
if ($ligne_id <= 0) {
    header('Location: lignes_regulieres.php');
    exit;
}

// Récupérer la ligne
$stmt = $pdo->prepare('SELECT * FROM LIGNES_REGULIERES WHERE id = ?');
$stmt->execute([$ligne_id]);
$ligne = $stmt->fetch(PDO::FETCH_ASSOC);
if (!$ligne) {
    header('Location: lignes_regulieres.php');
    exit;
}

// Récupérer la flotte disponible (non réservée) en joignant le libellé du fleet_type
// status=0 : sélectionnable ; controle_a_faire=1 exclu (réservé au vol de contrôle post-maintenance) ; avion en vol exclu (11/12/2026)
$stmt = $pdo->prepare('SELECT f.id, f.immat, f.fleet_type, COALESCE(ft.fleet_type, "") AS fleet_type_label FROM FLOTTE f LEFT JOIN FLEET_TYPE ft ON f.fleet_type = ft.id WHERE f.actif = 1 AND f.status=0 AND (f.controle_a_faire = 0 OR f.controle_a_faire IS NULL) AND (f.reservee = 0 OR f.reservee IS NULL) AND (f.en_vol = 0 OR f.en_vol IS NULL) ORDER BY f.immat');
$stmt->execute();
$flotte = $stmt->fetchAll(PDO::FETCH_ASSOC);

// Process reservation
$message = '';
$message_html = '';
// Check if the pilote already has an active reservation (reserved or in_flight)
$canReserve = true;
$stmtActive = $pdo->prepare("SELECT id, statut FROM RESERVATIONS WHERE pilote_id = ? AND statut IN ('reserved','in_flight') LIMIT 1");
$stmtActive->execute([$pilote_id]);
$active = $stmtActive->fetch(PDO::FETCH_ASSOC);
if ($active) {
    $canReserve = false;
    $message = t('reserver_ligne_error_already_active');
    $message_html = t('reserver_ligne_error_already_active_html');
}
$csrfRefuse = false;
$csrfRecu = $_POST['csrf_token'] ?? '';
if (!is_string($csrfRecu)) {
    $csrfRecu = ''; // tableau (csrf_token[]=...) : refusé sans alerte PHP
}
if ($_SERVER['REQUEST_METHOD'] === 'POST' && !hash_equals($csrfToken, $csrfRecu)) {
    $csrfRefuse = true;
    $message = t('reserver_ligne_error_csrf');
    $message_html = '';
    logMsg('[' . date('Y-m-d H:i:s') . "] Reservation refusee (jeton CSRF absent ou invalide) - pilote_id: $pilote_id - ligne_id: $ligne_id", __DIR__ . '/../scripts/logs/reservations.log');
}
if ($_SERVER['REQUEST_METHOD'] === 'POST' && !$csrfRefuse) {
    $immat = $_POST['immat'] ?? '';
    // Re-check at POST time to avoid race conditions
    $stmtActive2 = $pdo->prepare("SELECT id FROM RESERVATIONS WHERE pilote_id = ? AND statut IN ('reserved','in_flight') LIMIT 1 FOR UPDATE");
    $stmtActive2->execute([$pilote_id]);
    $active2 = $stmtActive2->fetch(PDO::FETCH_ASSOC);
    if ($active2) {
        $message = t('reserver_ligne_error_already_active_short');
        $message_html = t('reserver_ligne_error_already_active_html');
        $canReserve = false;
    }
    if (!$immat) {
        $message = t('reserver_ligne_error_no_aircraft');
    } else {
        if (!$canReserve) {
            // do not proceed
        } else {
        try {
            $pdo->beginTransaction();
            // Vérifier si l'appareil est toujours disponible (mêmes conditions que la liste : son état a pu changer depuis l'affichage)
            $stmtChk = $pdo->prepare('SELECT reservee, en_vol, actif, status, controle_a_faire FROM FLOTTE WHERE immat = ? FOR UPDATE');
            $stmtChk->execute([$immat]);
            $row = $stmtChk->fetch(PDO::FETCH_ASSOC);
            if (!$row) throw new Exception(t('reserver_ligne_error_aircraft_not_found'));
            if ($row['reservee']) {
                throw new Exception(t('reserver_ligne_error_aircraft_reserved'));
            }
            if ((int)$row['actif'] !== 1 || (int)$row['status'] !== 0 || (int)$row['controle_a_faire'] !== 0) {
                throw new Exception(t('reserver_ligne_error_aircraft_unavailable'));
            }
            if ((int)$row['en_vol'] !== 0) {
                throw new Exception(t('reserver_ligne_error_aircraft_in_flight'));
            }
            // Marquer l'avion comme réservé
            $stmtUpd = $pdo->prepare('UPDATE FLOTTE SET reservee = 1 WHERE immat = ?');
            $stmtUpd->execute([$immat]);
                // Rechercher une réservation existante pour cette paire (ligne_id, immat)
                // (la clé unique uniq_ligne_immat empêche d'insérer si une ligne existe déjà — même si elle est 'cancelled')
                $stmtExist = $pdo->prepare('SELECT id, statut FROM RESERVATIONS WHERE ligne_id = ? AND immat = ? LIMIT 1 FOR UPDATE');
                $stmtExist->execute([$ligne_id, $immat]);
                $existing = $stmtExist->fetch(PDO::FETCH_ASSOC);
                if ($existing) {
                    // Si elle est déjà réservée (statut 'reserved') par quelqu'un d'autre, bloquer
                    if ($existing['statut'] === 'reserved') {
                        throw new Exception(t('reserver_ligne_error_aircraft_reserved'));
                    }
                    // Réutiliser l'enregistrement existant (historique conservé)
                    $stmtUpdRes = $pdo->prepare('UPDATE RESERVATIONS SET pilote_id = ?, statut = ?, date_reservation = NOW(), date_debut = NULL, date_fin = NULL, acars_cle = NULL WHERE id = ?');
                    $stmtUpdRes->execute([$pilote_id, 'reserved', $existing['id']]);
                } else {
                    // Insérer une nouvelle réservation si aucune n'existe
                    $stmtIns = $pdo->prepare('INSERT INTO RESERVATIONS (ligne_id, pilote_id, immat, statut, date_reservation) VALUES (?, ?, ?, ?, NOW())');
                    $stmtIns->execute([$ligne_id, $pilote_id, $immat, 'reserved']);
                }
            $pdo->commit();
            $message = t('reserver_ligne_success');
            // Confirmation et redirection d'abord ; les mails (admin puis pilote, avec réessais) partent ensuite.
            // Avec PHP-FPM (OVH), fastcgi_finish_request() rend la main au navigateur avant les mails ;
            // sans (Apache mod_php du Docker local), la redirection arrive après les mails, comme avant.
            $_SESSION['flash_reserved'] = 1;
            session_write_close();
            header('Location: lignes_regulieres.php');
            ignore_user_abort(true); // un navigateur fermé n'interrompt pas l'envoi des mails
            if (function_exists('fastcgi_finish_request')) {
                fastcgi_finish_request();
            }
            // Mail à l'admin : HTML (carte d'embarquement) + version texte, voir mailReservationContenu()
            $timestamp = date('Y-m-d H:i:s');
            try {
                $callsign = $_SESSION['user']['callsign'] ?? '';
                // Ascii pour la ligne de log seulement
                $callsign_clean = iconv('UTF-8', 'ASCII//TRANSLIT//IGNORE', $callsign);
                $immat_clean = iconv('UTF-8', 'ASCII//TRANSLIT//IGNORE', $immat);
                $stmtPil = $pdo->prepare('SELECT prenom, nom FROM PILOTES WHERE id = ?');
                $stmtPil->execute([$pilote_id]);
                $pil = $stmtPil->fetch(PDO::FETCH_ASSOC) ?: [];
                // Type d'avion : déjà chargé dans la liste des appareils disponibles ($flotte)
                $typeAvion = '';
                foreach ($flotte as $a) {
                    if ($a['immat'] === $immat) {
                        $typeAvion = (string)$a['fleet_type_label'];
                        break;
                    }
                }
                $contenu = mailReservationContenu([
                    'callsign' => $callsign,
                    'pilote_id' => $pilote_id,
                    'pilote_nom' => trim(($pil['prenom'] ?? '') . ' ' . ($pil['nom'] ?? '')),
                    'icao_dep' => $ligne['icao_dep'],
                    'icao_arr' => $ligne['icao_arr'],
                    'ligne_id' => $ligne_id,
                    'immat' => $immat,
                    'type_avion' => $typeAvion,
                    'date' => time(),
                ]);

                logMsg("[$timestamp] Envoi mail reservation - Pilote: $callsign_clean - Ligne: {$ligne['icao_dep']}->{$ligne['icao_arr']} - Immat: $immat_clean", __DIR__ . '/../scripts/logs/reservations.log');
                
                $mailResult = sendSummaryMail($contenu['subject'], $contenu['html'], null, 10, ['altBody' => $contenu['text']]);
                if (is_array($mailResult)) {
                    // Nouveau format avec retry log
                    if ($mailResult['success']) {
                        logMsg("[$timestamp] SUCCESS: Mail reservation envoye avec succes apres {$mailResult['attempts']} tentative(s)", __DIR__ . '/../scripts/logs/reservations.log');
                    } else {
                        logMsg("[$timestamp] ERREUR: Echec envoi mail reservation: {$mailResult['error']}", __DIR__ . '/../scripts/logs/reservations.log');
                    }
                    // Enregistrer tous les logs de retry
                    foreach ($mailResult['log'] as $logLine) {
                        logMsg("[$timestamp] RETRY: $logLine", __DIR__ . '/../scripts/logs/reservations.log');
                    }
                } elseif ($mailResult !== true) {
                    // Ancien format (string = erreur)
                    logMsg("[$timestamp] ERREUR: Echec envoi mail reservation: $mailResult", __DIR__ . '/../scripts/logs/reservations.log');
                } else {
                    // Ancien format (true = succes premier coup)
                    logMsg("[$timestamp] SUCCESS: Mail reservation envoye avec succes", __DIR__ . '/../scripts/logs/reservations.log');
                }
            } catch (\Throwable $e) {
                // Throwable : une erreur dans le mail ne doit jamais empêcher la confirmation (réservation déjà enregistrée)
                logMsg("[$timestamp] EXCEPTION: Erreur mail reservation: " . $e->getMessage(), __DIR__ . '/../scripts/logs/reservations.log');
            }
            // Mail au pilote (sa langue, sauf s'il a décoché la case de « Mon Compte ») : bloc à part, son échec ne touche ni la réservation
            // ni le mail admin. Sans la migration 015 (colonnes absentes) : pas de mail pilote, tracé dans le log.
            try {
                $stmtP = $pdo->prepare('SELECT prenom, email, langue, mails_actifs FROM PILOTES WHERE id = ?');
                $stmtP->execute([$pilote_id]);
                $pp = $stmtP->fetch(PDO::FETCH_ASSOC) ?: [];
                if (empty($pp['mails_actifs'])) {
                    logMsg("[$timestamp] Mail pilote non envoye (desabonne) - pilote_id: $pilote_id", __DIR__ . '/../scripts/logs/reservations.log');
                } elseif (!filter_var($pp['email'] ?? '', FILTER_VALIDATE_EMAIL)) {
                    logMsg("[$timestamp] Mail pilote non envoye (adresse invalide) - pilote_id: $pilote_id", __DIR__ . '/../scripts/logs/reservations.log');
                } else {
                    $delai = 24;
                    $stmtD = $pdo->query("SELECT valeur FROM VARIABLES_CONFIG WHERE nom = 'reservation_timeout_hours' LIMIT 1");
                    $vD = $stmtD ? $stmtD->fetchColumn() : false;
                    if ($vD !== false && (int)$vD > 0) {
                        $delai = (int)$vD;
                    }
                    $cp = mailReservationPiloteContenu([
                        'callsign' => $_SESSION['user']['callsign'] ?? '',
                        'prenom' => $pp['prenom'] ?? '',
                        'icao_dep' => $ligne['icao_dep'],
                        'icao_arr' => $ligne['icao_arr'],
                        'ligne_id' => $ligne_id,
                        'immat' => $immat,
                        'type_avion' => $typeAvion ?? '',
                        'date' => time(),
                        'delai_heures' => $delai,
                    ], $pp['langue'] ?? 'fr');
                    // Trace avant l'envoi : une coupure du script par l'hébergeur se voit dans le log
                    logMsg("[$timestamp] Envoi mail pilote - pilote_id: $pilote_id - langue: " . ($pp['langue'] ?? 'fr'), __DIR__ . '/../scripts/logs/reservations.log');
                    // Moins critique que le mail admin : 3 essais, 30 s d'attente au plus (adresse morte : pas 2 min de blocage)
                    $rP = sendSummaryMail($cp['subject'], $cp['html'], $pp['email'], 3, ['altBody' => $cp['text'], 'maxTotalWaitSeconds' => 30]);
                    if ($rP === true || (is_array($rP) && !empty($rP['success']))) {
                        logMsg("[$timestamp] SUCCESS: Mail pilote envoye - pilote_id: $pilote_id - langue: " . ($pp['langue'] ?? 'fr'), __DIR__ . '/../scripts/logs/reservations.log');
                    } else {
                        $errP = is_array($rP) ? ($rP['error'] ?? '') : (string)$rP;
                        logMsg("[$timestamp] ERREUR: Echec envoi mail pilote - pilote_id: $pilote_id : $errP", __DIR__ . '/../scripts/logs/reservations.log');
                    }
                }
            } catch (\Throwable $e) {
                logMsg("[$timestamp] EXCEPTION: Erreur mail pilote: " . $e->getMessage(), __DIR__ . '/../scripts/logs/reservations.log');
            }
            exit;
        } catch (Exception $e) {
            $pdo->rollBack();
            $message = t('reserver_ligne_error_exception', ['error' => $e->getMessage()]);
            logMsg('Erreur réservation: ' . $e->getMessage(), __DIR__ . '/../scripts/logs/reservations.log');
        }
        }
    }
}

include __DIR__ . '/../includes/header.php';
include __DIR__ . '/../includes/menu_logged.php';
?>
<main>
    <h2><?= t('reserver_ligne_title', ['dep' => htmlspecialchars($ligne['icao_dep']), 'arr' => htmlspecialchars($ligne['icao_arr'])]) ?></h2>
    <?php if ($message || $message_html): ?>
        <div class="error-msg">
            <?= $message_html ? $message_html : htmlspecialchars($message) ?>
        </div>
    <?php endif; ?>
    <form method="post">
        <input type="hidden" name="csrf_token" value="<?= htmlspecialchars($csrfToken) ?>">
        <label for="immat"><?= t('reserver_ligne_label_immat') ?></label>
        <select name="immat" id="immat">
            <option value=""><?= t('reserver_ligne_select_default') ?></option>
            <?php foreach ($flotte as $a): ?>
                <option value="<?= htmlspecialchars($a['immat']) ?>"><?= htmlspecialchars($a['immat']) ?><?= $a['fleet_type_label'] !== '' ? ' (' . htmlspecialchars($a['fleet_type_label']) . ')' : '' ?></option>
            <?php endforeach; ?>
        </select>
        <div class="form-actions">
            <button type="submit" class="btn"><?= t('reserver_ligne_btn_confirm') ?></button>
            <button type="button" class="btn btn-secondary" id="cancelBtn"><?= t('reserver_ligne_btn_cancel') ?></button>
        </div>
    <script>
        document.getElementById('cancelBtn').addEventListener('click', function () {
            window.location.href = 'lignes_regulieres.php';
        });
    </script>
    </form>
</main>
<?php include __DIR__ . '/../includes/footer.php'; ?>
