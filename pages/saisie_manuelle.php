<?php
// Page tamponnée : elle est rendue au navigateur avant les mails du vol (terminerReponse(), lot 3 du 07/12/2026)
ob_start();
require_once __DIR__ . '/../includes/require_login.php';
require_once __DIR__ . '/../includes/db_connect.php';
require_once __DIR__ . '/../includes/log_func.php';
require_once __DIR__ . '/../includes/mail_utils.php';
require_once __DIR__ . '/../includes/fonctions_financieres.php';
require_once __DIR__ . '/../includes/fonctions_importer_vol.php';
require_once __DIR__ . '/../includes/fonctions_controle_vol.php';
require_once __DIR__ . '/../includes/calcul_cout.php';
require_once __DIR__ . '/../lang.php';

$logFile = __DIR__ . '/../scripts/logs/importer_vol_manual.log';
$mailSummaryEnabled = true; // activer/désactiver l'envoi du mail récapitulatif

$erreurs = [];
$success = false;
// Un départ plus ancien que ce nombre de jours doit être confirmé (erreur de mois ou d'année à la saisie)
$joursMaxSansConfirmation = 7;
$dateAncienne = false;

// Récupérer les callsigns et missions pour les listes déroulantes
$stmt = $pdo->query("SELECT callsign FROM PILOTES WHERE actif=1 ORDER BY callsign");
$callsigns = $stmt->fetchAll(PDO::FETCH_COLUMN);

// Un pilote ne saisit que ses propres vols ; un admin, ceux de tous les pilotes (JF, 07/12/2026 : sinon un pilote
// pouvait enregistrer un vol au nom d'un autre et faire partir des mails « vol rejeté » vers sa boîte)
$monCallsign = (string)($_SESSION['user']['callsign'] ?? ($_SESSION['callsign'] ?? ''));
$stmt = $pdo->prepare("SELECT admin FROM PILOTES WHERE callsign = :callsign");
$stmt->execute(['callsign' => $monCallsign]);
$estAdmin = (bool)$stmt->fetchColumn();
if (!$estAdmin) {
    $callsigns = array_values(array_filter($callsigns, function ($c) use ($monCallsign) { return $c === $monCallsign; }));
}
// Mails du vol, envoyés après l'affichage de la page (voir la fin du fichier)
$mailVol = null;

$stmt = $pdo->query("SELECT libelle, est_controle, types_autorises FROM MISSIONS WHERE active = 1 ORDER BY libelle");
$missionslist = $stmt->fetchAll(PDO::FETCH_ASSOC);

// Récupérer les immatriculations actives avec leur catégorie (pour filtrer les missions compatibles)
$stmt = $pdo->query("SELECT f.immat, ft.type AS categorie FROM FLOTTE f LEFT JOIN FLEET_TYPE ft ON f.fleet_type = ft.id WHERE f.actif = 1 ORDER BY f.immat");
$immats = $stmt->fetchAll(PDO::FETCH_ASSOC);

// Initialiser les valeurs du formulaire
$form = [
    'callsign' => '',
    'immatriculation' => '',
    'departure_icao' => '',
    'departure_fuel' => '',
    'departure_datetime' => '',
    'arrival_icao' => '',
    'arrival_fuel' => '',
    'arrival_datetime' => '',
    'payload' => '',
    'commentaire' => '',
    'note_du_vol' => '',
    'mission' => '',
    'stall_ok' => '',
    'engine_cut_ok' => '',
    'confirm_date_ancienne' => ''
];

