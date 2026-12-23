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
    } elseif (!($limiteSite = checkRateLimit($pdo, 'forgot_global', 20, 3600, '*'))['allowed']) {
        // Plafond du site (23/12/2026) : les mails partent du même quota OVH (200 par heure) que les inscriptions ; compté à chaque
        // demande, adresse connue ou non, pour que la réponse ne dise rien sur les comptes
        $msg = t('mail_error_closed', ['minutes' => max(1, (int)ceil(($limiteSite['wait_seconds'] ?? 0) / 60))]);
        logMsg('Mot de passe oublie refuse : plafond du site atteint (20 par heure) - ip=' . ($_SERVER['REMOTE_ADDR'] ?? 'unknown'), __DIR__ . '/../scripts/logs/login.log');
    } else {
    $email = is_string($_POST['email'] ?? null) ? trim($_POST['email']) : '';

    // Vérifier si l'email existe dans la table PILOTES
    $stmt = $pdo->prepare("SELECT id FROM PILOTES WHERE email = :email");
    $stmt->execute(['email' => $email]);
    if ($stmt->fetch()) {
        // Un mail par adresse et par 2 minutes (23/12/2026) : pas de boîte inondée par des demandes répétées. Lien encore récent
        // (expires_at = création + 1 h) : même message neutre, aucun nouveau mail. Un envoi raté efface sa ligne (voir plus bas).
        $stmt = $pdo->prepare("SELECT COUNT(*) FROM password_resets WHERE email = :email AND expires_at > :limite");
        $stmt->execute(['email' => $email, 'limite' => date('Y-m-d H:i:s', time() + 3600 - 120)]);
        if ((int)$stmt->fetchColumn() > 0) {
            $msg = t('forgot_success_mail');
            $msgOk = true;
        } else {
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
            // Lien jamais reçu : on l'efface, le visiteur peut réessayer tout de suite sans attendre les 2 minutes
            $pdo->prepare("DELETE FROM password_resets WHERE token = :token")->execute(['token' => $token]);
        }
        } // Fin du if « pas de lien récent »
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