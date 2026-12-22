<?php
// Page tamponnée : rendue au navigateur avant les mails de bienvenue (terminerReponse())
ob_start();
header('Cache-Control: no-store'); // le lien porte le jeton : pas de copie en cache
session_start();
require_once __DIR__ . '/../includes/db_connect.php';
require_once __DIR__ . '/../includes/verification_email.php';
// G-09 : un formulaire envoyé depuis un autre site est refusé (403)
require_once __DIR__ . '/../includes/garde_origine.php';
garde_origine_verifier();
require_once __DIR__ . '/../includes/log_func.php';
include __DIR__ . '/../includes/header.php';
include __DIR__ . '/../includes/menu_guest.php';

/*
 * Confirmation de l'adresse mail (G-17, 22/12/2026). Le lien du mail ouvre cette page (GET) : elle ne change rien
 * et montre un bouton « Confirmer ». C'est le clic sur le bouton (POST) qui active le compte : un scanner de liens
 * (antivirus, messagerie) qui ouvre le lien du mail ne confirme donc pas à la place du pilote.
 */
$jeton = is_string($_GET['token'] ?? null) ? $_GET['token'] : (is_string($_POST['token'] ?? null) ? $_POST['token'] : '');
$etat = 'invalide'; // invalide | a_confirmer | confirme
$pilote = null;
$mailsApres = null;
$logInscription = __DIR__ . '/../scripts/logs/inscriptions.log';

if ($_SERVER['REQUEST_METHOD'] === 'POST') {
    $pilote = verif_confirmer($pdo, $jeton);
    if ($pilote) {
        $etat = 'confirme';
        $mailsApres = $pilote;
        logMsg("Compte confirme - callsign: {$pilote['callsign']} - ip=" . ($_SERVER['REMOTE_ADDR'] ?? 'unknown'), $logInscription);
    }
} else {
    $pilote = verif_chercher_jeton($pdo, $jeton);
    if ($pilote) {
        $etat = 'a_confirmer';
    }
}
?>

<main>
    <h2><?= t('verify_title') ?></h2>
    <?php if ($etat === 'confirme'): ?>
        <div class="alert success" role="status">
            <strong><?= t('verify_success') ?></strong><br>
            <?= t('verify_success_login') ?> <strong><?= htmlspecialchars($pilote['callsign']) ?></strong>.
        </div>
        <p><a class="btn btn-lien" href="/login.php"><?= t('verify_login_button') ?></a></p>
    <?php elseif ($etat === 'a_confirmer'): ?>
        <p><?= t('verify_intro') ?> <strong><?= htmlspecialchars($pilote['callsign']) ?></strong>.</p>
        <form method="post">
            <input type="hidden" name="token" value="<?= htmlspecialchars($jeton) ?>">
            <button type="submit" class="btn"><?= t('verify_button') ?></button>
        </form>
    <?php else: ?>
        <div class="alert error" role="alert">
            <?= t('verify_invalid') ?>
            <a href="/pages/renvoyer_verification.php"><?= t('register_resend_link') ?></a>
        </div>
    <?php endif; ?>
</main>

<?php
include __DIR__ . '/../includes/footer.php';

// Alerte à l'admin et mail de bienvenue : déplacés ici depuis register.php (G-17) ; seules les adresses confirmées en reçoivent.
if ($mailsApres) {
    require_once __DIR__ . '/../includes/mail_utils.php';
    terminerReponse();
    verif_mails_apres_confirmation($pdo, $mailsApres);
}
?>
