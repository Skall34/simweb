<?php
require_once __DIR__ . '/../includes/require_login.php';
require_once __DIR__ . '/../includes/db_connect.php';
require_once __DIR__ . '/../includes/log_func.php';
require_once __DIR__ . '/../includes/mot_de_passe.php';
require_once __DIR__ . '/../includes/format_heures.php';
require_once __DIR__ . '/../lang.php'; // t() sert avant header.php (libellé « Autres » du graphique)

$id = $_SESSION['user']['id'];

// Jeton CSRF des formulaires « mot de passe », « mails » et « annuler la réservation » (un par session, comme reserver_ligne.php)
if (empty($_SESSION['compte_csrf'])) {
    $_SESSION['compte_csrf'] = bin2hex(random_bytes(32));
}
$csrfCompte = $_SESSION['compte_csrf'];
$csrfRecu = $_POST['csrf_token'] ?? '';
if (!is_string($csrfRecu)) {
    $csrfRecu = '';
}
$csrfCompteOk = hash_equals($csrfCompte, $csrfRecu);

// Récupération des infos du pilote
$stmt = $pdo->prepare('SELECT * FROM PILOTES WHERE id = ?');
$stmt->execute([$id]);
$pilote = $stmt->fetch();

// Récupérer le dernier salaire versé
$stmt = $pdo->prepare('SELECT montant, date_de_paiement FROM SALAIRES WHERE id_pilote = ? ORDER BY date_de_paiement DESC LIMIT 1');
$stmt->execute([$id]);
$dernier_salaire = $stmt->fetch();
// Récupérer le libellé du grade
$grade_nom = '';
if (!empty($pilote['grade_id'])) {
    $stmt = $pdo->prepare('SELECT nom FROM GRADES WHERE id = ?');
    $stmt->execute([$pilote['grade_id']]);
    $grade_nom = $stmt->fetchColumn();
}

// Nombre de vols
$stmt = $pdo->prepare('SELECT COUNT(*) FROM CARNET_DE_VOL_GENERAL WHERE pilote_id = ? AND annule = 0');
$stmt->execute([$id]);
$nb_vols = $stmt->fetchColumn();
// Nombre d'heures de vol
$stmt = $pdo->prepare('SELECT SUM(TIME_TO_SEC(temps_vol)) FROM CARNET_DE_VOL_GENERAL WHERE pilote_id = ? AND annule = 0');
$stmt->execute([$id]);
$total_sec = (int)$stmt->fetchColumn();

// Temps de vol par type d'avion (camembert) : les 5 premiers, le reste en « Autres »
$stmt = $pdo->prepare('SELECT ft.fleet_type, SUM(TIME_TO_SEC(c.temps_vol)) AS secondes FROM CARNET_DE_VOL_GENERAL c LEFT JOIN FLOTTE f ON c.appareil_id = f.id LEFT JOIN FLEET_TYPE ft ON f.fleet_type = ft.id WHERE c.pilote_id = ? AND c.annule = 0 GROUP BY ft.fleet_type HAVING secondes > 0 ORDER BY secondes DESC');
$stmt->execute([$id]);
$temps_types = [];
foreach ($stmt->fetchAll(PDO::FETCH_ASSOC) as $i => $ligne) {
    if ($i < 5 && $ligne['fleet_type'] !== null) {
        $temps_types[] = [$ligne['fleet_type'], (int)$ligne['secondes']];
    } else {
        $autres = ($autres ?? 0) + (int)$ligne['secondes'];
    }
}
if (!empty($autres)) {
    $temps_types[] = [t('account_type_others'), $autres];
}
// Recettes rapportées
$stmt = $pdo->prepare('SELECT SUM(cout_vol) FROM CARNET_DE_VOL_GENERAL WHERE pilote_id = ? AND annule = 0');
$stmt->execute([$id]);
$recettes = (float)$stmt->fetchColumn();

