<?php
// Page tamponnée : rendue avant l'envoi du mail (terminerReponse()) : le temps de réponse ne dit pas si une adresse a un compte en attente
ob_start();
session_start();
require_once __DIR__ . '/../includes/db_connect.php';
require_once __DIR__ . '/../includes/rate_limit.php';
require_once __DIR__ . '/../includes/verification_email.php';
// G-09 : un formulaire envoyé depuis un autre site est refusé (403), avant le limiteur
require_once __DIR__ . '/../includes/garde_origine.php';
garde_origine_verifier();
require_once __DIR__ . '/../includes/log_func.php';
include __DIR__ . '/../includes/header.php';
include __DIR__ . '/../includes/menu_guest.php';

/*
 * Renvoi du mail de confirmation (G-17, 22/12/2026). Même réponse que l'adresse ait un compte en attente ou non :
 * la page ne dit pas si une adresse est inscrite, et le mail part APRÈS la réponse (même temps de réponse dans tous les cas).
 * Limites : 3 demandes par 5 minutes et par IP, 20 demandes par heure pour tout le site, et 2 minutes entre deux mails pour un même
 * compte (pas de mail répété vers une adresse tierce). Le nouveau lien remplace l'ancien.
 */
$msg = '';
$msgOk = false;
$logInscription = __DIR__ . '/../scripts/logs/inscriptions.log';
$aEnvoyer = null; // [jeton, pilote] : mail à envoyer après la page

if ($_SERVER['REQUEST_METHOD'] === 'POST') {
    $limite = checkRateLimit($pdo, 'verif_renvoi', 3, 300);
    if (!$limite['allowed']) {
        $msg = t('forgot_error_rate_limit', ['minutes' => max(1, (int)ceil(($limite['wait_seconds'] ?? 0) / 60))]);
    } elseif (!($limiteSite = checkRateLimit($pdo, 'verif_renvoi_global', 20, 3600, '*'))['allowed']) {
        // Plafond du site (23/12/2026) : même quota de mails OVH (200 par heure) que les inscriptions ; compté à chaque demande,
        // compte en attente ou non, pour que la réponse ne dise rien sur les adresses
        $msg = t('mail_error_closed', ['minutes' => max(1, (int)ceil(($limiteSite['wait_seconds'] ?? 0) / 60))]);
        logMsg('Renvoi du lien refuse : plafond du site atteint (20 par heure) - ip=' . ($_SERVER['REMOTE_ADDR'] ?? 'unknown'), $logInscription);
    } else {
        $email = is_string($_POST['email'] ?? null) ? trim($_POST['email']) : '';
        try {
            verif_nettoyer($pdo); // nettoyage de fond des comptes jamais confirmés
            $st = $pdo->prepare('SELECT p.id, p.callsign, p.prenom, p.email, p.langue FROM PILOTES p
                                 JOIN verifications_email v ON v.pilote_id = p.id WHERE p.email = ? AND p.actif = 0');
            $st->execute([$email]);
            $pilote = $st->fetch(PDO::FETCH_ASSOC);
            if ($pilote && verif_attente_renvoi($pdo, $pilote['id']) === 0) {
                $aEnvoyer = [verif_creer_jeton($pdo, $pilote['id']), $pilote];
            }
        } catch (\Throwable $e) {
            // Réponse neutre quoi qu'il arrive (table absente, deux demandes simultanées) : l'erreur va au log
            logMsg('ERREUR: renvoi du mail de confirmation impossible : ' . $e->getMessage(), $logInscription);
            $aEnvoyer = null;
        }
        $msg = t('resend_success');
        $msgOk = true;
    }
}
?>

<main>
    <h2><?= t('resend_title') ?></h2>
    <p><?= t('resend_intro') ?></p>
    <form method="post" class="form-inscription form-etroite" autocomplete="off">
        <div class="form-group">
            <label for="email"><?= t('forgot_email_label') ?></label>
            <input type="email" name="email" id="email" required>
        </div>
        <button type="submit" class="btn"><?= t('resend_submit') ?></button>
    </form>
    <?php if ($msg): ?>
        <div class="alert <?= $msgOk ? 'success' : 'error' ?>" role="<?= $msgOk ? 'status' : 'alert' ?>">
            <?= htmlspecialchars($msg) ?>
        </div>
    <?php endif; ?>
</main>

<?php
include __DIR__ . '/../includes/footer.php';

if ($aEnvoyer) {
    require_once __DIR__ . '/../includes/mail_utils.php';
    terminerReponse();
    verif_envoyer_mail($aEnvoyer[0], $aEnvoyer[1], $logInscription, false);
    logMsg("Renvoi du mail de confirmation - callsign: {$aEnvoyer[1]['callsign']} - ip=" . ($_SERVER['REMOTE_ADDR'] ?? 'unknown'), $logInscription);
}
?>