if ($_SERVER['REQUEST_METHOD'] === 'POST') {
    // Si reset, on garde les champs vides
    if (isset($_POST['reset'])) {
        // Rien à faire, $form reste vide
    } else {
        // Récupération et nettoyage des champs
        foreach ($form as $key => $val) {
            $form[$key] = isset($_POST[$key]) ? trim($_POST[$key]) : '';
        }
        $form['departure_icao'] = strtoupper($form['departure_icao']);
        $form['arrival_icao'] = strtoupper($form['arrival_icao']);

        // Contrôles
        if (!$form['callsign']) $erreurs[] = t('saisie_manuelle_err_callsign');
        elseif (!$estAdmin && $form['callsign'] !== $monCallsign) $erreurs[] = t('saisie_manuelle_callsign_own');
        if (!$form['immatriculation']) $erreurs[] = t('saisie_manuelle_err_immat');
        if (!$form['departure_icao'] || strlen($form['departure_icao']) !== 4) $erreurs[] = t('saisie_manuelle_err_icao_dep');
        if (!$form['arrival_icao'] || strlen($form['arrival_icao']) !== 4) $erreurs[] = t('saisie_manuelle_err_icao_arr');
        if ($form['departure_fuel'] === '' || floatval($form['departure_fuel']) < 0) $erreurs[] = t('saisie_manuelle_err_fuel_dep');
        if ($form['arrival_fuel'] === '' || floatval($form['arrival_fuel']) < 0 || !is_numeric(str_replace(',', '.', trim($form['arrival_fuel'])))) $erreurs[] = t('saisie_manuelle_err_fuel_arr');
        if (floatval($form['departure_fuel']) < floatval($form['arrival_fuel'])) $erreurs[] = t('saisie_manuelle_err_fuel_ordre');
        if (!$form['departure_datetime']) $erreurs[] = t('saisie_manuelle_err_date_dep');
        if (!$form['arrival_datetime']) $erreurs[] = t('saisie_manuelle_err_date_arr');
        if ($form['note_du_vol'] === '' || intval($form['note_du_vol']) < 1 || intval($form['note_du_vol']) > 10) $erreurs[] = t('saisie_manuelle_err_note');
        if (!$form['mission']) $erreurs[] = t('saisie_manuelle_err_mission');

        // Vérification des aéroports
        if ($form['departure_icao']) {
            $stmt = $pdo->prepare("SELECT COUNT(*) FROM AEROPORTS WHERE ident = :icao");
            $stmt->execute(['icao' => $form['departure_icao']]);
            if ($stmt->fetchColumn() == 0) $erreurs[] = t('saisie_manuelle_err_aeroport_dep');
        }
        if ($form['arrival_icao']) {
            $stmt = $pdo->prepare("SELECT COUNT(*) FROM AEROPORTS WHERE ident = :icao");
            $stmt->execute(['icao' => $form['arrival_icao']]);
            if ($stmt->fetchColumn() == 0) $erreurs[] = t('saisie_manuelle_err_aeroport_arr');
        }

        // Contrôle cohérence date/heure (format, ordre et pas de dates futures)
        if ($form['departure_datetime'] && $form['arrival_datetime']) {
            $dt_dep = DateTime::createFromFormat('Y-m-d\TH:i', $form['departure_datetime']);
            $dt_arr = DateTime::createFromFormat('Y-m-d\TH:i', $form['arrival_datetime']);
            $now = new DateTime();
            if (!$dt_dep || !$dt_arr) {
                $erreurs[] = t('saisie_manuelle_err_format_date');
            } else {
                if ($dt_dep >= $dt_arr) {
                    $erreurs[] = t('saisie_manuelle_err_ordre_dates');
                }
                if ($dt_dep > $now) {
                    $erreurs[] = t('saisie_manuelle_err_dep_futur');
                }
                if ($dt_arr > $now) {
                    $erreurs[] = t('saisie_manuelle_err_arr_futur');
                }
                $limiteAnciennete = (clone $now)->modify("-{$joursMaxSansConfirmation} days");
                if ($dt_dep < $limiteAnciennete && empty($form['confirm_date_ancienne'])) {
                    $dateAncienne = true;
                    $erreurs[] = t('saisie_manuelle_date_ancienne', ['n' => $joursMaxSansConfirmation]);
                }
            }
        }

        if (empty($erreurs)) {
            // Traitement immédiat du vol (mode identique à api_import_vol_direct.php)
            try {
                // Préparer les variables
                $callsign = $form['callsign'];
                $immat = $form['immatriculation'];
                $departure_icao = strtoupper($form['departure_icao']);
                $arrival_icao = strtoupper($form['arrival_icao']);
                $departure_time = $form['departure_datetime'] ? str_replace('T', ' ', $form['departure_datetime']) . ':00' : null;
                $arrival_time = $form['arrival_datetime'] ? str_replace('T', ' ', $form['arrival_datetime']) . ':00' : null;
                $departure_fuel = floatval($form['departure_fuel']);
                $arrival_fuel = floatval($form['arrival_fuel']);
                $payload = floatval($form['payload']);
                $note = intval($form['note_du_vol']);
                $commentaire = $form['commentaire'];
                $mission = $form['mission'];
                $horodateur = $departure_time ?: date('Y-m-d H:i:s');
                $tracegps = '';
                $mailVolBase = [
                    'callsign' => $callsign, 'immat' => $immat, 'icao_dep' => $departure_icao, 'icao_arr' => $arrival_icao,
                    'mission' => $mission, 'note' => $note, 'payload' => $payload, 'fuel_dep' => $departure_fuel, 'fuel_arr' => $arrival_fuel,
                    'heure_dep' => $departure_time, 'heure_arr' => $arrival_time, 'commentaire' => $commentaire,
                    'source' => 'saisie manuelle', 'saisi_par' => $monCallsign,
                ];

                // 1) Contrôles supplémentaires (doublon, pilote/avion, carburant non nul)
                $erreurs_proc = [];  // en français : log, VOLS_REJETES, mails
                $erreurs_ecran = []; // les mêmes motifs dans la langue du site
                // carburant au départ ou consommation à 0 (une arrivée à 0 est réelle : crash, panne sèche)
                $conso = $departure_fuel - $arrival_fuel;
                if ($departure_fuel == 0 || $conso == 0) {
                    $erreurs_proc[] = "Vol rejeté : carburant au départ ou consommation à 0";
                    $erreurs_ecran[] = t('saisie_manuelle_rejet_carburant');
                }

                // pilote
                $stmtPilote = $pdo->prepare("SELECT id FROM PILOTES WHERE callsign = :callsign");
                $stmtPilote->execute(['callsign' => $callsign]);
                $pilote = $stmtPilote->fetch();
                if (!$pilote) {
                    $erreurs_proc[] = "Pilote '$callsign' introuvable.";
                    $erreurs_ecran[] = t('saisie_manuelle_rejet_pilote', ['callsign' => $callsign]);
                }

                // avion
                $stmtAvion = $pdo->prepare("SELECT f.id, f.controle_a_faire, ft.type AS categorie FROM FLOTTE f LEFT JOIN FLEET_TYPE ft ON f.fleet_type = ft.id WHERE f.immat = :immat AND f.actif = 1");
                $stmtAvion->execute(['immat' => $immat]);
                $avion = $stmtAvion->fetch(PDO::FETCH_ASSOC);
                if (!$avion) {
                    $erreurs_proc[] = "Avion '$immat' introuvable ou inactif.";
                    $erreurs_ecran[] = t('saisie_manuelle_rejet_avion', ['immat' => $immat]);
                } else {
                    // vol de contrôle post-maintenance (mission de contrôle exigée, stall_ok, engine_cut_ok si bimoteur)
                    $erreurControle = $cleControle = null;
                    if (!verifierVolControle($pdo, (int)$avion['id'], $mission, !empty($form['stall_ok']), !empty($form['engine_cut_ok']), $erreurControle, $cleControle)) {
                        $erreurs_proc[] = $erreurControle;
                        $erreurs_ecran[] = $cleControle ? t($cleControle) : $erreurControle;
                    }
                    // compatibilité mission / type d'appareil
                    if (!empty($avion['categorie']) && !missionCompatibleAvecType($pdo, $mission, $avion['categorie'])) {
                        $erreurs_proc[] = "Mission '$mission' incompatible avec un appareil de type {$avion['categorie']}.";
                        $erreurs_ecran[] = t('saisie_manuelle_rejet_mission', ['mission' => $mission, 'type' => $avion['categorie']]);
                    }
                }

                // doublon
                $estDoublon = false;
                if (function_exists('detecterDoublonVol') && $estDoublon = detecterDoublonVol($pdo, $callsign, $departure_icao, $arrival_icao, $departure_fuel, $arrival_fuel, $payload, $note, $mission, $logFile, $departure_time)) {
                    $erreurs_proc[] = "Vol doublon détecté pour le pilote '$callsign'.";
                    $erreurs_ecran[] = t('saisie_manuelle_rejet_doublon', ['callsign' => $callsign]);
                }

                if (!empty($erreurs_proc)) {
                    foreach ($erreurs_proc as $errp) logMsg("[saisie_manuelle] $errp", $logFile);
                    // Rejeter le vol via la nouvelle fonction rejeterVolDirect
                    if (function_exists('rejeterVolDirect')) {
                        rejeterVolDirect($pdo, $callsign, $immat, $departure_icao, $arrival_icao, $departure_fuel, $arrival_fuel, $departure_time, $arrival_time, $payload, $commentaire, $note, $mission, implode(' | ', $erreurs_proc), $horodateur, $logFile);
                    }
                    $mailVol = $mailVolBase + ['statut' => 'rejete', 'motif' => implode(' | ', $erreurs_proc), 'doublon' => (bool)$estDoublon];
                    $erreurs = array_merge($erreurs, $erreurs_ecran);
                } else {
                   
                    // Traitement métier (fret, coûts, carnet, flotte, finances, usure)
                    if ($payload > 0 && function_exists('deduireFretDepart')) {
                        $fret_transporte = deduireFretDepart($departure_icao, $payload, $logFile);
                        // Crash (note 1) : le fret parti est perdu avec l'appareil, rien n'arrive (27/12/2026)
                        if ($note !== 1 && function_exists('ajouterFretDestination')) ajouterFretDestination($arrival_icao, $fret_transporte, $logFile);
                    }

                    $distance = function_exists('ComputeFlightDistance') ? ComputeFlightDistance($departure_icao, $arrival_icao) : 0;
                    $majoration_mission = function_exists('getMajorationMission') ? getMajorationMission($mission) : 0;
                    $cout_horaire = function_exists('getCoutHoraire') ? getCoutHoraire($immat) : 0;
                    $carburant = $departure_fuel - $arrival_fuel;
                    $temps_vol = '00:00:00';
                    if ($departure_time && $arrival_time) {
                        $t1 = new DateTime($departure_time);
                        $t2 = new DateTime($arrival_time);
                        if ($t2 <= $t1) $t2->modify('+1 day');
                        $interval = $t1->diff($t2);
                        $temps_vol = $interval->format('%H:%I:%S');
                    }

                    $cout_vol = function_exists('calculerRevenuNetVol') ? calculerRevenuNetVol($payload, $temps_vol, $distance, $majoration_mission, $carburant, $note, $cout_horaire, $immat) : 0;

                    $vol_id = function_exists('remplirCarnetVolGeneral') ? remplirCarnetVolGeneral($horodateur, $callsign, $immat, $departure_icao, $arrival_icao, $departure_fuel, $arrival_fuel, $payload, $departure_time, $arrival_time, $mission, $commentaire, $note, $cout_vol, $temps_vol, $logFile) : null;
                    logMsg("[saisie_manuelle] Vol inséré et traité: callsign=$callsign immat=$immat depart=$departure_icao dest=$arrival_icao payload=$payload cout=$cout_vol", $logFile);

                    // si c'était un vol de contrôle post-maintenance, l'appareil redevient disponible
                    if ($vol_id && missionEstControle($pdo, $mission) && avionEnAttenteControle($pdo, (int)$avion['id'])) {
                        marquerControleEffectue($pdo, (int)$avion['id'], $immat, $vol_id, $logFile);
                    }

                    if (!empty($tracegps) && function_exists('ajouterTraceGPS') && $vol_id) {
                        ajouterTraceGPS($vol_id, $tracegps, $logFile);
                        logMsg("[saisie_manuelle] Trace GPS ajoutée pour vol id=$vol_id", $logFile);
                    }

                    if (function_exists('mettreAJourFlotte')) mettreAJourFlotte($immat, $arrival_fuel, $callsign, $arrival_icao, $logFile);
                    // Vol enregistré : l'avion n'est plus en vol (09/12/2026, ne lève jamais d'exception)
                    if (function_exists('libererAvionArrive')) libererAvionArrive($pdo, $immat, $callsign, $departure_icao, $logFile);
                    if (function_exists('mettreAJourFinances')) mettreAJourFinances($immat, $cout_vol, $logFile);
                    if (function_exists('mettreAJourRecettes')) {
                        $commentaire_recette = "Vol importé manuellement : $departure_icao -> $arrival_icao, pilote: $callsign, immat: $immat";
                        mettreAJourRecettes($cout_vol, $vol_id, $immat, $callsign, 'vol', 'Recette vol (saisie manuelle)' . ($note === 1 && $payload > 0 ? ' (fret perdu)' : ''));
                    }
                    if (function_exists('deduireUsure')) deduireUsure($immat, $note, $logFile);

                    // Mails (pilote, récapitulatif admin si activé) : envoyés après l'affichage de la page
                    $mailVol = $mailVolBase + ['statut' => 'enregistre', 'temps_vol' => $temps_vol, 'recette' => $cout_vol];
                    if ($mailSummaryEnabled) {
                        // Nettoyer les caracteres speciaux pour eviter problemes SMTP
                        $callsign_clean = iconv('UTF-8', 'ASCII//TRANSLIT//IGNORE', $callsign);
                        $immat_clean = iconv('UTF-8', 'ASCII//TRANSLIT//IGNORE', $immat);
                        $body = "Import manuel d'un vol termine.\n\n";
                        $body .= "Pilote : $callsign_clean\n";
                        if ($monCallsign !== $callsign) $body .= "Saisi par : $monCallsign\n";
                        $body .= "Trajet : $departure_icao -> $arrival_icao\n";
                        $body .= "Immatriculation : $immat_clean\n";
                        $payload_fmt = number_format(floatval($payload), 2, ',', '');
                        $body .= "Payload : {$payload_fmt} Kg\n";
                        $cout_vol_fmt = number_format(floatval($cout_vol), 2, ',', '');
                        $body .= "Recettes du vol : {$cout_vol_fmt} €\n";
                        $mailVol['recap_admin'] = ['subject' => "[SimWeb] Rapport import vol manuel - " . date('d/m/Y H:i'), 'body' => $body];
                    }

                    $success = true;
                    // réinitialiser formulaire
                    foreach ($form as $key => $val) $form[$key] = '';
                }
            } catch (Exception $e) {
                logMsg('[saisie_manuelle] Exception: ' . $e->getMessage(), $logFile);
                $erreurs[] = t('saisie_manuelle_err_traitement'); // détail technique dans le log seulement
            }
        }
    }
}
// Pilote non admin : son indicatif est le seul proposé, présélectionné
if (!$estAdmin && $form['callsign'] === '') {
    $form['callsign'] = $monCallsign;
}
// Formulaire vierge (première visite, réinitialisation, vol enregistré) : dates pré-remplies avec maintenant
if ($form['departure_datetime'] === '' && $form['arrival_datetime'] === '') {
    $form['departure_datetime'] = $form['arrival_datetime'] = date('Y-m-d\TH:i');
}
include __DIR__ . '/../includes/header.php';
include __DIR__ . '/../includes/menu_logged.php';
?>

