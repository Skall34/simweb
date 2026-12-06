<?php
if (session_status() === PHP_SESSION_NONE) {
    session_start();
}

// Langues disponibles : seules ces valeurs peuvent servir a construire un chemin d'inclusion
function langue_autorisee($lang) {
    return is_string($lang) && in_array($lang, ['fr', 'en', 'es'], true);
}

function load_lang() {
    if (isset($_GET['lang']) && langue_autorisee($_GET['lang'])) {
        if (isset($_SESSION['user']['id']) && ($_SESSION['lang'] ?? null) !== $_GET['lang']) {
            // Pilote connecté qui change de langue : enregistrée en fin de page (langue de ses mails)
            $_SESSION['langue_a_enregistrer'] = $_GET['lang'];
        }
        $_SESSION['lang'] = $_GET['lang'];
    }

    // Nettoie une valeur invalide deja presente en session
    if (isset($_SESSION['lang']) && !langue_autorisee($_SESSION['lang'])) {
        $_SESSION['lang'] = 'fr';
    }

    $lang = $_SESSION['lang'] ?? 'fr'; // par défaut français

    $file = __DIR__ . "/lang/$lang.php";

    if (file_exists($file)) {
        return include $file;
    }

    return include __DIR__ . "/lang/fr.php"; // fallback
}

$LANG = load_lang();

/**
 * Enregistre dans PILOTES.langue la langue choisie par le pilote connecté (langue de ses mails).
 * Appelée en fin de page, avec la connexion $pdo que la page a ouverte : aucune connexion en plus.
 * Si la page n'a pas de connexion, ou si la colonne manque (migration 015), on réessaie à la page suivante.
 */
function langue_pilote_enregistrer() {
    $lang = $_SESSION['langue_a_enregistrer'] ?? null;
    $id = $_SESSION['user']['id'] ?? null;
    $pdo = $GLOBALS['pdo'] ?? null;
    if (!langue_autorisee($lang) || !$id || !($pdo instanceof PDO)) {
        return;
    }
    try {
        $pdo->prepare('UPDATE PILOTES SET langue = ? WHERE id = ?')->execute([$lang, (int)$id]);
        unset($_SESSION['langue_a_enregistrer']);
    } catch (\Throwable $e) {
        // colonne absente ou base indisponible : nouvel essai à la page suivante
    }
}
if (!empty($_SESSION['langue_a_enregistrer'])) {
    register_shutdown_function('langue_pilote_enregistrer');
}

function t($key, $params = []) {
    global $LANG;
    $text = $LANG[$key] ?? $key;
    
    // Replace placeholders like :param with values from $params array
    foreach ($params as $param => $value) {
        $text = str_replace(':' . $param, $value, $text);
    }
    // Also support placeholders with braces {param}
    foreach ($params as $param => $value) {
        $text = str_replace('{' . $param . '}', $value, $text);
    }
    
    // Replace {VA_NAME}, {VA_CONTACT_EMAIL}, etc. with config values
    if (defined('VA_NAME')) {
        $text = str_replace('{VA_NAME}', VA_NAME, $text);
    }
    if (defined('VA_CONTACT_EMAIL')) {
        $text = str_replace('{VA_CONTACT_EMAIL}', VA_CONTACT_EMAIL, $text);
    }
    if (defined('VA_ADMIN_EMAIL')) {
        $text = str_replace('{VA_ADMIN_EMAIL}', VA_ADMIN_EMAIL, $text);
    }
    // Auto-replace common dynamic placeholders
    // {year} : current year
    $text = str_replace('{year}', date('Y'), $text);
    $text = str_replace('{YEAR}', date('Y'), $text);
    
    return $text;
}

/**
 * Fonction de traduction pour les scripts (cron, API) sans session
 * Charge temporairement le fichier de langue specifie
 * 
 * @param string $key Cle de traduction
 * @param array $params Parametres de remplacement
 * @param string|null $lang Code langue (fr, en, etc.) - si null, utilise 'fr' par defaut
 * @return string Texte traduit
 */
function t_mail($key, $params = [], $lang = null) {
    // Langue par defaut : francais
    if ($lang === null) {
        // Essayer de recuperer depuis config si defini
        $lang = defined('VA_DEFAULT_LANGUAGE') ? VA_DEFAULT_LANGUAGE : 'fr';
    }
    if (!langue_autorisee($lang)) {
        $lang = 'fr';
    }
    
    $file = __DIR__ . "/lang/$lang.php";
    
    if (file_exists($file)) {
        $LANG_TEMP = include $file;
    } else {
        $LANG_TEMP = include __DIR__ . "/lang/fr.php"; // fallback
    }
    
    $text = $LANG_TEMP[$key] ?? $key;
    
    // Replace placeholders like :param with values from $params array
    foreach ($params as $param => $value) {
        $text = str_replace(':' . $param, $value, $text);
    }
    // Also support placeholders with braces {param}
    foreach ($params as $param => $value) {
        $text = str_replace('{' . $param . '}', $value, $text);
    }
    
    // Replace {VA_NAME}, {VA_CONTACT_EMAIL}, etc. with config values
    if (defined('VA_NAME')) {
        $text = str_replace('{VA_NAME}', VA_NAME, $text);
    }
    if (defined('VA_CONTACT_EMAIL')) {
        $text = str_replace('{VA_CONTACT_EMAIL}', VA_CONTACT_EMAIL, $text);
    }
    if (defined('VA_ADMIN_EMAIL')) {
        $text = str_replace('{VA_ADMIN_EMAIL}', VA_ADMIN_EMAIL, $text);
    }
    // Auto-replace common dynamic placeholders
    $text = str_replace('{year}', date('Y'), $text);
    $text = str_replace('{YEAR}', date('Y'), $text);
    
    return $text;
}
