<?php
require_once __DIR__ . '/../includes/require_admin.php';
require_once __DIR__ . '/../lang.php';
require_once __DIR__ . '/../includes/log_func.php';
require_once __DIR__ . '/../includes/fonctions_financieres.php';
require_once __DIR__ . '/../includes/mail_utils.php';

$successMessage = '';
$errorMessage = '';

// ROUTING DES ACTIONS
$action = $_POST['action'] ?? ($_GET['action'] ?? '');

// --- LIBÉRER UN AVION (en_vol = 0, reservee = 0) ---
// G-09 : POST seulement (un simple lien GET suffisait à déclencher l'action)
if ($action === 'liberer' && isset($_POST['id'])) {
    $avion_id = intval($_POST['id']);
    try {
        // Récupérer l'immatriculation avant la mise à jour
        $stmtImmat = $pdo->prepare("SELECT immat FROM FLOTTE WHERE id = :id LIMIT 1");
        $stmtImmat->execute(['id' => $avion_id]);
        $rowImmat = $stmtImmat->fetch(PDO::FETCH_ASSOC);
        $immat_to_free = $rowImmat['immat'] ?? null;

        $stmt = $pdo->prepare("UPDATE FLOTTE SET en_vol = 0, reservee = 0 WHERE id = :id");
        $stmt->execute(['id' => $avion_id]);

        // Si une immatriculation est trouvée, supprimer l'éventuelle entrée dans Live_FLIGHTS
        if (!empty($immat_to_free)) {
            $logFile = dirname(__DIR__) . '/scripts/logs/admin_flotte.log';
            try {
                $del = $pdo->prepare("DELETE FROM Live_FLIGHTS WHERE Avion = :immat");
                $del->execute(['immat' => $immat_to_free]);
                // Journaliser la suppression (même si aucune ligne n'a été trouvée)
                logMsg("Live_FLIGHTS supprimé pour immat={$immat_to_free}", $logFile);
            } catch (PDOException $e) {
                // Ne pas empêcher la libération si la suppression Live_FLIGHTS échoue
                logMsg("Échec suppression Live_FLIGHTS pour immat={$immat_to_free} : " . $e->getMessage(), $logFile);
            }
        }
        $_SESSION['flash_message'] = t('admin_flotte_success_liberer');
        header('Location: admin_flotte.php');
        exit;
    } catch (PDOException $e) {
        $errorMessage = t('admin_flotte_error_liberer') . htmlspecialchars($e->getMessage());
    }
}

// --- MARQUER LE VOL DE CONTRÔLE COMME EFFECTUÉ (déblocage manuel admin) ---
if ($action === 'controle_ok' && isset($_POST['id'])) {
    $avion_id = intval($_POST['id']);
    $logFile = dirname(__DIR__) . '/scripts/logs/admin_flotte.log';
    try {
        $stmtImmat = $pdo->prepare("SELECT immat FROM FLOTTE WHERE id = :id LIMIT 1");
        $stmtImmat->execute(['id' => $avion_id]);
        $immat = $stmtImmat->fetchColumn();
        $stmt = $pdo->prepare("UPDATE FLOTTE SET controle_a_faire = 0, status = 0, etat = 100 WHERE id = :id");
        $stmt->execute(['id' => $avion_id]);
        logMsg("Vol de contrôle forcé comme effectué par admin pour $immat (id=$avion_id) — remis en service (status=0, etat=100)", $logFile);
        $_SESSION['flash_message'] = t('admin_flotte_success_controle_ok');
        header('Location: admin_flotte.php');
        exit;
    } catch (PDOException $e) {
        $errorMessage = t('admin_flotte_error_controle_ok') . htmlspecialchars($e->getMessage());
    }
}

