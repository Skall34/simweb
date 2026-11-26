<?php
require_once __DIR__ . '/../includes/config.php';
require_once __DIR__ . '/../includes/image_avion.php';

// Retour à la page de la flotte, avec le résultat affiché en haut de page (jamais de page blanche)
function retour_flotte(string $immat, string $code): void
{
    $params = $immat !== '' ? ['immat' => $immat] : [];
    $params['img'] = $code;
    $url = '../pages/fleet.php?' . http_build_query($params);
    if (!headers_sent()) {
        header('Location: ' . $url);
    } else {
        // PHP a déjà écrit un avertissement (fichier trop gros, display_errors actif) : redirection par la page
        $u = htmlspecialchars($url, ENT_QUOTES);
        echo '<meta http-equiv="refresh" content="0;url=' . $u . '"><p><a href="' . $u . '">Retour à la flotte</a></p>';
    }
    exit;
}

// Fichier plus gros que la limite de PHP (post_max_size) : $_POST et $_FILES arrivent vides.
// Traité avant le contrôle admin, qui ne peut plus ouvrir la session dans ce cas ; rien n'est enregistré.
if ($_SERVER['REQUEST_METHOD'] === 'POST' && empty($_POST) && empty($_FILES) && (int)($_SERVER['CONTENT_LENGTH'] ?? 0) > 0) {
    retour_flotte('', 'trop_gros');
}

// Contrôle admin commun au site (vérifié en base) ; sinon, retour à l'accueil
require_once __DIR__ . '/../includes/require_admin.php';

if ($_SERVER['REQUEST_METHOD'] !== 'POST') {
    retour_flotte('', 'invalide');
}

$immat = preg_replace('/[^A-Z0-9\-]/i', '', (string)($_POST['immat'] ?? ''));
if ($immat === '' || !isset($_FILES['image']) || !is_array($_FILES['image'])) {
    retour_flotte($immat, 'invalide');
}
$file = $_FILES['image'];
if (in_array($file['error'], [UPLOAD_ERR_INI_SIZE, UPLOAD_ERR_FORM_SIZE], true)) {
    retour_flotte($immat, 'trop_gros');
}
if ($file['error'] !== UPLOAD_ERR_OK || !is_uploaded_file($file['tmp_name'])) {
    retour_flotte($immat, 'envoi');
}

$ext = strtolower(pathinfo((string)$file['name'], PATHINFO_EXTENSION));
if (!in_array($ext, ['jpg', 'jpeg', 'png', 'gif', 'webp'], true)) {
    retour_flotte($immat, 'format');
}

$uploadDir = __DIR__ . '/../assets/images/fleet/';
if (!is_dir($uploadDir) && !@mkdir($uploadDir, 0755, true)) {
    retour_flotte($immat, 'ecriture');
}

// Toujours enregistrée en JPEG sous <immat>.jpg : c'est le fichier affiché par pages/fleet.php
retour_flotte($immat, image_avion_enregistrer($file['tmp_name'], $uploadDir . $immat . '.jpg'));
