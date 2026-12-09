<?php
// Page tamponnée : rendue au navigateur avant les mails d'inscription (terminerReponse(), lot 4 du 08/12/2026)
ob_start();
session_start();
require_once(__DIR__ . "/../includes/db_connect.php");
require_once __DIR__ . '/../includes/mot_de_passe.php';
require_once __DIR__ . '/../includes/nom_pilote.php';
require_once __DIR__ . '/../includes/rate_limit.php';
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

if ($_SERVER['REQUEST_METHOD'] === 'POST') {
    // champ_texte() : un champ envoyé en tableau devient '' (plus d'erreur PHP), 09/12/2026
    $callsign = strtoupper(champ_texte($_POST['callsign'] ?? ''));
    $prenom = champ_texte($_POST['prenom'] ?? '');
    $nom = champ_texte($_POST['nom'] ?? '');
    $email = champ_texte($_POST['email'] ?? '');
    $mdp = $_POST['motdepasse'] ?? '';
    $mdp2 = $_POST['motdepasse2'] ?? '';

    // Limites (09/12/2026, quota OVH de 200 mails par heure, 2 mails par inscription) :
    // 5 envois du formulaire par heure et par IP (essais ratés compris), puis 10 inscriptions par heure pour tout le site
    $logInscription = __DIR__ . '/../scripts/logs/inscriptions.log';
    $limiteIp = checkRateLimit($pdo, 'register', 5, 3600);

    if (!$limiteIp['allowed']) {
        $errors[] = t('register_error_rate_limit', ['minutes' => max(1, (int)ceil(($limiteIp['wait_seconds'] ?? 0) / 60))]);
        logMsg("Inscription refusee : trop de tentatives (5 par heure) - ip=" . ($_SERVER['REMOTE_ADDR'] ?? 'unknown'), $logInscription);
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
        // Si l'utilisateur a saisi un callsign, on vérifie sa validité et unicité
        if ($callsign !== '') {
            if (!isValidCallsign($callsign)) {
                $errors[] = t('register_error_callsign_format');
            } else {
                $stmt = $pdo->prepare("SELECT id FROM PILOTES WHERE callsign = ?");
                $stmt->execute([$callsign]);
                if ($stmt->fetch()) {
                    $errors[] = t('register_error_callsign_used');
                }
            }
        } else {
            // Sinon on génère un callsign automatiquement
            $callsign = genererCallsign($pdo);
        }

        // Si pas d'erreur sur callsign, on vérifie l'email
        if (empty($errors)) {
            $stmt = $pdo->prepare("SELECT id FROM PILOTES WHERE email = ?");
            $stmt->execute([$email]);
            if ($stmt->fetch()) {
                $errors[] = t('register_error_email_used');
            }
        }
    }

    // Plafond du site, compté seulement pour un formulaire valide, juste avant la création du compte
    if (empty($errors)) {
        $limiteSite = checkRateLimit($pdo, 'register_global', 10, 3600, '*');
        if (!$limiteSite['allowed']) {
            $errors[] = t('register_error_closed', ['minutes' => max(1, (int)ceil(($limiteSite['wait_seconds'] ?? 0) / 60))]);
            logMsg("Inscription refusee : plafond du site atteint (10 par heure) - ip=" . ($_SERVER['REMOTE_ADDR'] ?? 'unknown'), $logInscription);
        }
    }

    // Si toujours pas d'erreur, on insert
    if (empty($errors)) {
        $hash = password_hash($mdp, PASSWORD_DEFAULT);
        // Affecter le grade 1 (Junior) à tout nouveau pilote
        // Langue du site au moment de l'inscription : celle des mails du pilote (lot 4, 08/12/2026)
        $langueInscription = langue_autorisee($_SESSION['lang'] ?? null) ? $_SESSION['lang'] : 'fr';
        $stmt = $pdo->prepare("INSERT INTO PILOTES (callsign, password, prenom, nom, email, admin, grade_id, revenus, actif, langue) VALUES (?, ?, ?, ?, ?, 0, 1, 0, 1, ?)");
        if(!$stmt->execute([$callsign, $hash, $prenom, $nom, $email, $langueInscription])) {
            $errors[] = t('register_error_insert');
        } else {
            $_SESSION['user'] = [
                'callsign' => $callsign,
                'prenom' => $prenom,
                'nom' => $nom,
            ];
            // Mails envoyés après l'affichage de la page (fin du script) : admin, puis bienvenue au pilote
            $mailsInscription = [
                'callsign' => $callsign,
                'prenom' => $prenom,
                'nom' => $nom,
                'email' => $email,
                'langue' => $langueInscription,
            ];
        }
    }
}

