<?php
require_once __DIR__ . '/../includes/db_connect.php';
require_once __DIR__ . '/../includes/rate_limit.php';
require_once __DIR__ . '/../includes/mail_utils.php';
require_once __DIR__ . '/../includes/log_func.php';
// G-09 sur les pages publiques (09/12/2026) : un formulaire envoyé depuis un autre site est refusé (403),
// avant le limiteur pour ne pas user le quota du visiteur.
require_once __DIR__ . '/../includes/garde_origine.php';
garde_origine_verifier();

include __DIR__ . '/../includes/header.php';

$msg = '';
$msgOk = false; // couleur du message : vert seulement pour le message neutre (09/12/2026, avant : mot « Erreur », français seul)

if ($_SERVER['REQUEST_METHOD'] === 'POST') {
    // Vérifier le rate limiting (3 tentatives max par 5 minutes)
    $rateCheck = checkRateLimit($pdo, 'forgot_password', 3, 300);
    if (!$rateCheck['allowed']) {
        $waitMinutes = ceil($rateCheck['wait_seconds'] / 60);
        $msg = t('forgot_error_rate_limit', ['minutes' => $waitMinutes]);
    } else {
    $email = is_string($_POST['email'] ?? null) ? trim($_POST['email']) : '';

    // Vérifier si l'email existe dans la table PILOTES
    $stmt = $pdo->prepare("SELECT id FROM PILOTES WHERE email = :email");
    $stmt->execute(['email' => $email]);
    if ($stmt->fetch()) {
        $token = bin2hex(random_bytes(32));
        $expires = date('Y-m-d H:i:s', time() + 3600);

        $stmt = $pdo->prepare("INSERT INTO password_resets (email, token, expires_at) VALUES (:email, :token, :expires)");
        $stmt->execute(['email' => $email, 'token' => $token, 'expires' => $expires]);

        $resetLink = VA_BASE_URL . "/pages/reset_password.php?token=$token";
        // Mail en HTML dans la langue du visiteur (lot 4 des mails, 08/12/2026). Le visiteur attend la réponse :
        // 2 essais, 10 s d'attente au plus. L'erreur du serveur de mail va au log, jamais à l'écran.
        $contenuMdp = mailMotDePasseContenu($resetLink, $_SESSION['lang'] ?? 'fr');
        $rMdp = sendSummaryMail($contenuMdp['subject'], $contenuMdp['html'], $email, 2, ['altBody' => $contenuMdp['text'], 'maxTotalWaitSeconds' => 10]);
        if ($rMdp === true || (is_array($rMdp) && !empty($rMdp['success']))) {
            $msg = t('forgot_success_mail');
            $msgOk = true;
        } else {
            $msg = t('forgot_error_mail');
            logMsg('ERREUR: mail de mot de passe oublie non envoye : ' . (is_array($rMdp) ? ($rMdp['error'] ?? '') : (string)$rMdp), __DIR__ . '/../scripts/logs/login.log');
        }
    } else {
        // Même message qu'une adresse inscrite (09/12/2026) : la page ne dit plus si une adresse a un compte
        $msg = t('forgot_success_mail');
        $msgOk = true;
    }
    } // Fin du if rate limit allowed
}
?>

<main>
    <h2><?= t('forgot_title') ?></h2>
    <form method="post" class="form-inscription" autocomplete="off" style="max-width:400px;">
        <div class="form-group">
            <label for="email"><?= t('forgot_email_label') ?></label>
            <input type="email" name="email" id="email" required>
        </div>
        <button type="submit" class="btn"><?= t('forgot_submit') ?></button>
    </form>
    <?php if ($msg): ?>
        <div class="alert <?= $msgOk ? 'success' : 'error' ?>">
            <?= htmlspecialchars($msg) ?>
        </div>
    <?php endif; ?>
</main>

<?php include __DIR__ . '/../includes/footer.php'; ?>