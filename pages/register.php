<?php
session_start();
require_once(__DIR__ . "/../includes/db_connect.php");
require_once __DIR__ . '/../includes/mot_de_passe.php';
require_once __DIR__ . '/../includes/nom_pilote.php';
require_once __DIR__ . '/../includes/rate_limit.php';
require_once __DIR__ . '/../includes/verification_email.php';
// G-09 sur les pages publiques (09/12/2026) : un formulaire envoyé depuis un autre site est refusé (403),
// avant le limiteur pour ne pas user le quota du visiteur.
require_once __DIR__ . '/../includes/garde_origine.php';
garde_origine_verifier();
require_once __DIR__ . '/../includes/log_func.php';
include __DIR__ . '/../includes/header.php';
include __DIR__ . '/../includes/menu_guest.php';

function genererCallsign($pdo) {
    do {
        $callsign = 'SKY' . str_pad(mt_rand(0, 9999), 4, '0', STR_PAD_LEFT);
        $stmt = $pdo->prepare("SELECT id FROM PILOTES WHERE callsign = ?");
        $stmt->execute([$callsign]);
    } while ($stmt->fetch());
    return $callsign;
}

function isValidCallsign($callsign) {
    return preg_match('/^SKY\d{4}$/', $callsign);
}

$errors = [];
$compteCree = false;      // compte créé, en attente de la confirmation par mail
$mailConfirmationOk = true;
$robotSuspecte = false;   // champ piège rempli : mêmes réponses qu'un succès, rien n'est créé

