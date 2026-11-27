<?php
/*
-------------------------------------------------------------
 Script : api_auth.php
 Emplacement : includes/

 Description :
 Authentification des API d'écriture appelées par SimAddon
 (import de vol, statut de vol, réservations).
 Le jeton `session_token` doit exister dans simaddon_tokens et
 appartenir au pilote désigné par le callsign.

 Un jeton expiré reste accepté pendant API_TOKEN_GRACE_HOURS :
 un vol commencé avant l'expiration du jeton (valable 15 jours)
 doit pouvoir être envoyé à l'arrivée.

 Utilisation :
   $piloteId = api_require_pilote($pdo, $token, $callsign, $logFile);
   (répond HTTP 401 en JSON et arrête le script si le contrôle échoue)
-------------------------------------------------------------
*/
require_once __DIR__ . '/log_func.php';

if (!defined('API_TOKEN_GRACE_HOURS')) {
    define('API_TOKEN_GRACE_HOURS', 24);
}

/**
 * Vérifie le jeton et son lien avec le pilote.
 *
 * @return array ['ok' => bool, 'pilote_id' => int|null, 'raison' => string]
 */
function api_verifier_pilote(PDO $pdo, $token, $callsign)
{
    $token = is_string($token) ? trim($token) : '';
    $callsign = is_string($callsign) ? trim($callsign) : '';
    if ($token === '') {
        return ['ok' => false, 'pilote_id' => null, 'raison' => 'jeton absent'];
    }
    if ($callsign === '') {
        return ['ok' => false, 'pilote_id' => null, 'raison' => 'callsign absent'];
    }

    $stmt = $pdo->prepare("SELECT user_id, expires_at FROM simaddon_tokens WHERE token = ? LIMIT 1");
    $stmt->execute([$token]);
    $row = $stmt->fetch(PDO::FETCH_ASSOC);
    if (!$row) {
        return ['ok' => false, 'pilote_id' => null, 'raison' => 'jeton inconnu'];
    }

    if ($row['expires_at'] !== null) {
        $limite = (new DateTime($row['expires_at']))->modify('+' . (int)API_TOKEN_GRACE_HOURS . ' hours');
        if (new DateTime() > $limite) {
            return ['ok' => false, 'pilote_id' => null, 'raison' => 'jeton expiré'];
        }
    }

    $stmtP = $pdo->prepare("SELECT id FROM PILOTES WHERE callsign = ? LIMIT 1");
    $stmtP->execute([$callsign]);
    $piloteId = $stmtP->fetchColumn();
    if ($piloteId === false) {
        return ['ok' => false, 'pilote_id' => null, 'raison' => 'pilote inconnu'];
    }
    if ((int)$piloteId !== (int)$row['user_id']) {
        return ['ok' => false, 'pilote_id' => null, 'raison' => 'jeton d\'un autre pilote'];
    }

    return ['ok' => true, 'pilote_id' => (int)$piloteId, 'raison' => ''];
}

/**
 * Comme api_verifier_pilote, mais répond HTTP 401 et termine le script en cas d'échec.
 * Les SimAddon déployés (6.1.1) affichent un rejet quand le code HTTP n'est pas 2xx.
 *
 * @return int id du pilote authentifié
 */
function api_require_pilote(PDO $pdo, $token, $callsign, $logFile = null, $complement = '')
{
    try {
        $res = api_verifier_pilote($pdo, $token, $callsign);
    } catch (Exception $e) {
        if ($logFile) {
            logMsg('[api_auth] erreur : ' . $e->getMessage(), $logFile);
        }
        http_response_code(500);
        echo json_encode(['status' => 'error', 'message' => 'Erreur serveur']);
        exit;
    }
    if (!$res['ok']) {
        if ($logFile) {
            $ip = $_SERVER['REMOTE_ADDR'] ?? '?';
            logMsg("[api_auth] refus ({$res['raison']}) callsign=" . substr((string)$callsign, 0, 20) . " ip=$ip", $logFile);
        }
        http_response_code(401);
        echo json_encode([
            'status' => 'error',
            'message' => 'Session SimAddon invalide ou expirée : reconnectez-vous au site depuis SimAddon.' . $complement
        ]);
        exit;
    }
    return $res['pilote_id'];
}
