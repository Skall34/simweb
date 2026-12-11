<?php

/*

-------------------------------------------------------------

Page : admin_sky0707.php

Emplacement : admin/



Description :

Page d'administration réservée à l'utilisateur SKY0707. Permet de lancer les scripts de maintenance, import, assurance et crédit pour mise au point.

-------------------------------------------------------------

*/

session_start();
require_once __DIR__ . '/../includes/db_connect.php';
require_once __DIR__ . '/../includes/config.php';
require_once __DIR__ . '/../includes/require_login.php';
require_once __DIR__ . '/../includes/log_func.php';
require_once __DIR__ . '/../includes/header.php';
require_once __DIR__ . '/../includes/menu_logged.php';

// Vérification de l'utilisateur (super-admins list)
$callsign = $_SESSION['user']['callsign'] ?? ($_SESSION['callsign'] ?? null);
if (! $callsign || !in_array($callsign, explode(',', VA_SUPER_ADMIN_CALLSIGNS))) {
    header('Location: /index.php');
    exit;
}

/*
$scripts = [

    'maintenance.php' => 'Maintenance flotte',

    'assurance_mensuelle.php' => "Assurance mensuelle",

    'credit_mensualite.php' => "Mensualités crédit",

    'update_fret.php' => "Mise à jour du fret",

    'paiement_salaires_pilotes.php' => "Paiement salaires pilotes",

    'expire_reservations.php' => "Purge des réservations expirées"

];



// Scripts nécessitant un CSV

$csvScripts = [

    'import_from_acars.php' => 'Import dans la base FROM_ACARS depuis un CSV'

];



$result = '';



// Exécution script classique

if ($_SERVER['REQUEST_METHOD'] === 'POST' && isset($_POST['script'])) {

    $script = basename($_POST['script']);

    if (strpos($script, 'admin_') === 0) {

        $scriptPath = __DIR__ . '/' . $script;

    } else {

        $scriptPath = __DIR__ . '/../scripts/' . $script;

    }

    if (file_exists($scriptPath)) {

        ob_start();

        include $scriptPath;

        $result = trim(ob_get_clean());

        if ($script === 'update_fret.php') {

            $result = preg_replace('#<\/?(html|body)[^>]*>#i', '', $result);

        }

    } else {

        $result = "<div class='alert error'>Script introuvable : $script</div>";

    }

}



// Traitement import CSV

if ($_SERVER['REQUEST_METHOD'] === 'POST' && isset($_POST['csv_script']) && isset($_FILES['csv_file'])) {

    $csvScript = basename($_POST['csv_script']);

    $csvTmp = $_FILES['csv_file']['tmp_name'];

    $csvName = basename($_FILES['csv_file']['name']);

    $uploadDir = __DIR__ . '/../scripts/uploads/';

    if (!is_dir($uploadDir)) mkdir($uploadDir, 0777, true);

    $destPath = $uploadDir . uniqid('csv_') . '_' . $csvName;

    if (move_uploaded_file($csvTmp, $destPath)) {

        $scriptPath = __DIR__ . '/../scripts/' . $csvScript;

        if (file_exists($scriptPath)) {

            $_POST['csv_path'] = $destPath;

            ob_start();

            include $scriptPath;

            $result = trim(ob_get_clean());

        } else {

            $result = "<div class='alert error'>Script introuvable : $csvScript</div>";

        }

    } else {

        $result = "<div class='alert error'>Erreur lors de l'upload du fichier CSV.";

    }

}
*/

// Remplir le fret : remonte au minimum les aéroports qui en ont moins (même minimum que le cron du vendredi)
// Formulaire d'un autre site déjà refusé par require_login.php (garde_origine)
$message = '';
$messageErreur = false;
if ($_SERVER['REQUEST_METHOD'] === 'POST' && isset($_POST['remplir_fret'])) {
    require_once __DIR__ . '/../includes/fonctions_fret.php';
    try {
        $nbAeroports = remonterFretMinimum($pdo);
        $message = t('superadmin_fret_ok', ['n' => $nbAeroports]);
        logMsg("[menu super-admin] $callsign : $nbAeroports aéroports remontés au minimum de " . FRET_MINIMUM_KG . " kg", __DIR__ . '/../scripts/logs/update_fret.log');
    } catch (PDOException $e) {
        $message = t('superadmin_fret_erreur');
        $messageErreur = true;
        logMsg("[menu super-admin] ❌ Erreur fret : " . $e->getMessage(), __DIR__ . '/../scripts/logs/update_fret.log');
    }
}
?>

<main class="super-admin-menu">

    <h2>Super Administration</h2>

    <p>Bienvenue dans le menu de super administration. Sélectionnez une action à effectuer :</p>

    <?php if ($message !== ''): ?>
        <div class="alert <?= $messageErreur ? 'error' : 'success' ?>"><?= htmlspecialchars($message) ?></div>
    <?php endif; ?>
    <div class="super-admin-actions" aria-label="Actions de super administration">
        <a href="admin_config.php" class="super-admin-action">Administrer la compagnie</a>
        <a href="admin_annulation_vol.php" class="super-admin-action super-admin-action-danger"><?= t('admin_cancel_flight_menu_link') ?></a>
        <form method="post">
            <button type="submit" name="remplir_fret" value="1" class="super-admin-action" title="<?= htmlspecialchars(t('superadmin_fret_aide')) ?>"><?= t('superadmin_fret_bouton') ?></button>
        </form>
    </div>
</main>

<?php require_once __DIR__ . '/../includes/footer.php'; ?>