if ($_SERVER['REQUEST_METHOD'] === 'POST') {
    // champ_texte() : un champ envoyé en tableau devient '' (plus d'erreur PHP), 09/12/2026
    $callsign = strtoupper(champ_texte($_POST['callsign'] ?? ''));
    $prenom = champ_texte($_POST['prenom'] ?? '');
    $nom = champ_texte($_POST['nom'] ?? '');
    $email = champ_texte($_POST['email'] ?? '');
    $mdp = $_POST['motdepasse'] ?? '';
    $mdp2 = $_POST['motdepasse2'] ?? '';
    $piege = $_POST['ref_interne'] ?? '';
    $jetonFormulaire = $_POST['t_form'] ?? '';

    // Limites (09/12/2026, quota OVH de 200 mails par heure) :
    // 5 envois du formulaire par heure et par IP (essais ratés compris), puis 10 inscriptions par heure pour tout le site
    $logInscription = __DIR__ . '/../scripts/logs/inscriptions.log';
    $limiteIp = checkRateLimit($pdo, 'register', 5, 3600);
    $ipLog = $_SERVER['REMOTE_ADDR'] ?? 'unknown';

    if (!$limiteIp['allowed']) {
        $errors[] = t('register_error_rate_limit', ['minutes' => max(1, (int)ceil(($limiteIp['wait_seconds'] ?? 0) / 60))]);
        logMsg("Inscription refusee : trop de tentatives (5 par heure) - ip=" . $ipLog, $logInscription);
    } elseif ($piege !== '') {
        // Piège à robots (22/12/2026) : champ invisible pour un humain. Rempli : on fait semblant, rien n'est créé ni envoyé.
        $robotSuspecte = true;
        $callsign = genererCallsign($pdo);
        logMsg("Inscription refusee : champ piege rempli (robot probable) - ip=" . $ipLog, $logInscription);
    } elseif (($etatFormulaire = inscription_jeton_controler($jetonFormulaire)) !== 'ok') {
        // Formulaire sans jeton valable, envoyé moins de 3 s après son affichage, ou affiché depuis plus de 12 h
        $errors[] = t('register_error_form');
        logMsg("Inscription refusee : formulaire " . $etatFormulaire . " - ip=" . $ipLog, $logInscription);
    } elseif (empty($prenom) || empty($nom) || empty($email) || empty($mdp) || empty($mdp2)) {
        $errors[] = t('register_error_required');
    } elseif (!nom_pilote_valide($prenom) || !nom_pilote_valide($nom)) {
        $errors[] = t('register_error_name_invalid', ['max' => NOM_PILOTE_LONGUEUR_MAX]);
    } elseif (!filter_var($email, FILTER_VALIDATE_EMAIL)) {
        $errors[] = t('register_error_email');
    } elseif ($mdp !== $mdp2) {
        $errors[] = t('register_error_password_match');
    } elseif (mot_de_passe_trop_court($mdp)) {
        $errors[] = t('password_too_short', ['min' => MOT_DE_PASSE_LONGUEUR_MIN]);
    } else {
        // Si l'utilisateur a saisi un callsign, on vérifie son format
        if ($callsign !== '' && !isValidCallsign($callsign)) {
            $errors[] = t('register_error_callsign_format');
        }

        if (empty($errors)) {
            // Comptes jamais confirmés (G-17, 22/12/2026) : ceux dont le lien a expiré depuis 5 jours disparaissent ;
            // la même adresse dont le lien a expiré reprend sa place. Un lien encore valable n'est jamais repris
            // (sinon un tiers supprimerait le compte en attente d'un autre) ; l'indicatif reste retenu jusqu'à la purge.
            verif_nettoyer($pdo, $email);
        }

        // Formulaire renvoyé (double clic, retour arrière) par la même personne : même adresse, même mot de passe, indicatif
        // identique ou vide, compte encore en attente. Pas de second compte : un nouveau lien repart vers la même adresse.
        // Un tiers qui connaît seulement l'adresse ne peut pas passer ce contrôle (mot de passe choisi à l'inscription).
        $reprise = null;
        if (empty($errors)) {
            $stmt = $pdo->prepare("SELECT id, callsign, password FROM PILOTES WHERE email = ? AND actif = 0");
            $stmt->execute([$email]);
            $candidat = $stmt->fetch(PDO::FETCH_ASSOC);
            if ($candidat && verif_en_attente($pdo, $candidat['id'])
                && ($callsign === '' || $callsign === $candidat['callsign'])
                && password_verify($mdp, $candidat['password'])) {
                $reprise = $candidat;
                $callsign = $candidat['callsign'];
            }
        }

        // Indicatif saisi : unicité ; sinon on en génère un
        if (empty($errors) && !$reprise) {
            if ($callsign !== '') {
                $stmt = $pdo->prepare("SELECT id FROM PILOTES WHERE callsign = ?");
                $stmt->execute([$callsign]);
                if ($stmt->fetch()) {
                    $errors[] = t('register_error_callsign_used');
                }
            } else {
                $callsign = genererCallsign($pdo);
            }
        }

        // Si pas d'erreur sur callsign, on vérifie l'email
        if (empty($errors) && !$reprise) {
            $stmt = $pdo->prepare("SELECT id, actif FROM PILOTES WHERE email = ?");
            $stmt->execute([$email]);
            $existant = $stmt->fetch();
            if ($existant) {
                // Compte qui attend sa confirmation (lien encore valable) : message qui renvoie vers le nouveau lien
                $enAttente = (int)$existant['actif'] === 0 && verif_en_attente($pdo, $existant['id']);
                $errors[] = t($enAttente ? 'register_error_email_pending' : 'register_error_email_used');
            }
        }
    }

    // Plafond du site, compté seulement pour un formulaire valide, juste avant la création du compte
    if (empty($errors) && !$robotSuspecte) {
        $limiteSite = checkRateLimit($pdo, 'register_global', 10, 3600, '*');
        if (!$limiteSite['allowed']) {
            $errors[] = t('register_error_closed', ['minutes' => max(1, (int)ceil(($limiteSite['wait_seconds'] ?? 0) / 60))]);
            logMsg("Inscription refusee : plafond du site atteint (10 par heure) - ip=" . $ipLog, $logInscription);
        }
    }

    // Si toujours pas d'erreur, on insert : compte INACTIF (actif = 0) jusqu'au clic sur le lien du mail
    if (empty($errors) && !$robotSuspecte && $reprise) {
        // Même personne qui renvoie le formulaire : nouveau lien (l'ancien ne marche plus), aucun nouveau compte
        $langueInscription = langue_autorisee($_SESSION['lang'] ?? null) ? $_SESSION['lang'] : 'fr';
        try {
            $jeton = verif_creer_jeton($pdo, (int)$reprise['id']);
            $compteCree = true;
        } catch (\Throwable $e) {
            logMsg("ERREUR: inscription impossible - " . $e->getMessage(), $logInscription);
            $errors[] = t('register_error_insert');
        }
        if ($compteCree) {
            logMsg("Inscription renvoyee (compte en attente, nouveau lien) - callsign: $callsign - ip=" . $ipLog, $logInscription);
            $mailConfirmationOk = verif_envoyer_mail($jeton, [
                'callsign' => $callsign, 'prenom' => $prenom, 'email' => $email, 'langue' => $langueInscription,
            ], $logInscription);
        }
    } elseif (empty($errors) && !$robotSuspecte) {
        $hash = password_hash($mdp, PASSWORD_DEFAULT);
        // Langue du site au moment de l'inscription : celle des mails du pilote (lot 4, 08/12/2026)
        $langueInscription = langue_autorisee($_SESSION['lang'] ?? null) ? $_SESSION['lang'] : 'fr';
        // Affecter le grade 1 (Junior) à tout nouveau pilote
        // Compte et jeton ensemble : sans la ligne de jeton, un compte à actif = 0 passerait pour « désactivé par l'admin » et bloquerait
        // l'adresse et l'indicatif pour toujours (table absente, panne au milieu).
        $stmt = $pdo->prepare("INSERT INTO PILOTES (callsign, password, prenom, nom, email, admin, grade_id, revenus, actif, langue) VALUES (?, ?, ?, ?, ?, 0, 1, 0, 0, ?)");
        try {
            $pdo->beginTransaction();
            $stmt->execute([$callsign, $hash, $prenom, $nom, $email, $langueInscription]);
            $piloteId = (int)$pdo->lastInsertId();
            $jeton = verif_creer_jeton($pdo, $piloteId);
            $pdo->commit();
            $compteCree = true;
        } catch (\Throwable $e) {
            if ($pdo->inTransaction()) {
                $pdo->rollBack();
            }
            logMsg("ERREUR: inscription impossible - " . $e->getMessage(), $logInscription);
            $errors[] = t('register_error_insert');
        }
        if ($compteCree) {
            logMsg("Inscription enregistree (en attente de confirmation) - callsign: $callsign - langue: $langueInscription - ip=" . $ipLog, $logInscription);
            // Pas de session ouverte : le compte ne sert qu'après le clic sur le lien. Mail envoyé tout de suite (2 essais, 10 s au plus).
            $mailConfirmationOk = verif_envoyer_mail($jeton, [
                'callsign' => $callsign, 'prenom' => $prenom, 'email' => $email, 'langue' => $langueInscription,
            ], $logInscription);
        }
    }
}

