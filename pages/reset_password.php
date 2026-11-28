<?php
require_once __DIR__ . '/../includes/db_connect.php';
require_once __DIR__ . '/../includes/mot_de_passe.php';
include __DIR__ . '/../includes/header.php';

$msg = '';
$erreur = '';

if (isset($_GET['token'])) {
    $token = $_GET['token'];
    $stmt = $pdo->prepare("SELECT email, expires_at FROM password_resets WHERE token = :token");
    $stmt->execute(['token' => $token]);
    $row = $stmt->fetch(PDO::FETCH_ASSOC);

    if ($row && strtotime($row['expires_at']) > time()) {
        if ($_SERVER['REQUEST_METHOD'] === 'POST') {
            $newpass = $_POST['newpass'] ?? '';
            if (mot_de_passe_trop_court($newpass)) {
                $erreur = t('password_too_short', ['min' => MOT_DE_PASSE_LONGUEUR_MIN]);
            } else {
                $hash = password_hash($newpass, PASSWORD_DEFAULT);

                // Met à jour le mot de passe dans la table PILOTES
                $stmt = $pdo->prepare("UPDATE PILOTES SET password = :hash WHERE email = :email");
                $stmt->execute(['hash' => $hash, 'email' => $row['email']]);

                // G-13 : révoque les jetons SimAddon du ou des comptes de cette adresse
                $ids = $pdo->prepare("SELECT id FROM PILOTES WHERE email = :email");
                $ids->execute(['email' => $row['email']]);
                foreach ($ids->fetchAll(PDO::FETCH_COLUMN) as $piloteId) {
                    revoquer_jetons_simaddon($pdo, $piloteId);
                }

                // Supprime le token
                $pdo->prepare("DELETE FROM password_resets WHERE token = :token")->execute(['token' => $token]);

                $msg = 'ok';
            }
        }
        ?>
        <main>
            <h2><?= t('reset_password_title') ?></h2>
            <?php if ($msg): ?>
                <div class="alert success"><?= t('reset_password_success') ?></div>
            <?php else: ?>
                <?php if ($erreur): ?>
                    <div class="alert error"><?= htmlspecialchars($erreur, ENT_QUOTES) ?></div>
                <?php endif; ?>
                <form method="post" class="form-inscription form-etroite">
                    <div class="form-group">
                        <label for="newpass"><?= t('reset_password_new') ?> :</label>
                        <input type="password" name="newpass" id="newpass" required minlength="<?= MOT_DE_PASSE_LONGUEUR_MIN ?>">
                    </div>
                    <button type="submit" class="btn"><?= t('reset_password_change') ?></button>
                </form>
            <?php endif; ?>
        </main>
        <?php
    } else {
        ?>
        <main>
            <div class="alert error"><?= t('reset_password_invalid') ?></div>
        </main>
        <?php
    }
} else {
    ?>
    <main>
        <div class="alert error"><?= t('reset_password_missing') ?></div>
    </main>
    <?php
}

include __DIR__ . '/../includes/footer.php';
?>