// --- VENDRE UN AVION ---
if ($action === 'vendre' && isset($_POST['avion_id'])) {
    $logFile = dirname(__DIR__) . '/scripts/logs/admin_flotte.log';
    $avion_id = intval($_POST['avion_id']);
    logMsg('[VENTE] Début traitement vente appareil, avion_id=' . $avion_id, $logFile);
    try {
        // Récupérer les infos financières
        $stmtFinance = $pdo->prepare("SELECT reste_a_payer, nb_annees_credit, immat, en_vol, reservee, mode_achat FROM FLOTTE WHERE id = :avion_id");
        $stmtFinance->execute(['avion_id' => $avion_id]);
        $rowFinance = $stmtFinance->fetch(PDO::FETCH_ASSOC);
        
        if (!$rowFinance) {
            $errorMessage = t('admin_flotte_error_vente') . t('admin_flotte_error_introuvable');
        } elseif ($rowFinance['en_vol'] || $rowFinance['reservee']) {
            $errorMessage = t('admin_flotte_error_vente_en_vol');
        } else {
            $reste_a_payer = floatval($rowFinance['reste_a_payer']);
            $immat_vendue = $rowFinance['immat'];
            $mode_achat = $rowFinance['mode_achat'];
            
            logMsg("Reste à payer récupéré pour avion_id=$avion_id : $reste_a_payer", $logFile);

            // Calculer la recette de vente : 90% de la valeur du fleet type
            // La dette restante est transférée à l'acheteur (annulée pour la compagnie)
            $stmtPrix = $pdo->prepare("SELECT ft.cout_appareil FROM FLOTTE f JOIN FLEET_TYPE ft ON f.fleet_type = ft.id WHERE f.id = :avion_id");
            $stmtPrix->execute(['avion_id' => $avion_id]);
            $prix_neuf = floatval($stmtPrix->fetchColumn());
            $recette_vente = round($prix_neuf * 0.9, 2);
            logMsg("Prix neuf = $prix_neuf, recette_vente (90%) = $recette_vente, dette transférée = $reste_a_payer", $logFile);

            // Mettre à jour FLOTTE après vente
                $stmtUpdateF = $pdo->prepare("UPDATE FLOTTE SET actif = 0, status = 1, etat = 0, date_vente = :date_vente, recette_vente = :recette_vente, reste_a_payer = 0, nb_mois_restants = 0 WHERE id = :id");
                $stmtUpdateF->execute([
                    'date_vente' => date('Y-m-d'),
                    'recette_vente' => $recette_vente,
                    'id' => $avion_id
                ]);
            logMsg("FLOTTE mis à jour pour avion_id=$avion_id", $logFile);

            // Enregistrer la vente dans finances_recettes
            $callsign_vendeur = $_SESSION['callsign'] ?? '';
            $commentaire_finance = "Vente appareil $immat_vendue par $callsign_vendeur";
            mettreAJourRecettes($recette_vente, $avion_id, $immat_vendue, $callsign_vendeur, 'vente', $commentaire_finance);
            logMsg("Vente enregistrée dans finances_recettes pour immat=$immat_vendue, montant=$recette_vente", $logFile);

            $_SESSION['flash_message'] = str_replace('{immat}', htmlspecialchars($immat_vendue), t('admin_flotte_success_vente')) . ' ' . number_format($recette_vente, 0, ',', ' ') . ' €';
            logMsg("[VENTE] Vente terminée pour immat=$immat_vendue", $logFile);
            header('Location: admin_flotte.php');
            exit;
        }
    } catch (PDOException $e) {
        $errorMessage = t('admin_flotte_error_vente') . htmlspecialchars($e->getMessage());
        logMsg("[ERREUR] Vente échouée pour avion_id=$avion_id : " . $e->getMessage(), $logFile);
    }
}