?>

<main>
    <h2><?= t('register_title') ?></h2>
    <?php if (!empty($errors)): ?>
        <div class="alert error" role="alert">
            <ul>
                <?php foreach ($errors as $e): ?>
                    <li><?= htmlspecialchars($e) ?></li>
                <?php endforeach; ?>
            </ul>
        </div>
    <?php endif; ?>
    <?php if (empty($errors) && $_SERVER['REQUEST_METHOD'] === 'POST'): ?>
        <div class="alert success" role="status">
            <strong><?= t('register_success') ?></strong><br>
            <?= t('register_success_callsign') ?> <strong><?= htmlspecialchars($callsign) ?></strong>.<br>
            <?php if ($mailConfirmationOk): ?>
                <?= t('register_success_check_mail') ?>
            <?php endif; ?>
        </div>
        <?php if (!$mailConfirmationOk): ?>
            <div class="alert error" role="alert">
                <?= t('register_mail_failed') ?>
                <a href="/pages/renvoyer_verification.php"><?= t('register_resend_link') ?></a>
            </div>
        <?php endif; ?>
    <?php endif; ?>

    <?php if (!$compteCree && !$robotSuspecte): // formulaire masqué après une inscription réussie (pas de double envoi) ?>
    <form class="form-inscription" method="post" action="">
    <input type="hidden" name="t_form" value="<?= htmlspecialchars(inscription_jeton_creer()) ?>">
    <label class="champ-piege" aria-hidden="true"><?= t('register_honeypot_label') ?>
        <input type="text" name="ref_interne" value="" tabindex="-1" autocomplete="off">
    </label>
    <label><?= t('register_callsign') ?>
        <input type="text" name="callsign" pattern="SKY\d{4}" maxlength="7" placeholder="<?= t('register_callsign_placeholder') ?>">
    </label>

    <label><?= t('register_firstname') ?>
        <input type="text" name="prenom" maxlength="50" required>
    </label>

    <label><?= t('register_lastname') ?>
        <input type="text" name="nom" maxlength="50" required>
    </label>

    <label><?= t('register_email') ?>
        <input type="email" name="email" required>
    </label>

    <label><?= t('register_password') ?>
        <input type="password" name="motdepasse" required minlength="<?= MOT_DE_PASSE_LONGUEUR_MIN ?>">
    </label>

    <label><?= t('register_password_confirm') ?>
        <input type="password" name="motdepasse2" required minlength="<?= MOT_DE_PASSE_LONGUEUR_MIN ?>">
    </label>

    <button type="submit"><?= t('register_submit') ?></button>
    </form>
    <?php endif; ?>
</main>

<?php
include __DIR__ . '/../includes/footer.php';
?>