<main>
        <h2><?= t('saisie_manuelle_title') ?></h2>
        <?php if ($success): ?>
            <div class="alert success">✅ <?= t('saisie_manuelle_success') ?></div>
        <?php elseif ($erreurs): ?>
            <div class="alert error">
                <?php foreach ($erreurs as $err): ?>
                    <div><?= htmlspecialchars($err) ?></div>
                <?php endforeach; ?>
            </div>
        <?php endif; ?>

        <form method="post"  class="form-inscription" autocomplete="off">
            <div class="form-group">
                <label for="callsign"><?= t('saisie_manuelle_callsign') ?></label>
                <select name="callsign" id="callsign" required class="form-input">
                    <option value=""><?= t('select_placeholder') ?></option>
                    <?php foreach ($callsigns as $c): ?>
                        <option value="<?= htmlspecialchars($c) ?>" <?= ($form['callsign'] === $c) ? 'selected' : '' ?>>
                            <?= htmlspecialchars($c) ?>
                        </option>
                    <?php endforeach; ?>
                </select>
            </div>
            <div class="form-group">
                <label for="immatriculation"><?= t('saisie_manuelle_immat') ?></label>
                <select name="immatriculation" id="immatriculation" required class="form-input">
                    <option value=""><?= t('select_placeholder') ?></option>
                    <?php foreach ($immats as $i): ?>
                        <option value="<?= htmlspecialchars($i['immat']) ?>" data-type="<?= htmlspecialchars($i['categorie'] ?? '') ?>" <?= ($form['immatriculation'] === $i['immat']) ? 'selected' : '' ?>>
                            <?= htmlspecialchars($i['immat']) ?><?= !empty($i['categorie']) ? ' (' . htmlspecialchars($i['categorie']) . ')' : '' ?>
                        </option>
                    <?php endforeach; ?>
                </select>
            </div>
            <div class="form-group">
                <label for="departure_icao"><?= t('saisie_manuelle_depart_icao') ?></label>
                <input type="text" name="departure_icao" id="departure_icao" maxlength="4" value="<?= htmlspecialchars($form['departure_icao']) ?>" required class="form-input" style="text-transform:uppercase;" oninput="this.value = this.value.toUpperCase();">
            </div>
            <div class="form-group">
                <label for="departure_fuel"><?= t('saisie_manuelle_depart_fuel') ?></label>
                <input type="number" name="departure_fuel" id="departure_fuel" min="0" step="1" value="<?= htmlspecialchars($form['departure_fuel']) ?>" required class="form-input">
            </div>
            <div class="form-group">
                <label for="departure_datetime"><?= t('saisie_manuelle_depart_datetime') ?></label>
                <input type="datetime-local" name="departure_datetime" id="departure_datetime" value="<?= htmlspecialchars($form['departure_datetime']) ?>" required class="form-input">
            </div>
            <div class="form-group">
                <label for="arrival_icao"><?= t('saisie_manuelle_arrivee_icao') ?></label>
                <input type="text" name="arrival_icao" id="arrival_icao" maxlength="4" value="<?= htmlspecialchars($form['arrival_icao']) ?>" required class="form-input" style="text-transform:uppercase;" oninput="this.value = this.value.toUpperCase();">
            </div>
            <div class="form-group">
                <label for="arrival_fuel"><?= t('saisie_manuelle_arrivee_fuel') ?></label>
                <input type="number" name="arrival_fuel" id="arrival_fuel" min="0" step="1" value="<?= htmlspecialchars($form['arrival_fuel']) ?>" required class="form-input">
            </div>
            <div class="form-group">
                <label for="arrival_datetime"><?= t('saisie_manuelle_arrivee_datetime') ?></label>
                <input type="datetime-local" name="arrival_datetime" id="arrival_datetime" value="<?= htmlspecialchars($form['arrival_datetime']) ?>" required class="form-input">
            </div>
            <?php if ($dateAncienne || !empty($form['confirm_date_ancienne'])): ?>
            <div class="form-group">
                <label><input type="checkbox" name="confirm_date_ancienne" value="1" <?= !empty($form['confirm_date_ancienne']) ? 'checked' : '' ?>> <?= htmlspecialchars(t('saisie_manuelle_confirm_date_ancienne', ['n' => $joursMaxSansConfirmation])) ?></label>
            </div>
            <?php endif; ?>
            <div class="form-group">
                <label for="payload"><?= t('saisie_manuelle_payload') ?></label>
                <input type="number" name="payload" id="payload" min="0" step="1" value="<?= htmlspecialchars($form['payload']) ?>" class="form-input">
            </div>
            <div class="form-group">
                <label for="commentaire"><?= t('saisie_manuelle_commentaire') ?></label>
                <input type="text" name="commentaire" id="commentaire" maxlength="255" value="<?= htmlspecialchars($form['commentaire']) ?>" class="form-input">
            </div>
            <div class="form-group">
                <label for="note_du_vol"><?= t('saisie_manuelle_note') ?></label>
                <input type="number" name="note_du_vol" id="note_du_vol" min="1" max="10" value="<?= htmlspecialchars($form['note_du_vol']) ?>" required class="form-input">
            </div>
            <div class="form-group">
                <label for="mission"><?= t('saisie_manuelle_mission') ?></label>
                <select name="mission" id="mission" required class="form-input">
                    <option value=""><?= t('select_placeholder') ?></option>
                    <?php foreach ($missionslist as $m): ?>
                        <option value="<?= htmlspecialchars($m['libelle']) ?>" data-controle="<?= (int)$m['est_controle'] ?>" data-types="<?= htmlspecialchars($m['types_autorises']) ?>" <?= ($form['mission'] === $m['libelle']) ? 'selected' : '' ?>>
                            <?= htmlspecialchars($m['libelle']) ?>
                        </option>
                    <?php endforeach; ?>
                </select>
            </div>
            <div class="form-group hidden" id="bloc-controle">
                <label><input type="checkbox" name="stall_ok" value="1" <?= !empty($form['stall_ok']) ? 'checked' : '' ?>> <?= t('saisie_manuelle_stall_ok') ?></label>
                <label><input type="checkbox" name="engine_cut_ok" value="1" <?= !empty($form['engine_cut_ok']) ? 'checked' : '' ?>> <?= t('saisie_manuelle_engine_cut_ok') ?></label>
                <p class="form-hint"><?= t('saisie_manuelle_controle_hint') ?></p>
            </div>
            <div class="form-group" style="display:flex;gap:1em;">
                <button type="submit" class="btn"><?= t('saisie_manuelle_add') ?></button>
                <button type="submit" name="reset" value="1" class="btn btn-reset" formnovalidate><?= t('saisie_manuelle_reset') ?></button>
            </div>
        </form>
    </div>