// 3 aéroports les plus fréquentés : départs et arrivées, un vol local ne compte qu'une fois
$stmt = $pdo->prepare('SELECT v.icao, COUNT(DISTINCT v.id) AS freq FROM (SELECT id, depart AS icao FROM CARNET_DE_VOL_GENERAL WHERE pilote_id = ? AND annule = 0 UNION ALL SELECT id, destination FROM CARNET_DE_VOL_GENERAL WHERE pilote_id = ? AND annule = 0) v WHERE v.icao <> \'\' GROUP BY v.icao ORDER BY freq DESC, v.icao LIMIT 3');
$stmt->execute([$id, $id]);
$aeroports = $stmt->fetchAll();

// Changement de mot de passe
$message = '';
if (isset($_POST['old_password'], $_POST['new_password'], $_POST['new_password_confirm'])) {
    $old = $_POST['old_password'];
    $new = $_POST['new_password'];
    $new_confirm = $_POST['new_password_confirm'];
    if (!$csrfCompteOk) {
        $message = 'account_error_csrf';
    } elseif ($new !== $new_confirm) {
        $message = 'account_password_mismatch';
    } elseif (mot_de_passe_trop_court($new)) {
        $message = 'password_too_short';
    } elseif (password_verify($old, $pilote['password'])) {
        $hash = password_hash($new, PASSWORD_DEFAULT);
        $stmt = $pdo->prepare('UPDATE PILOTES SET password = ? WHERE id = ?');
        $stmt->execute([$hash, $id]);
        // G-13 : les jetons SimAddon donnés avec l'ancien mot de passe ne valent plus rien
        $nbJetons = revoquer_jetons_simaddon($pdo, $id);
        session_regenerate_id(true);
        logMsg('Pilote ' . $id . ' : mot de passe changé, ' . $nbJetons . ' jeton(s) SimAddon révoqué(s)', __DIR__ . '/../scripts/logs/login.log');
        $message = 'account_password_changed';
    } else {
        $message = 'account_password_wrong';
    }
}

// Mails de réservation et de vol (PILOTES.mails_actifs, migration 015) ; salaire et promotion partent toujours
$messageMails = '';
if (isset($_POST['mails_pref']) && !$csrfCompteOk) {
    $message = 'account_error_csrf';
} elseif (isset($_POST['mails_pref'])) {
    $actif = isset($_POST['mails_actifs']) ? 1 : 0;
    try {
        $pdo->prepare('UPDATE PILOTES SET mails_actifs = ? WHERE id = ?')->execute([$actif, $id]);
        $pilote['mails_actifs'] = $actif;
        $messageMails = 'account_mails_saved';
        logMsg('Pilote ' . $id . ' : mails de reservation et de vol ' . ($actif ? 'reactives' : 'coupes') . ' (Mon compte)', __DIR__ . '/../scripts/logs/login.log');
    } catch (\Throwable $e) {
        $messageMails = '';
    }
}

// Annulation d'une réservation (POST)
if (isset($_POST['cancel_reservation_id']) && !$csrfCompteOk) {
    $message = 'account_error_csrf';
} elseif (isset($_POST['cancel_reservation_id'])) {
    $res_id = intval($_POST['cancel_reservation_id']);
    try {
        $pdo->beginTransaction();
        // verrouille la réservation
        $chk = $pdo->prepare('SELECT * FROM RESERVATIONS WHERE id = ? AND pilote_id = ? FOR UPDATE');
        $chk->execute([$res_id, $id]);
        $r = $chk->fetch(PDO::FETCH_ASSOC);
        if (!$r) {
            $pdo->rollBack();
            $message = 'account_reservation_not_found';
        } elseif ($r['statut'] !== 'reserved' && $r['statut'] !== 'in_flight') {
            $pdo->rollBack();
            $message = 'account_reservation_bad_status';
        } else {
            // annule la réservation
            $upd = $pdo->prepare("UPDATE RESERVATIONS SET statut = 'cancelled' WHERE id = ?");
            $upd->execute([$res_id]);
            // libère l'appareil si immat renseignée
            if (!empty($r['immat'])) {
                $free = $pdo->prepare('UPDATE FLOTTE SET reservee = 0 WHERE immat = ?');
                $free->execute([$r['immat']]);
            }
            $pdo->commit();
            $message = 'account_reservation_cancelled';
                logMsg("Pilote {$id} a annulé la réservation id={$res_id} immat=" . ($r['immat'] ?? ''), __DIR__ . '/../scripts/logs/reservations.log');
        }
    } catch (Exception $e) {
        if ($pdo->inTransaction()) $pdo->rollBack();
        $message = 'account_reservation_cancel_error';
            logMsg('Erreur annulation reservation: ' . $e->getMessage(), __DIR__ . '/../scripts/logs/reservations.log');
    }
}