// --- ACHAT D'UN AVION ---
if ($action === 'acheter' && $_SERVER['REQUEST_METHOD'] === 'POST') {
    $logFile = dirname(__DIR__) . '/scripts/logs/admin_flotte.log';
    logMsg('[FLEET] Début traitement achat appareil', $logFile);

    $fleet_type_id = intval($_POST['fleet_type'] ?? 0);
    $immat = strtoupper(trim($_POST['immat'] ?? ''));
    $localisation = strtoupper(trim($_POST['localisation'] ?? ''));
    $hub = strtoupper(trim($_POST['hub'] ?? ''));
    $achat_mode = $_POST['achat_mode'] ?? 'comptant';
    $nb_annees_credit = ($achat_mode === 'credit') ? intval($_POST['nb_annees_credit'] ?? 0) : 0;
    $taux_percent = ($achat_mode === 'credit') ? floatval($_POST['taux_percent'] ?? 0) : 0;

    // Validation
    if (
        $fleet_type_id === 0 || $immat === '' ||
        strlen($immat) > 10 ||
        strlen($localisation) > 4 || !preg_match('/^[A-Z0-9]{0,4}$/', $localisation) ||
        strlen($hub) > 4 || !preg_match('/^[A-Z0-9]{0,4}$/', $hub) ||
        ($achat_mode === 'credit' && ($nb_annees_credit <= 0 || $taux_percent <= 0))
    ) {
        $errorMessage = t('admin_flotte_error_champs_obligatoires');
    } else {
        try {
            // Vérifier si l'immatriculation existe déjà
            $stmt = $pdo->prepare("SELECT COUNT(*) FROM FLOTTE WHERE immat = :immat");
            $stmt->execute(['immat' => $immat]);
            if ($stmt->fetchColumn() > 0) {
                $errorMessage = t('admin_flotte_error_immat_exist');
            } else {
                // Récupérer le prix d'achat
                $stmtPrix = $pdo->prepare("SELECT cout_appareil, type FROM FLEET_TYPE WHERE id = :fleet_type_id");
                $stmtPrix->execute(['fleet_type_id' => $fleet_type_id]);
                $ftData = $stmtPrix->fetch(PDO::FETCH_ASSOC);
                $prix_achat = $ftData['cout_appareil'];
                $categorie = $ftData['type'];

                if ($achat_mode === 'comptant') {
                    $nb_annees_credit = 0;
                    $nb_mois_restants = 0;
                    $taux_percent = 0;
                    $remboursement = 0;
                    $traite_payee_cumulee = 0;
                    $reste_a_payer = 0;
                } else {
                    $nb_mois_restants = $nb_annees_credit * 12;
                    // Calcul de la mensualité fixe par amortissement
                    $r_mensuel = $taux_percent / 100 / 12;
                    $remboursement = ($r_mensuel > 0)
                        ? round($prix_achat * ($r_mensuel / (1 - pow(1 + $r_mensuel, -$nb_mois_restants))), 2)
                        : round($prix_achat / $nb_mois_restants, 2);
                    $traite_payee_cumulee = 0;
                    $reste_a_payer = $prix_achat;
                }

                $mode_achat_db = ($achat_mode === 'credit') ? 'credit' : 'comptant';
                $sql = "
                    INSERT INTO FLOTTE (
                        fleet_type, immat, localisation, hub,
                        status, etat, dernier_utilisateur, fuel_restant,
                        compteur_immo, en_vol, nb_maintenance, Actif,
                        date_achat, recettes, nb_annees_credit, nb_mois_restants, taux_percent, remboursement, 
                        traite_payee_cumulee, reste_a_payer, mode_achat
                    ) VALUES (
                        :fleet_type, :immat, :localisation, :hub,
                        0, 100, NULL, NULL,
                        0, 0, 0, 1,
                        :date_achat, 0, :nb_annees_credit, :nb_mois_restants, :taux_percent, :remboursement, 
                        :traite_payee_cumulee, :reste_a_payer, :mode_achat
                    )
                ";
                $stmt = $pdo->prepare($sql);
                $stmt->execute([
                    'fleet_type' => $fleet_type_id,
                    'immat' => $immat,
                    'localisation' => $localisation ?: null,
                    'hub' => $hub ?: null,
                    'date_achat' => date('Y-m-d'),
                    'nb_annees_credit' => $nb_annees_credit,
                    'nb_mois_restants' => $nb_mois_restants,
                    'taux_percent' => $taux_percent,
                    'remboursement' => $remboursement,
                    'traite_payee_cumulee' => $traite_payee_cumulee,
                    'reste_a_payer' => $reste_a_payer,
                    'mode_achat' => $mode_achat_db
                ]);
                $avion_id = $pdo->lastInsertId();

                // Enregistrer l'achat dans finances_depenses (uniquement si comptant)
                $callsign_acheteur = $_SESSION['callsign'] ?? '';
                $commentaire_finance = "Achat appareil $immat par $callsign_acheteur";
                if ($achat_mode === 'comptant') {
                    mettreAJourDepenses($prix_achat, $avion_id, $immat, $callsign_acheteur, 'achat', $commentaire_finance);
                }
                
                $_SESSION['flash_message'] = str_replace('{immat}', htmlspecialchars($immat), t('admin_flotte_success_achat'));
                
                // Envoi mail
                $mailSubject = t('admin_flotte_mail_subject');
                $mailBody = '<h3>' . t('admin_flotte_mail_title') . '</h3><ul>' .
                    '<li><strong>' . t('admin_flotte_mail_immat') . ' :</strong> ' . htmlspecialchars($immat) . '</li>' .
                    '<li><strong>' . t('admin_flotte_mail_categorie') . ' :</strong> ' . htmlspecialchars($categorie) . '</li>' .
                    '<li><strong>' . t('admin_flotte_mail_prix_achat') . ' :</strong> ' . number_format($prix_achat, 2, ',', ' ') . ' €</li>' .
                    '<li><strong>' . t('admin_flotte_mail_mode_achat') . ' :</strong> ' . ($achat_mode === 'credit' ? t('admin_flotte_mail_mode_credit') : t('admin_flotte_mail_mode_comptant')) . '</li>' .
                    '</ul>';
                if (defined('VA_ADMIN_EMAIL') && VA_ADMIN_EMAIL) {
                    sendSummaryMail($mailSubject, $mailBody, VA_ADMIN_EMAIL, 10, ['habillage' => 'ADMIN · FLOTTE', 'corpsHtml' => true]);
                }

                header('Location: admin_flotte.php');
                exit;
            }
        } catch (PDOException $e) {
            $errorMessage = t('admin_flotte_error_sql') . htmlspecialchars($e->getMessage());
        }
    }
}

// Récupérer flash message
if (!empty($_SESSION['flash_message'])) {
    $successMessage = $_SESSION['flash_message'];
    unset($_SESSION['flash_message']);
}

// Récupérer fleet types pour le formulaire
$fleetTypes = [];
try {
    $stmt = $pdo->query("SELECT id, fleet_type, type, cout_appareil FROM FLEET_TYPE ORDER BY fleet_type");
    $fleetTypes = $stmt->fetchAll(PDO::FETCH_ASSOC);
} catch (PDOException $e) {
    $errorMessage = t('admin_flotte_error_fleet_types') . htmlspecialchars($e->getMessage());
}

