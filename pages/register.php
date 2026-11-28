<?php
session_start();
require_once(__DIR__ . "/../includes/db_connect.php");
require_once __DIR__ . '/../includes/mot_de_passe.php';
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
    $callsign = strtoupper(trim($_POST['callsign'] ?? ''));
    $prenom = trim($_POST['prenom'] ?? '');
    $nom = trim($_POST['nom'] ?? '');
    $email = trim($_POST['email'] ?? '');
    $mdp = $_POST['motdepasse'] ?? '';
    $mdp2 = $_POST['motdepasse2'] ?? '';

    if (empty($prenom) || empty($nom) || empty($email) || empty($mdp) || empty($mdp2)) {
        $errors[] = t('register_error_required');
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

    // Si toujours pas d'erreur, on insert
    if (empty($errors)) {
        $hash = password_hash($mdp, PASSWORD_DEFAULT);
        // Affecter le grade 1 (Junior) à tout nouveau pilote
        $stmt = $pdo->prepare("INSERT INTO PILOTES (callsign, password, prenom, nom, email, admin, grade_id, revenus, actif) VALUES (?, ?, ?, ?, ?, 0, 1, 0, 1)");
        if(!$stmt->execute([$callsign, $hash, $prenom, $nom, $email])) {
            $errors[] = t('register_error_insert');
        } else {
            $_SESSION['user'] = [
                'callsign' => $callsign,
                'prenom' => $prenom,
                'nom' => $nom,
            ];
            // Envoi d'un mail à l'admin
            try {
                require_once __DIR__ . '/../includes/mail_utils.php';
                require_once __DIR__ . '/../includes/PHPMailer/PHPMailer.php';
                require_once __DIR__ . '/../includes/PHPMailer/SMTP.php';
                require_once __DIR__ . '/../includes/PHPMailer/Exception.php';
                $mail = new PHPMailer\PHPMailer\PHPMailer(true);
                $mail->isSMTP();
                $mail->Host = SMTP_HOST;
                $mail->SMTPAuth = true;
                $mail->Username = SMTP_USERNAME;
                $mail->Password = SMTP_PASSWORD;
                $mail->SMTPSecure = SMTP_SECURE;
                $mail->Port = SMTP_PORT;
                $mail->setFrom(SMTP_FROM_EMAIL, SMTP_FROM_NAME);
                $mail->addAddress(VA_ADMIN_EMAIL);
                $mail->Subject = 'Nouvelle inscription pilote';
                $mail->CharSet = 'UTF-8';
                $mail->Body = "Un nouveau pilote vient de s'inscrire :\n" .
                    "Callsign : $callsign\n" .
                    "Nom : $prenom $nom\n" .
                    "Email : $email\n";
                $mail->send();
            } catch (Exception $e) {
                // Optionnel : log ou ignorer
            }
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
        <input type="text" name="prenom" required>
    </label>

    <label><?= t('register_lastname') ?>
        <input type="text" name="nom" required>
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
?>