</main>
<script>
(function () {
    var missionSelect = document.getElementById('mission');
    var avionSelect = document.getElementById('immatriculation');
    var bloc = document.getElementById('bloc-controle');

    // Filtre les missions proposées selon le type de l'avion choisi
    function filtreMissions() {
        if (!missionSelect || !avionSelect) return;
        var optAvion = avionSelect.options[avionSelect.selectedIndex];
        var typeAvion = optAvion ? (optAvion.dataset.type || '') : '';
        var selIncompatible = false;
        for (var i = 0; i < missionSelect.options.length; i++) {
            var opt = missionSelect.options[i];
            if (!opt.value) continue; // placeholder
            var types = (opt.dataset.types || '*').split(',');
            // Sans avion choisi, toutes les missions actives sont proposées (même règle que missionCompatibleAvecType côté serveur)
            var ok = (typeAvion === '') || (types.indexOf('*') !== -1) || (types.indexOf(typeAvion) !== -1);
            opt.hidden = !ok;
            if (opt.selected && !ok) selIncompatible = true;
        }
        if (selIncompatible) missionSelect.selectedIndex = 0;
    }

    // Affiche le bloc de contrôle uniquement si la mission choisie est une mission de contrôle
    function majBloc() {
        if (!missionSelect || !bloc) return;
        var opt = missionSelect.options[missionSelect.selectedIndex];
        bloc.classList.toggle('hidden', !(opt && opt.dataset.controle === '1'));
    }

    if (avionSelect) avionSelect.addEventListener('change', filtreMissions);
    if (missionSelect) missionSelect.addEventListener('change', majBloc);
    filtreMissions();
    majBloc();
})();
</script>
<?php include __DIR__ . '/../includes/footer.php'; ?>
<?php
// Mails du vol (pilote ; admin : rejet ou récapitulatif) : la page est déjà affichée, les réessais ne la retardent plus
if ($mailVol !== null) {
    envoyerMailsVolApresReponse($pdo, $mailVol, $logFile, 'saisie_manuelle');
}
