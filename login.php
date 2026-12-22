<?php
session_start();
require 'includes/db_connect.php'; // à créer: connexion à la base
require_once 'includes/log_func.php';
require_once 'includes/rate_limit.php';
require_once __DIR__ . '/includes/verification_email.php';
// G-09 sur les pages publiques (09/12/2026) : un formulaire envoyé depuis un autre site est refusé (403),
// avant le limiteur pour ne pas user le quota du visiteur. SimAddon passe par cette page dans le navigateur.
require_once __DIR__ . '/includes/garde_origine.php';
garde_origine_verifier();
require_once 'lang.php';

// support optional redirect parameter (only allow internal paths to avoid open-redirects)
function is_safe_redirect($url) {
    if (!is_string($url) || $url === '') return false;
    // G-14 : les navigateurs lisent « \ » comme « / » : « /\exemple.com » mène vers un autre site.
    if (strpos($url, '\\') !== false) return false;
    // ... et ignorent tabulations et retours à la ligne : « /\t/exemple.com » devient « //exemple.com ».
    if (preg_match('/[\x00-\x1F\x7F]/', $url) === 1) return false;
    // allow only absolute paths starting with a single slash, not protocol-relative (//)
    if (preg_match('#^/(?!/)#', $url) === 1) return true;

    // Allow special local callback URLs ending with /simaddon-callback/
    // Accept if the URL ends with that suffix and is a local path (no host),
    // or if it is an absolute URL on the same host.
    // if URL contains the simaddon callback marker anywhere, allow it under the same rules
    if (preg_match('#simaddon-callback#', $url) === 1) {
        $parts = parse_url($url);
        // G-14 : seulement http://127.0.0.1:port/... (adresse de SimAddon) ; un chemin sans hôte
        // est déjà accepté plus haut s'il commence par un seul « / ».
        if ($parts !== false && ($parts['scheme'] ?? '') === 'http' && ($parts['host'] ?? '') === '127.0.0.1') return true;
    }

    return false;
}