// Récupérer les réservations actives du pilote
$stmt = $pdo->prepare("SELECT r.*, lr.icao_dep, lr.icao_arr FROM RESERVATIONS r LEFT JOIN LIGNES_REGULIERES lr ON r.ligne_id = lr.id WHERE r.pilote_id = ? AND (r.statut = 'reserved' or r.statut = 'in_flight') ORDER BY r.date_reservation DESC");
$stmt->execute([$id]);
$reservations = $stmt->fetchAll(PDO::FETCH_ASSOC);

include __DIR__ . '/../includes/header.php';
include __DIR__ . '/../includes/menu_logged.php';
?>

<main>
    <h2><?= t('account_title') ?></h2>
    <?php
    if ($message) {
        $texte = t($message, ['min' => MOT_DE_PASSE_LONGUEUR_MIN]);
        $isSuccess = in_array($message, ['account_password_changed', 'account_reservation_cancelled'], true);
        echo "<div class='" . ($isSuccess ? 'message-success' : 'message-error') . "'>" . htmlspecialchars($texte, ENT_QUOTES) . "</div>";
    }
    if ($messageMails) {
        echo "<div class='message-success'>" . htmlspecialchars(t($messageMails), ENT_QUOTES) . "</div>";
    }
    ?>

    <div class="account-grid">
        <div class="compte-section full-width">
            <h3><?= t('account_reserved_line_title') ?></h3>
            <?php if (count($reservations) === 0): ?>
                <p><?= t('account_no_active_reservation') ?></p>
            <?php else: ?>
                <table class="table-skywings mt-8">
                    <thead>
                        <tr>
                            <th><?= t('account_table_line') ?></th>
                            <th><?= t('account_table_immat') ?></th>
                            <th><?= t('account_table_date_reservation') ?></th>
                            <th></th>
                        </tr>
                    </thead>
                    <tbody>
                        <?php foreach ($reservations as $res): ?>
                            <tr>
                                <td><?= htmlspecialchars(($res['icao_dep'] ?? '---') . ' → ' . ($res['icao_arr'] ?? '---')) ?></td>
                                <td><?= htmlspecialchars($res['immat'] ?? '') ?></td>
                                <td><?php
                                    try {
                                        $dtr = new DateTime($res['date_reservation']);
                                        echo $dtr->format('d-m-Y H:i');
                                    } catch (Exception $e) {
                                        echo htmlspecialchars($res['date_reservation']);
                                    }
                                ?></td>
                                <td>
                                    <form method="post" class="form-cancel-reservation">
                                        <input type="hidden" name="csrf_token" value="<?= htmlspecialchars($csrfCompte) ?>">
                                        <input type="hidden" name="cancel_reservation_id" value="<?= intval($res['id']) ?>">
                                        <button type="submit" class="btn"><?= t('account_cancel_button') ?></button>
                                    </form>
                                </td>
                            </tr>
                        <?php endforeach; ?>
                    </tbody>
                </table>
            <?php endif; ?>
        </div>

        <div class="left-column">
            <div class="compte-section">
                <h3><?= t('account_personal_info_title') ?></h3>
                <div class="compte-infos">
                    <p><strong><?= t('account_label_callsign') ?></strong> <?= htmlspecialchars($pilote['callsign']) ?></p>
                    <p><strong><?= t('account_label_nom') ?></strong> <?= htmlspecialchars($pilote['nom'] ?? '') ?></p>
                    <p><strong><?= t('account_label_prenom') ?></strong> <?= htmlspecialchars($pilote['prenom'] ?? '') ?></p>
                    <p><strong><?= t('account_label_email') ?></strong> <?= htmlspecialchars($pilote['email'] ?? '') ?></p>
                    <p><strong><?= t('account_label_grade') ?></strong> <?= htmlspecialchars($grade_nom) ?></p>
                    <p><strong><?= t('account_label_revenus') ?></strong> <?= isset($pilote['revenus']) ? number_format($pilote['revenus'], 2, ',', ' ') : '0,00' ?> €</p>
                </div>
            </div>

            <div class="compte-section">
                <h3><?= t('account_change_password_title') ?></h3>
                <form method="post" class="form-mdp">
                    <input type="hidden" name="csrf_token" value="<?= htmlspecialchars($csrfCompte) ?>">
                    <div class="form-row">
                        <label for="old_password"><?= t('account_label_old_password') ?></label>
                        <input type="password" name="old_password" id="old_password" required>
                    </div>
                    <div class="form-row">
                        <label for="new_password"><?= t('account_label_new_password') ?></label>
                        <input type="password" name="new_password" id="new_password" required minlength="<?= MOT_DE_PASSE_LONGUEUR_MIN ?>">
                    </div>
                    <div class="form-row">
                        <label for="new_password_confirm"><?= t('account_label_confirm_new_password') ?></label>
                        <input type="password" name="new_password_confirm" id="new_password_confirm" required minlength="<?= MOT_DE_PASSE_LONGUEUR_MIN ?>">
                    </div>
                    <div class="form-row">
                        <button type="submit" class="btn"><?= t('account_change_button') ?></button>
                    </div>
                </form>
            </div>

            <?php if (array_key_exists('mails_actifs', $pilote ?: [])): ?>
            <div class="compte-section">
                <h3><?= t('account_mails_title') ?></h3>
                <form method="post" class="form-mails">
                    <input type="hidden" name="mails_pref" value="1">
                    <input type="hidden" name="csrf_token" value="<?= htmlspecialchars($csrfCompte) ?>">
                    <label class="checkbox-inline">
                        <input type="checkbox" name="mails_actifs" value="1"<?= !empty($pilote['mails_actifs']) ? ' checked' : '' ?>>
                        <?= t('account_mails_label') ?>
                    </label>
                    <p class="form-mails-note"><?= t('account_mails_note') ?></p>
                    <button type="submit" class="btn"><?= t('account_mails_save') ?></button>
                </form>
            </div>
            <?php endif; ?>
        </div>

        <div class="right-column">
            <div class="compte-section">
                <h3><?= t('account_last_salary_title') ?></h3>
                <?php if ($dernier_salaire):
                    $date_paiement = $dernier_salaire['date_de_paiement'];
                        try {
                            $dt = new DateTime($date_paiement);
                        } catch (Exception $e) {
                            $dt = new DateTime();
                        }
                        $start_prev = $dt->modify('first day of this month')->modify('-1 month')->format('Y-m-01');
                        $end_prev = (new DateTime($start_prev))->format('Y-m-t');
                        $stmt = $pdo->prepare('SELECT COALESCE(SUM(TIME_TO_SEC(temps_vol)),0) AS total_secs, COALESCE(SUM(payload),0) AS payload_sum FROM CARNET_DE_VOL_GENERAL WHERE pilote_id = ? AND annule = 0 AND date_vol BETWEEN ? AND ?');
                        $stmt->execute([$id, $start_prev . ' 00:00:00', $end_prev . ' 23:59:59']);
                        $row = $stmt->fetch(PDO::FETCH_ASSOC);
                        $total_secs = isset($row['total_secs']) ? (int)$row['total_secs'] : 0;
                        $payload_salaire = isset($row['payload_sum']) ? (float)$row['payload_sum'] : 0.0;
                ?>
                <div class="compte-infos">
                    <p><strong><?= t('account_label_salary_date') ?></strong> <?php
                        try {
                            $dtp = new DateTime($dernier_salaire['date_de_paiement']);
                            echo $dtp->format('d-m-Y');
                        } catch (Exception $e) {
                            echo htmlspecialchars($dernier_salaire['date_de_paiement']);
                        }
                    ?></p>
                    <p><strong><?= t('account_label_salary_amount') ?></strong> <?= number_format($dernier_salaire['montant'], 2, ',', ' ') ?> €</p>
                    <p><strong><?= t('account_label_salary_hours') ?></strong> <?= format_heures($total_secs) ?></p>
                    <p><strong><?= t('account_label_salary_payload') ?></strong> <?= number_format($payload_salaire, 2, ',', ' ') ?> kg</p>
                </div>
                <?php else: ?>
                <div class="compte-infos">
                    <p><?= t('account_no_salary') ?></p>
                </div>
                <?php endif; ?>
            </div>

            <div class="compte-section">
                <h3><?= t('account_flight_stats_title') ?></h3>
                <div class="compte-infos">
                    <p><strong><?= t('account_label_nb_flights') ?></strong> <?= $nb_vols ?></p>
                    <p><strong><?= t('account_label_nb_hours') ?></strong> <?= format_heures($total_sec) ?></p>
                    <p><strong><?= t('account_label_revenue') ?></strong> <?= $recettes ? number_format($recettes, 2, ',', ' ') : '0,00' ?> €</p>
                </div>
            </div>

            <div class="compte-section">
                <h3><?= t('account_top3_airports_title') ?></h3>
                <ol class="inline-ul-margin">
                    <?php foreach ($aeroports as $aero): ?>
                        <li data-icao="<?= htmlspecialchars($aero['icao']) ?>">
                            <?= htmlspecialchars($aero['icao']) ?>
                            - <?= $aero['freq'] ?> <?= t('account_label_flights') ?>
                        </li>
                    <?php endforeach; ?>
                </ol>
            </div>
        </div>

        <?php if ($temps_types): ?>
        <div class="account-side">
            <div class="compte-section">
                <h3><?= t('account_type_chart_title') ?></h3>
                <div class="type-chart-box"><canvas id="type-chart"></canvas></div>
                <table class="type-chart-legend">
                    <?php $total_types = array_sum(array_column($temps_types, 1)); ?>
                    <?php foreach ($temps_types as $i => [$nom, $secondes]): ?>
                        <tr title="<?= htmlspecialchars(format_heures($secondes)) ?>">
                            <td><span class="type-dot type-dot-<?= $i ?>"></span><?= htmlspecialchars($nom) ?></td>
                            <td><?= round($secondes * 100 / $total_types) ?> %</td>
                        </tr>
                    <?php endforeach; ?>
                </table>
            </div>
        </div>
        <?php endif; ?>
    </div>
