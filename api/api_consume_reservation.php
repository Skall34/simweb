<?php
/*
-------------------------------------------------------------
 Script : api_consume_reservation.php
 Emplacement : api/

 Description :
 API REST permettant de consommer une réservation au démarrage d'un vol ACARS.
 Change le statut de 'reserved' à 'in_flight' et marque l'appareil comme réservé.

 Paramètres POST (formulaire ou JSON) :
 - callsign : Callsign du pilote (obligatoire)
 - session_token : jeton SimAddon du pilote (obligatoire, vérifié : HTTP 401 sinon)
 - reservation_id : ID de la réservation (optionnel, doit appartenir au pilote)
 - immat : Immatriculation de l'appareil (optionnel, affine la recherche)
 - acars_cle : Clé ACARS du vol (optionnel, stockée pour traçabilité)

 Réponse JSON :
 - {status: 'ok', consumed: true, reservation: {...}} : Réservation consommée avec succès
 - {status: 'ok', consumed: false} : Aucune réservation trouvée
 - {status: 'error', message: '...'} : Erreur lors du traitement

 Utilisation :
 - Appelé par SimAddon au démarrage d'un vol pour activer la réservation.
 - Gère les transactions pour éviter les doubles réservations.

 Sécurité (G-06, 27/11/2026) : POST seulement, le pilote est celui du jeton
 (pilote_id reçu ignoré).

 Auteur :
 - Équipe de développement SimWeb
-------------------------------------------------------------
*/
require_once __DIR__ . '/../includes/db_connect.php';
require_once __DIR__ . '/../includes/log_func.php';
require_once __DIR__ . '/../includes/api_auth.php';
header('Content-Type: application/json');

$logFile = __DIR__ . '/../scripts/logs/api_consume_reservation.log';

if ($_SERVER['REQUEST_METHOD'] !== 'POST') {
    http_response_code(405);
    echo json_encode(['status' => 'error', 'message' => 'Méthode non autorisée']);
    exit;
}

// Formulaire POST, ou corps JSON
$input = $_POST;
if (empty($input)) {
    $decoded = json_decode(file_get_contents('php://input'), true);
    if (is_array($decoded)) {
        $input = $decoded;
    }
}

$reservation_id = isset($input['reservation_id']) ? intval($input['reservation_id']) : 0;
$callsign = isset($input['callsign']) ? trim($input['callsign']) : '';
$immat = isset($input['immat']) ? trim($input['immat']) : '';
$acars_cle = isset($input['acars_cle']) ? trim($input['acars_cle']) : '';

if ($callsign === '') {
    http_response_code(400);
    echo json_encode(['status'=>'error','message'=>'Missing callsign']);
    exit;
}

$pilote_id = api_require_pilote($pdo, $input['session_token'] ?? '', $callsign, $logFile);

try {
    $pdo->beginTransaction();

    if ($reservation_id) {
        $stmt = $pdo->prepare("SELECT * FROM RESERVATIONS WHERE id = ? AND pilote_id = ? FOR UPDATE");
        $stmt->execute([$reservation_id, $pilote_id]);
    } elseif ($immat) {
        $stmt = $pdo->prepare("SELECT * FROM RESERVATIONS WHERE pilote_id = ? AND immat = ? AND statut = 'reserved' LIMIT 1 FOR UPDATE");
        $stmt->execute([$pilote_id, $immat]);
    } else {
        $stmt = $pdo->prepare("SELECT * FROM RESERVATIONS WHERE pilote_id = ? AND statut = 'reserved' LIMIT 1 FOR UPDATE");
        $stmt->execute([$pilote_id]);
    }

    $reservation = $stmt->fetch(PDO::FETCH_ASSOC);
    if (!$reservation) {
        $pdo->rollBack();
        echo json_encode(['status'=>'ok','consumed'=>false]);
        exit;
    }

    // mark reservation in_flight
    $now = date('Y-m-d H:i:s');
    $update = $pdo->prepare("UPDATE RESERVATIONS SET statut = 'in_flight', date_debut = ?, acars_cle = ? WHERE id = ?");
    $update->execute([$now, $acars_cle, $reservation['id']]);

    // ensure FLOTTE.reservee stays set (or set it) for the aircraft immat
    if (!empty($reservation['immat'])) {
        $updF = $pdo->prepare("UPDATE FLOTTE SET reservee = 1 WHERE immat = ?");
        $updF->execute([$reservation['immat']]);
    }

    $pdo->commit();

    echo json_encode(['status'=>'ok','consumed'=>true,'reservation_id'=>$reservation['id'],'immat'=>$reservation['immat']]);

} catch (Exception $e) {
    if ($pdo->inTransaction()) $pdo->rollBack();
    logMsg('api_consume_reservation exception: ' . $e->getMessage(), $logFile);
    http_response_code(500);
    echo json_encode(['status'=>'error','message'=>'Erreur serveur']);
}