// Récupérer la flotte active
$flotte = [];
try {
    $stmt = $pdo->query("
        SELECT f.id, f.immat, f.localisation, f.hub, f.fleet_type, f.reste_a_payer, 
               f.date_achat, COALESCE((SELECT SUM(cdvg.cout_vol) FROM CARNET_DE_VOL_GENERAL cdvg WHERE cdvg.appareil_id = f.id AND cdvg.annule = 0), 0) AS recettes, f.nb_annees_credit, f.mode_achat, f.en_vol, f.reservee,
               f.status, f.etat, f.compteur_immo, f.controle_a_faire, ft.type as categorie, ft.fleet_type as type_nom, ft.cout_appareil
        FROM FLOTTE f
        LEFT JOIN FLEET_TYPE ft ON f.fleet_type = ft.id
        WHERE f.actif = 1 
        ORDER BY f.immat
    ");
    $flotte = $stmt->fetchAll(PDO::FETCH_ASSOC);
} catch (PDOException $e) {
    $errorMessage = t('admin_flotte_error_flotte') . htmlspecialchars($e->getMessage());
}

// État affiché d'un appareil (13/12/2026), par priorité : contrôle à faire, maintenance, en vol, réservé, disponible.
// Retourne [code, libellé, nuits avant la sortie de maintenance (0 hors maintenance)].
// Nuits : scripts/maintenance.php sort un appareil en usure (status=1) au passage suivant, et un crash (status=2)
// au passage où compteur_immo vaut déjà 3 (compteur_immo augmente de 1 par nuit à partir de 0).
function etatAvionAdmin(array $a): array {
    $status = (int)($a['status'] ?? 0);
    $compteur = (int)($a['compteur_immo'] ?? 0);
    if ((int)($a['controle_a_faire'] ?? 0) === 1) return ['controle', t('admin_flotte_badge_controle'), 0];
    if ($status === 2) return ['maint', t('admin_flotte_etat_maint_crash'), max(1, 4 - $compteur)];
    if ($status === 1) return ['maint', t('admin_flotte_etat_maint'), 1];
    if ((int)($a['en_vol'] ?? 0) === 1) return ['vol', t('admin_flotte_etat_vol'), 0];
    if ((int)($a['reservee'] ?? 0) === 1) return ['reserve', t('admin_flotte_etat_reserve'), 0];
    return ['dispo', t('admin_flotte_etat_dispo'), 0];
}
function sortieMaintenanceTexte(int $nuits): string {
    return $nuits <= 1 ? t('admin_flotte_sortie_cette_nuit') : t('admin_flotte_sortie_nuits', ['n' => $nuits]);
}
function montantFlotte($v): string {
    return number_format((float)$v, 2, ',', ' ') . ' €';
}

$ordreEtats = ['controle' => 1, 'maint' => 2, 'vol' => 3, 'reserve' => 4, 'dispo' => 5];
$aTraiter = [];
$categories = [];
foreach ($flotte as $i => $avion) {
    $flotte[$i]['_etat'] = etatAvionAdmin($avion);
    if (in_array($flotte[$i]['_etat'][0], ['controle', 'maint'], true)) {
        $aTraiter[] = $flotte[$i];
    }
    $cat = (string)($avion['categorie'] ?? '');
    if ($cat !== '') $categories[$cat] = true;
}
usort($aTraiter, fn($x, $y) => $ordreEtats[$x['_etat'][0]] <=> $ordreEtats[$y['_etat'][0]] ?: strcmp($x['immat'], $y['immat']));
$categories = array_keys($categories);
sort($categories);
$achatOuvert = ($action === 'acheter' && $errorMessage !== '');

include __DIR__ . '/../includes/header.php';
include __DIR__ . '/../includes/menu_logged.php';
?>

<main class="flotte-adm">
    <h2><?= t('admin_fleet') ?></h2>
    <?php if ($successMessage): ?>
        <div class="alert success"><?= $successMessage ?></div>
    <?php endif; ?>
    <?php if ($errorMessage): ?>
        <div class="alert error"><?= $errorMessage ?></div>
    <?php endif; ?>

    <details class="flotte-adm-achat"<?= $achatOuvert ? ' open' : '' ?>>
        <summary><?= t('admin_flotte_title_buy_section') ?></summary>
        <form method="post" action="" class="flotte-adm-achat-form">
            <input type="hidden" name="action" value="acheter">

            <div class="flotte-adm-mode">
                <label><input type="radio" name="achat_mode" value="comptant" checked> <?= t('admin_flotte_radio_comptant') ?></label>
                <label><input type="radio" name="achat_mode" value="credit"> <?= t('admin_flotte_radio_credit') ?></label>
            </div>

            <label><?= t('admin_flotte_label_type') ?> *
                <select name="fleet_type" id="fleetTypeSelect" required class="fleet-filter-select">
                    <option value=""><?= t('admin_flotte_select_fleet_type') ?></option>
                    <?php foreach ($fleetTypes as $ft): ?>
                        <option value="<?= $ft['id'] ?>" data-prix="<?= number_format($ft['cout_appareil'], 2, ',', ' ') ?>" data-categorie="<?= htmlspecialchars($ft['type']) ?>">
                            <?= htmlspecialchars($ft['fleet_type']) ?> (<?= htmlspecialchars($ft['type']) ?>) - <?= number_format($ft['cout_appareil'], 2, ',', ' ') ?> €
                        </option>
                    <?php endforeach; ?>
                </select>
            </label>

            <label><?= t('admin_flotte_label_immat') ?>
                <input type="text" name="immat" maxlength="10" required class="form-input">
            </label>
            <label><?= t('admin_flotte_label_localisation') ?>
                <input type="text" name="localisation" maxlength="4" pattern="[A-Z0-9]{0,4}" class="form-input flotte-adm-icao">
            </label>
            <label><?= t('admin_flotte_label_hub') ?>
                <input type="text" name="hub" maxlength="4" pattern="[A-Z0-9]{0,4}" class="form-input flotte-adm-icao">
            </label>

            <div id="credit-fields" class="credit-fields flotte-adm-credit">
                <label><?= t('admin_flotte_label_nb_annees_credit') ?>
                    <input type="number" name="nb_annees_credit" min="1" max="50" class="form-input">
                </label>
                <label><?= t('admin_flotte_label_taux') ?>
                    <input type="number" name="taux_percent" min="1" step="1" max="100" class="form-input">
                </label>
            </div>

            <div class="form-actions">
                <button type="submit" class="btn btn-small"><?= t('admin_flotte_btn_signer') ?></button>
                <a href="admin_flotte.php" class="btn btn-reset btn-small"><?= t('admin_flotte_btn_reinitialiser') ?></a>
            </div>
        </form>
    </details>

    <?php if (!empty($aTraiter)): ?>
        <section class="flotte-adm-traiter" id="flotteATraiter">
            <h3>⚠️ <?= t('admin_flotte_a_traiter', ['count' => count($aTraiter)]) ?></h3>
            <?php foreach ($aTraiter as $avion): [$code, $libelle, $nuits] = $avion['_etat']; ?>
                <div class="flotte-adm-traiter-item">
                    <span class="flotte-adm-immat"><?= htmlspecialchars($avion['immat']) ?></span>
                    <span><?= htmlspecialchars($avion['type_nom'] ?? '') ?><?= !empty($avion['localisation']) ? ' · ' . htmlspecialchars($avion['localisation']) : '' ?></span>
                    <span class="flotte-adm-etat etat-<?= $code ?>"><?= htmlspecialchars($libelle) ?></span>
                    <span class="flotte-adm-muted"><?= $code === 'controle' ? t('admin_flotte_a_traiter_controle') : htmlspecialchars(sortieMaintenanceTexte($nuits)) ?></span>
                    <?php if ($code === 'controle'): ?>
                        <button type="button" class="btn btn-small flotte-adm-btn-ok" data-action="controle_ok" data-id="<?= (int)$avion['id'] ?>" data-immat="<?= htmlspecialchars($avion['immat']) ?>"><?= t('admin_flotte_action_controle_ok') ?></button>
                    <?php endif; ?>
                </div>
            <?php endforeach; ?>
        </section>
    <?php endif; ?>

    <h3 class="flotte-adm-titre"><?= t('admin_flotte_title_flotte_active', ['count' => count($flotte)]) ?></h3>
    <?php if (empty($flotte)): ?>
        <p><?= t('admin_flotte_no_aircraft') ?></p>
    <?php else: ?>
        <div class="flotte-adm-filtres">
            <input type="search" id="flotteRecherche" placeholder="🔍 <?= htmlspecialchars(t('admin_flotte_recherche')) ?>" aria-label="<?= htmlspecialchars(t('admin_flotte_recherche')) ?>">
            <div class="flotte-adm-chips" role="group" aria-label="<?= htmlspecialchars(t('admin_flotte_col_categorie')) ?>">
                <button type="button" class="flotte-adm-chip on" data-cat="" aria-pressed="true"><?= t('admin_flotte_filtre_toutes') ?></button>
                <?php foreach ($categories as $cat): ?>
                    <button type="button" class="flotte-adm-chip" data-cat="<?= htmlspecialchars($cat) ?>" aria-pressed="false"><?= htmlspecialchars($cat) ?></button>
                <?php endforeach; ?>
            </div>
            <select id="flotteFiltreEtat" aria-label="<?= htmlspecialchars(t('admin_flotte_col_etat')) ?>">
                <option value=""><?= t('admin_flotte_filtre_etats') ?></option>
                <option value="dispo"><?= t('admin_flotte_etat_dispo') ?></option>
                <option value="vol"><?= t('admin_flotte_etat_vol') ?></option>
                <option value="reserve"><?= t('admin_flotte_etat_reserve') ?></option>
                <option value="maint"><?= t('admin_flotte_etat_maint') ?></option>
                <option value="controle"><?= t('admin_flotte_badge_controle') ?></option>
            </select>
            <span class="flotte-adm-muted" id="flotteCompteur" aria-live="polite"></span>
        </div>

        <div class="flotte-adm-scroll">
            <table class="flotte-adm-table" id="flotteTable">
                <thead>
                    <tr>
                        <th data-k="immat" aria-sort="none"><button type="button"><?= t('admin_flotte_col_immat') ?></button></th>
                        <th data-k="type" aria-sort="none"><button type="button"><?= t('admin_flotte_col_type') ?></button></th>
                        <th data-k="cat" aria-sort="none"><button type="button"><?= t('admin_flotte_col_categorie') ?></button></th>
                        <th data-k="etat" aria-sort="none"><button type="button"><?= t('admin_flotte_col_etat') ?></button></th>
                        <th data-k="loc" aria-sort="none"><button type="button"><?= t('admin_flotte_col_localisation') ?></button></th>
                        <th data-k="hub" aria-sort="none"><button type="button"><?= t('admin_flotte_col_hub') ?></button></th>
                        <th data-k="reste" data-num="1" class="num" aria-sort="none"><button type="button"><?= t('admin_flotte_col_reste_a_payer') ?></button></th>
                        <th data-k="rec" data-num="1" class="num" aria-sort="none"><button type="button"><?= t('admin_flotte_col_recettes') ?></button></th>
                        <th><?= t('admin_flotte_col_mode_achat') ?></th>
                        <th class="actions"><span class="sr-only"><?= t('admin_flotte_col_actions') ?></span></th>
                    </tr>
                </thead>
                <tbody>
                    <?php foreach ($flotte as $avion):
                        [$code, $libelle, $nuits] = $avion['_etat'];
                        $reste = (float)($avion['reste_a_payer'] ?? 0);
                        $recettes = (float)($avion['recettes'] ?? 0);
                        // Prix de vente : 90 % de la valeur du type (dette transférée à l'acheteur)
                        $prix_vente = round((float)$avion['cout_appareil'] * 0.9, 2);
                        $immatH = htmlspecialchars($avion['immat']);
                        $recherche = mb_strtolower(implode(' ', [$avion['immat'], $avion['type_nom'] ?? '', $avion['localisation'] ?? '', $avion['hub'] ?? '']));
                    ?>
                        <tr class="<?= $code === 'controle' ? 'flotte-adm-a-traiter' : '' ?>"
                            data-immat="<?= $immatH ?>" data-type="<?= htmlspecialchars($avion['type_nom'] ?? '') ?>"
                            data-cat="<?= htmlspecialchars($avion['categorie'] ?? '') ?>" data-etat="<?= $code ?>" data-etat-ordre="<?= $ordreEtats[$code] ?>"
                            data-loc="<?= htmlspecialchars($avion['localisation'] ?? '') ?>" data-hub="<?= htmlspecialchars($avion['hub'] ?? '') ?>"
                            data-reste="<?= $reste ?>" data-rec="<?= $recettes ?>" data-q="<?= htmlspecialchars($recherche) ?>">
                            <td class="flotte-adm-immat"><?= $immatH ?></td>
                            <td><?= htmlspecialchars($avion['type_nom'] ?? '') ?></td>
                            <td><?= htmlspecialchars($avion['categorie'] ?? '') ?></td>
                            <td><span class="flotte-adm-etat etat-<?= $code ?>"<?= $nuits > 0 ? ' title="' . htmlspecialchars(sortieMaintenanceTexte($nuits)) . '"' : '' ?>><?= htmlspecialchars($libelle) ?></span></td>
                            <td class="flotte-adm-icao"><?= htmlspecialchars($avion['localisation'] ?? '-') ?></td>
                            <td class="flotte-adm-icao"><?= htmlspecialchars($avion['hub'] ?? '-') ?></td>
                            <td class="num"><?= $reste > 0 ? montantFlotte($reste) : '<span class="flotte-adm-muted">—</span>' ?></td>
                            <td class="num<?= $recettes < 0 ? ' recette-negative' : '' ?>"><?= montantFlotte($recettes) ?></td>
                            <td class="flotte-adm-nowrap"><?= $avion['mode_achat'] === 'credit' ? t('admin_flotte_mode_credit') : t('admin_flotte_mode_comptant') ?></td>
                            <td class="actions">
                                <div class="flotte-adm-menu">
                                    <button type="button" class="flotte-adm-menu-btn" aria-haspopup="true" aria-expanded="false" aria-label="<?= htmlspecialchars(t('admin_flotte_menu_label', ['immat' => $avion['immat']])) ?>">⋯</button>
                                    <div class="flotte-adm-menu-liste" hidden>
                                        <?php if ($code === 'controle'): ?>
                                            <button type="button" data-action="controle_ok" data-id="<?= (int)$avion['id'] ?>" data-immat="<?= $immatH ?>" title="<?= htmlspecialchars(t('admin_flotte_action_controle_ok_title')) ?>"><?= t('admin_flotte_action_controle_ok') ?></button>
                                        <?php endif; ?>
                                        <button type="button" data-action="liberer" data-id="<?= (int)$avion['id'] ?>" data-immat="<?= $immatH ?>" title="<?= htmlspecialchars(t('admin_flotte_action_liberer_title')) ?>"><?= t('admin_flotte_action_liberer') ?></button>
                                        <a href="../pages/carnet_avion.php?id=<?= (int)$avion['id'] ?>">📖 <?= t('fleet_voir_carnet') ?></a>
                                        <hr aria-hidden="true">
                                        <button type="button" class="flotte-adm-danger" data-action="vendre" data-id="<?= (int)$avion['id'] ?>" data-immat="<?= $immatH ?>"
                                            data-type="<?= htmlspecialchars($avion['type_nom'] ?? '') ?>" data-cat="<?= htmlspecialchars($avion['categorie'] ?? '') ?>"
                                            data-reste="<?= $reste ?>" data-recettes="<?= $recettes ?>" data-prix="<?= $prix_vente ?>" data-mode="<?= htmlspecialchars($avion['mode_achat'] ?? '') ?>"><?= t('admin_flotte_action_vendre') ?>…</button>
                                    </div>
                                </div>
                            </td>
                        </tr>
                    <?php endforeach; ?>
                </tbody>
            </table>
            <p class="flotte-adm-muted flotte-adm-vide" id="flotteVide" hidden><?= t('admin_flotte_aucun_resultat') ?></p>
        </div>
    <?php endif; ?>
</main>

<!-- Formulaire caché pour libérer un avion ou valider son contrôle (POST) -->
<form id="actionAvionForm" method="post" action="" hidden>
    <input type="hidden" name="action" id="actionAvionAction">
    <input type="hidden" name="id" id="actionAvionId">
</form>

<!-- Formulaire caché pour la vente -->
<form id="venteForm" method="post" action="" hidden>
    <input type="hidden" name="action" value="vendre">
    <input type="hidden" name="avion_id" id="venteAvionId">
</form>

<script>
var sim_i18n = <?= json_encode([
    'confirm_liberer' => t('admin_flotte_confirm_liberer'),
    'confirm_controle_ok' => t('admin_flotte_confirm_controle_ok'),
    'confirm_vente' => t('admin_flotte_js_confirm_vente'),
    'prix_vente_label' => t('admin_flotte_js_prix_vente'),
    'mode_credit' => t('admin_flotte_mode_credit'),
    'mode_comptant' => t('admin_flotte_mode_comptant'),
    'expl_valeur_type' => t('admin_flotte_js_expl_valeur_type'),
    'expl_dette_transferee' => t('admin_flotte_js_expl_dette_transferee'),
    'vente_type' => t('admin_flotte_js_vente_type'),
    'vente_mode' => t('admin_flotte_js_vente_mode'),
    'vente_reste' => t('admin_flotte_js_vente_reste'),
    'vente_recettes' => t('admin_flotte_js_vente_recettes'),
    'vente_aucun' => t('admin_flotte_js_vente_aucun'),
    'compteur' => t('admin_flotte_compteur'),
], JSON_HEX_TAG | JSON_HEX_AMP | JSON_HEX_APOS | JSON_HEX_QUOT) ?>;

function envoyerActionAvion(action, id) {
    document.getElementById('actionAvionAction').value = action;
    document.getElementById('actionAvionId').value = id;
    document.getElementById('actionAvionForm').submit();
}

function confirmVente(d) {
    const eur = v => new Intl.NumberFormat('fr-FR', {style: 'currency', currency: 'EUR'}).format(v);
    const reste = parseFloat(d.reste) || 0;
    let explication = '\n(90% ' + sim_i18n.expl_valeur_type + ')';
    if (reste > 0) {
        explication += '\n' + sim_i18n.expl_dette_transferee;
    }
    const message = sim_i18n.confirm_vente.replace('{immat}', d.immat) + '\n\n' +
        sim_i18n.vente_type + ' ' + d.type + ' (' + d.cat + ')\n' +
        sim_i18n.vente_mode + ' ' + (d.mode === 'credit' ? sim_i18n.mode_credit : sim_i18n.mode_comptant) + '\n' +
        sim_i18n.vente_reste + ' ' + (reste > 0 ? eur(reste) : sim_i18n.vente_aucun) + '\n' +
        sim_i18n.vente_recettes + ' ' + eur(parseFloat(d.recettes) || 0) + '\n' +
        '\n═══════════════════════════\n' +
        sim_i18n.prix_vente_label + ' ' + eur(parseFloat(d.prix) || 0) + explication;
    if (confirm(message)) {
        document.getElementById('venteAvionId').value = d.id;
        document.getElementById('venteForm').submit();
    }
}

// Actions (bandeau « À traiter » et menus « ⋯ ») : mêmes confirmations et mêmes envois POST qu'avant
document.addEventListener('click', function (e) {
    const b = e.target.closest('[data-action]');
    if (!b) return;
    const d = b.dataset;
    if (d.action === 'liberer') {
        if (confirm(sim_i18n.confirm_liberer.replace('{immat}', d.immat))) envoyerActionAvion('liberer', d.id);
    } else if (d.action === 'controle_ok') {
        if (confirm(sim_i18n.confirm_controle_ok)) envoyerActionAvion('controle_ok', d.id);
    } else if (d.action === 'vendre') {
        confirmVente(d);
    }
});

// Menus « ⋯ » : un seul ouvert à la fois, fermés par Échap ou par un clic ailleurs
function fermerMenus(sauf) {
    document.querySelectorAll('.flotte-adm-menu.ouvert').forEach(function (m) {
        if (m === sauf) return;
        m.classList.remove('ouvert');
        m.querySelector('.flotte-adm-menu-liste').hidden = true;
        m.querySelector('.flotte-adm-menu-btn').setAttribute('aria-expanded', 'false');
    });
}
document.addEventListener('click', function (e) {
    const btn = e.target.closest('.flotte-adm-menu-btn');
    if (!btn) { fermerMenus(null); return; }
    const m = btn.parentNode, ouvrir = !m.classList.contains('ouvert');
    fermerMenus(m);
    m.classList.toggle('ouvert', ouvrir);
    m.querySelector('.flotte-adm-menu-liste').hidden = !ouvrir;
    btn.setAttribute('aria-expanded', ouvrir ? 'true' : 'false');
    if (ouvrir) { const p = m.querySelector('.flotte-adm-menu-liste button, .flotte-adm-menu-liste a'); if (p) p.focus(); }
});
document.addEventListener('keydown', function (e) {
    if (e.key !== 'Escape') return;
    const m = document.querySelector('.flotte-adm-menu.ouvert');
    if (m) { fermerMenus(null); m.querySelector('.flotte-adm-menu-btn').focus(); }
});

// Menu fermé quand le focus le quitte (touche Tab)
document.querySelectorAll('.flotte-adm-menu').forEach(function (m) {
    m.addEventListener('focusout', function (e) { if (!m.contains(e.relatedTarget)) fermerMenus(null); });
});

// En-tête du tableau collé sous le bandeau du site (header + menu, hauteur variable selon la largeur)
function hauteurBandeau() {
    const n = document.querySelector('nav.menu-logged');
    const h = n ? n.getBoundingClientRect().height + (parseFloat(getComputedStyle(n).top) || 0) : 0;
    document.documentElement.style.setProperty('--flotte-haut', Math.round(h) + 'px');
}
hauteurBandeau();
window.addEventListener('resize', hauteurBandeau);

// Recherche, filtres et tri (dans le navigateur, sans rechargement)
(function () {
    const table = document.getElementById('flotteTable');
    if (!table) return;
    const tbody = table.tBodies[0];
    const lignes = Array.from(tbody.rows);
    const champ = document.getElementById('flotteRecherche');
    const selEtat = document.getElementById('flotteFiltreEtat');
    const compteur = document.getElementById('flotteCompteur');
    const vide = document.getElementById('flotteVide');
    let categorie = '', triCle = null, triMonte = true;

    function appliquer() {
        const q = champ.value.trim().toLowerCase(), etat = selEtat.value;
        let n = 0;
        lignes.forEach(function (tr) {
            const ok = (!categorie || tr.dataset.cat === categorie) &&
                (!etat || tr.dataset.etat === etat) &&
                (!q || tr.dataset.q.indexOf(q) !== -1);
            tr.hidden = !ok;
            if (ok) n++;
        });
        compteur.textContent = sim_i18n.compteur.replace('{n}', n).replace('{total}', lignes.length);
        vide.hidden = n !== 0;
    }

    champ.addEventListener('input', appliquer);
    selEtat.addEventListener('change', appliquer);
    document.querySelectorAll('.flotte-adm-chip').forEach(function (c) {
        c.addEventListener('click', function () {
            categorie = c.dataset.cat;
            document.querySelectorAll('.flotte-adm-chip').forEach(function (x) {
                x.classList.toggle('on', x === c);
                x.setAttribute('aria-pressed', x === c ? 'true' : 'false');
            });
            appliquer();
        });
    });

    table.querySelectorAll('th[data-k] button').forEach(function (b) {
        b.addEventListener('click', function () {
            const th = b.parentNode, cle = th.dataset.k, num = th.dataset.num === '1';
            triMonte = (triCle === cle) ? !triMonte : true;
            triCle = cle;
            const attr = cle === 'etat' ? 'etatOrdre' : cle;
            lignes.sort(function (a, z) {
                let x = a.dataset[attr], y = z.dataset[attr];
                if (num || cle === 'etat') { x = parseFloat(x) || 0; y = parseFloat(y) || 0; }
                const r = num || cle === 'etat' ? x - y : x.localeCompare(y, undefined, {numeric: true});
                return triMonte ? r : -r;
            });
            lignes.forEach(function (tr) { tbody.appendChild(tr); });
            table.querySelectorAll('th[data-k]').forEach(function (t) {
                t.setAttribute('aria-sort', t === th ? (triMonte ? 'ascending' : 'descending') : 'none');
            });
        });
    });

    appliquer();
})();

// Champs du crédit dans le formulaire d'achat
document.addEventListener('DOMContentLoaded', function () {
    const creditRadio = document.querySelector('input[name="achat_mode"][value="credit"]');
    const comptantRadio = document.querySelector('input[name="achat_mode"][value="comptant"]');
    const creditFields = document.getElementById('credit-fields');
    function toggleCredit() {
        creditFields.classList.toggle('visible', creditRadio.checked);
    }
    if (creditRadio && comptantRadio) {
        creditRadio.addEventListener('change', toggleCredit);
        comptantRadio.addEventListener('change', toggleCredit);
        toggleCredit();
    }
});
</script>

<?php include __DIR__ . '/../includes/footer.php'; ?>