?>

<main>
    <h2><?= t('register_title') ?></h2>
    <?php if (!empty($errors)): ?>
        <div class="erreurs">
            <ul>
                <?php foreach ($errors as $e): ?>
                    <li><?= htmlspecialchars($e) ?></li>
                <?php endforeach; ?>
            </ul>
        </div>
    <?php endif; ?>
    <?php if (empty($errors) && $_SERVER['REQUEST_METHOD'] === 'POST'): ?>
        <div class="success" style="background:#e6f9e6;color:#1a7e1a;padding:12px 18px;border-radius:6px;margin-bottom:18px;font-weight:bold;text-align:center;box-shadow:0 2px 8px #0001;">
            <?= t('register_success') ?><br><?= t('register_success_login') ?> <strong><?= htmlspecialchars($callsign) ?></strong>.
        </div>
    <?php endif; ?>

    <form class="form-inscription" method="post" action="">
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
</main>

<?php
include __DIR__ . '/../includes/footer.php';

// Mails de l'inscription, après la page (lot 4 des mails, 08/12/2026) : le visiteur n'attend pas le serveur de mail.
// Admin : habillage commun, contenu inchangé. Pilote : mail de bienvenue dans la langue du site (3 essais, 30 s au plus).
if (!empty($mailsInscription)) {
    require_once __DIR__ . '/../includes/mail_utils.php';
    require_once __DIR__ . '/../includes/log_func.php';
    terminerReponse();
    $logInscr = __DIR__ . '/../scripts/logs/inscriptions.log';
    $mi = $mailsInscription;
    try {
        $corpsAdmin = "Un nouveau pilote vient de s'inscrire :\n"
            . "Callsign : {$mi['callsign']}\n"
            . "Nom : {$mi['prenom']} {$mi['nom']}\n"
            . "Email : {$mi['email']}\n"
            . "Langue : {$mi['langue']}\n";
        $rA = sendSummaryMail('Nouvelle inscription pilote', $corpsAdmin, null, 3, ['habillage' => 'NOUVEAU PILOTE', 'maxTotalWaitSeconds' => 30]);
        if ($rA === true || (is_array($rA) && !empty($rA['success']))) {
            logMsg("SUCCESS: Mail admin envoye (inscription) - callsign: {$mi['callsign']}", $logInscr);
        } else {
            logMsg("ERREUR: Echec envoi mail admin (inscription) - callsign: {$mi['callsign']} : " . (is_array($rA) ? ($rA['error'] ?? '') : (string)$rA), $logInscr);
        }
    } catch (\Throwable $e) {
        logMsg("EXCEPTION: mail admin (inscription) - callsign: {$mi['callsign']} : " . $e->getMessage(), $logInscr);
    }
    try {
        if (!filter_var($mi['email'], FILTER_VALIDATE_EMAIL)) {
            logMsg("Mail de bienvenue non envoye (adresse invalide) - callsign: {$mi['callsign']}", $logInscr);
        } else {
            $cb = mailBienvenueContenu([
                'callsign' => $mi['callsign'],
                'prenom' => $mi['prenom'],
                'lien_simaddon' => mailLienSimAddon($pdo),
            ], $mi['langue']);
            logMsg("Envoi mail de bienvenue - callsign: {$mi['callsign']} - langue: {$mi['langue']}", $logInscr);
            $rB = sendSummaryMail($cb['subject'], $cb['html'], $mi['email'], 3, ['altBody' => $cb['text'], 'maxTotalWaitSeconds' => 30]);
            if ($rB === true || (is_array($rB) && !empty($rB['success']))) {
                logMsg("SUCCESS: Mail de bienvenue envoye - callsign: {$mi['callsign']} - langue: {$mi['langue']}", $logInscr);
            } else {
                logMsg("ERREUR: Echec envoi mail de bienvenue - callsign: {$mi['callsign']} : " . (is_array($rB) ? ($rB['error'] ?? '') : (string)$rB), $logInscr);
            }
        }
    } catch (\Throwable $e) {
        logMsg("EXCEPTION: mail de bienvenue - callsign: {$mi['callsign']} : " . $e->getMessage(), $logInscr);
    }
}
?>