</main>

<?php
include __DIR__ . '/../includes/footer.php';
?>
<script>
// confirmation avant annulation d'une réservation
document.addEventListener('DOMContentLoaded', function(){
    var forms = document.querySelectorAll('.form-cancel-reservation');
    forms.forEach(function(f){
        f.addEventListener('submit', function(e){
            if (!confirm(<?= json_encode(t('account_confirm_cancel_reservation'), JSON_HEX_TAG | JSON_HEX_APOS) ?>)) {
                e.preventDefault();
            }
        });
    });
});
</script>
<?php if ($temps_types): ?>
<script src="https://cdn.jsdelivr.net/npm/chart.js@4.4.0/dist/chart.umd.min.js"></script>
<script>
(function () {
    var types = <?= json_encode($temps_types, JSON_HEX_TAG) ?>;
    var canvas = document.getElementById('type-chart');
    if (!window.Chart || !canvas) return;
    // mêmes couleurs que les pastilles de la légende (classes .type-dot-N)
    var couleurs = Array.prototype.map.call(document.querySelectorAll('.type-dot'), function (d) {
        return getComputedStyle(d).backgroundColor;
    });
    var heures = function (s) { return Math.floor(s / 3600) + ' h ' + String(Math.floor(s % 3600 / 60)).padStart(2, '0'); };
    new Chart(canvas, {
        type: 'doughnut',
        data: { labels: types.map(function (t) { return t[0]; }), datasets: [{ data: types.map(function (t) { return t[1]; }), backgroundColor: couleurs, borderColor: '#f9f9f9', borderWidth: 2, hoverOffset: 6 }] },
        options: { maintainAspectRatio: false, cutout: '65%', layout: { padding: 4 }, plugins: { legend: { display: false }, tooltip: { callbacks: { label: function (c) { return ' ' + heures(c.raw); } } } } }
    });
})();
</script>
<?php endif; ?>
