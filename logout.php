<?php
// Logout: destroy session and clear cookie.
// - Déconnexion depuis le navigateur : le jeton SimAddon est TOUJOURS CONSERVÉ, même si la session
//   du site a expiré entre-temps. La connexion depuis SimAddon range son jeton dans le cookie du
//   navigateur ; le supprimer ici bloquait l'envoi des vols suivants depuis G-05 (incident du 01/12/2026).
// - Déconnexion demandée par SimAddon (File > Logout) : reconnue à son User-Agent « SimAddon/ »
//   (toutes les versions depuis au moins la 5.1.0) ; le jeton du cookie est supprimé de la base.
session_start();
require_once __DIR__ . '/includes/log_func.php';

// Capture token/user before destroying session
$userId = $_SESSION['user']['id'] ?? null;
$callsign = $_SESSION['user']['callsign'] ?? '';
$logFile = __DIR__ . '/scripts/logs/login.log';
$token = $_COOKIE['simaddon_token'] ?? null;
$depuisSimAddon = strpos($_SERVER['HTTP_USER_AGENT'] ?? '', 'SimAddon/') !== false;

if ($depuisSimAddon && is_string($token) && $token !== '') {
	// attempt to remove token from DB; don't block logout on failure
	try {
		require_once __DIR__ . '/includes/db_connect.php';
		$stmt = $pdo->prepare('SELECT user_id FROM simaddon_tokens WHERE token = :token');
		$stmt->execute(['token' => $token]);
		$tokenUser = $stmt->fetchColumn();
		$stmt = $pdo->prepare('DELETE FROM simaddon_tokens WHERE token = :token');
		$stmt->execute(['token' => $token]);
		logMsg('SimAddon logout: token ' . ($tokenUser !== false ? 'of user ' . (int)$tokenUser . ' revoked.' : 'unknown, nothing revoked.'), $logFile);
	} catch (Exception $e) {
		// ignore DB errors during logout
		logMsg('SimAddon logout: DB error ' . $e->getMessage(), $logFile);
	}
} elseif (!empty($userId)) {
	logMsg('User ' . (int)$userId . ' (' . $callsign . ') logged out from the site, SimAddon token kept.', $logFile);
} elseif (is_string($token) && $token !== '') {
	logMsg('Logout from the site with an expired session, SimAddon token kept.', $logFile);
}

// Clear simaddon_token cookie
$isHttps = (!empty($_SERVER['HTTPS']) && $_SERVER['HTTPS'] !== 'off') || (isset($_SERVER['SERVER_PORT']) && (int)$_SERVER['SERVER_PORT'] === 443);
if (isset($_COOKIE['simaddon_token'])) {
	setcookie('simaddon_token', '', time() - 3600, '/', '', $isHttps, true);
	unset($_COOKIE['simaddon_token']);
}

// Destroy session completely
$_SESSION = [];
if (ini_get('session.use_cookies')) {
	$params = session_get_cookie_params();
	setcookie(session_name(), '', time() - 42000,
		$params['path'], $params['domain'], $params['secure'], $params['httponly']
	);
}
session_unset();
session_destroy();

header('Location: index.php');
exit();