$redirect = '';
$token = '';
if ($_SERVER['REQUEST_METHOD'] === 'POST') {
    // Vérifier le rate limiting (5 tentatives max par 5 minutes)
    $rateCheck = checkRateLimit($pdo, 'login', 5, 300);
    if (!$rateCheck['allowed']) {
        $waitMinutes = ceil($rateCheck['wait_seconds'] / 60);
        $error = t('login_error_rate_limit', ['minutes' => $waitMinutes]);
        logMsg('Rate limit exceeded for IP ' . ($_SERVER['REMOTE_ADDR'] ?? 'unknown'), __DIR__ . '/scripts/logs/login.log');
    } else {
    $redirect = $_POST['redirect'] ?? '';
    $token = $_POST['token'] ?? '';
    $callsign = $_POST['callsign'] ?? '';
    $password = $_POST['password'] ?? '';

    // Prépare et execute requête
    // Sans filtre sur actif : un compte non confirmé (G-17, 22/12/2026) qui donne le bon mot de passe reçoit
    // un message précis ; tout autre compte inactif garde l'erreur générale.
    $stmt = $pdo->prepare('SELECT * FROM PILOTES WHERE callsign = ?');
    $stmt->execute([$callsign]);
    $user = $stmt->fetch();
    $nonConfirme = false;
    if ($user && (int)$user['actif'] !== 1) {
        if (password_verify($password, (string)$user['password'])) {
            try {
                $nonConfirme = verif_en_attente($pdo, $user['id']);
            } catch (\Throwable $e) {
                // table absente (migration 016 pas encore jouée) : compte inactif ordinaire
            }
        }
        $user = null;
    }

    if ($user && password_verify($password, $user['password'])) {
        // Auth OK - Réinitialiser le rate limit
        resetRateLimit($pdo, 'login');
        // G-14 : nouvel identifiant de session à chaque connexion (fixation de session)
        session_regenerate_id(true);
    logMsg('User ' . $user['id'] . ' (' . $user['callsign'] . ') logged in successfully.', __DIR__ . '/scripts/logs/login.log');
        $_SESSION['user'] = [
            'id' => $user['id'],
            'callsign' => $user['callsign']
        ];
        // Ajout : instanciation explicite du callsign pour la session
        $_SESSION['callsign'] = $user['callsign'];
        // Mise à jour de la date de dernière connexion
        $update = $pdo->prepare("UPDATE PILOTES SET derniere_connexion = NOW() WHERE id = :id");
        $update->execute(['id' => $user['id']]);
        // Langue du pilote (langue de ses mails) : un choix fait avant la connexion est enregistré,
        // sinon le site reprend la langue enregistrée. Sans la colonne (migration 015) : rien ne change.
        if (isset($_SESSION['lang']) && langue_autorisee($_SESSION['lang'])) {
            if (($user['langue'] ?? null) !== null && $user['langue'] !== $_SESSION['lang']) {
                try {
                    $pdo->prepare('UPDATE PILOTES SET langue = ? WHERE id = ?')->execute([$_SESSION['lang'], $user['id']]);
                } catch (\Throwable $e) {
                    // colonne absente : ignoré
                }
            }
        } elseif (isset($user['langue']) && langue_autorisee($user['langue'])) {
            $_SESSION['lang'] = $user['langue'];
        }
        // Associate token with session if provided (ensure session continuity)
        if (!empty($token)) {
            // session id already regenerated above (G-14); store token
            $_SESSION['ext_token'] = $token;
            // set a secure HttpOnly cookie to help continuity with external callbacks
            $isHttps = (!empty($_SERVER['HTTPS']) && $_SERVER['HTTPS'] !== 'off') || (isset($_SERVER['SERVER_PORT']) && (int)$_SERVER['SERVER_PORT'] === 443);
            setcookie('simaddon_token', $token, 0, '/', '', $isHttps, true);
            // Persist token in database for cross-process/session continuity
            try {
                // expires in 15 days - adjust as needed
                $expiresAt = date('Y-m-d H:i:s', time() + 15 * 24 * 3600);
                // Ensure table `simaddon_tokens` exists (see migration SQL below)
                $stmtTok = $pdo->prepare(
                    "INSERT INTO simaddon_tokens (user_id, token, created_at, expires_at, ip, user_agent) VALUES (:user_id, :token, NOW(), :expires_at, :ip, :ua) " .
                    "ON DUPLICATE KEY UPDATE created_at = NOW(), expires_at = :expires_at_upd, ip = :ip_upd, user_agent = :ua_upd"
                );
                $params = [
                    'user_id' => $user['id'],
                    'token' => $token,
                    'expires_at' => $expiresAt,
                    'ip' => $_SERVER['REMOTE_ADDR'] ?? null,
                    'ua' => substr($_SERVER['HTTP_USER_AGENT'] ?? '', 0, 255),
                    // duplicate params for the UPDATE clause
                    'expires_at_upd' => $expiresAt,
                    'ip_upd' => $_SERVER['REMOTE_ADDR'] ?? null,
                    'ua_upd' => substr($_SERVER['HTTP_USER_AGENT'] ?? '', 0, 255)
                ];
                $stmtTok->execute($params);
                logMsg('Token persisted for user ' . $user['id'], __DIR__ . '/scripts/logs/login.log');
            } catch (Exception $e) {
                // Don't block login on DB token persistence failure; log if logger available
                logMsg('Token persistence failed: ' . $e->getMessage(), __DIR__ . '/scripts/logs/login.log');
            }
        }else{
            logMsg('No token provided for user ' . $user['id'] . ' during login.', __DIR__ . '/scripts/logs/login.log');
        }
        // Redirect to requested internal URL if valid, otherwise to index.php
        if (is_safe_redirect($redirect)) {
            header('Location: ' . $redirect);
        } else {
            header('Location: index.php');
        }
        exit;
    } elseif ($nonConfirme) {
        $error = t('login_error_unconfirmed');
        $erreurLienRenvoi = true;
    } else {
        $error = t('login_error_credentials');
    }
    } // Fin du if rate limit allowed
}
else {
    // GET: capture redirect and token parameters if provided
    $redirect = $_GET['redirect'] ?? '';
    $token = $_GET['token'] ?? '';
}
include 'includes/header.php';
?>

<main>
    <div class="login-container">
        <h2 class="text-center"><?= t('login_title') ?></h2>
        <?php if (!empty($error)) echo "<p class='flash-error text-center'>" . htmlspecialchars($error) . (!empty($erreurLienRenvoi) ? " <a href='/pages/renvoyer_verification.php'>" . htmlspecialchars(t('register_resend_link')) . "</a>" : '') . "</p>"; ?>
        <form method="post" action="login.php" class="form-column">
            <label class="login-label"><?= t('login_label_callsign') ?><br>
                <input type="text" name="callsign" required class="form-input">
            </label>
            <label class="login-label"><?= t('login_label_password') ?><br>
                <input type="password" name="password" required class="form-input">
            </label>
            <?php if (!empty($redirect)): ?>
                <input type="hidden" name="redirect" value="<?= htmlspecialchars($redirect, ENT_QUOTES) ?>">
            <?php endif; ?>
            <?php if (!empty($token)): ?>
                <input type="hidden" name="token" value="<?= htmlspecialchars($token, ENT_QUOTES) ?>">
            <?php endif; ?>
            <button type="submit" class="btn btn-full"><?= t('login_btn_submit') ?></button>
        </form>
    </div>
</main>

<?php include 'includes/footer.php'; ?>
