<?php
/*
-------------------------------------------------------------
 Script : garde_origine.php
 Emplacement : includes/

 Description :
 Protection CSRF centrale (G-09) des pages connectées.
 Un formulaire envoyé (POST) depuis un autre site est refusé :
 le navigateur indique la page d'origine (en-tête Origin, ou à défaut
 Referer), qui doit être ce site.

 - Origin « null » (page sandboxée, redirection d'un autre site) : refusé.
 - Ni Origin ni Referer (navigateur très ancien, extension qui les retire) :
   accepté, pour ne bloquer personne. Les navigateurs actuels envoient
   toujours Origin sur un POST venant d'un autre site.

 Inclus par require_login.php et require_admin.php. Les API de SimAddon
 n'utilisent pas ces fichiers (elles ont leur jeton, api_auth.php).
-------------------------------------------------------------
*/

/**
 * Vrai si la requête vient de ce site (ou si le navigateur ne dit rien).
 */
function garde_origine_ok($origin, $referer, $host)
{
    $source = ($origin !== null && $origin !== '') ? $origin : (string)$referer;
    if ($source === '') {
        return true;
    }
    if ($host === null || $host === '') {
        return false;
    }
    $p = parse_url($source);
    if (!is_array($p) || empty($p['host'])) {
        return false;
    }
    $srcHost = strtolower($p['host']) . (isset($p['port']) ? ':' . $p['port'] : '');
    $host = strtolower($host);
    if ($srcHost === $host) {
        return true;
    }
    // Host sans port alors que l'origine porte le port par défaut (ou l'inverse)
    $hostSansPort = preg_replace('/:(80|443)$/', '', $host);
    $srcSansPort = preg_replace('/:(80|443)$/', '', $srcHost);
    return $hostSansPort === $srcSansPort;
}

/**
 * Écrit un refus dans scripts/logs/garde_origine.log (JF, 09/12/2026 :
 * savoir si un pilote est bloqué à tort). Seulement le schéma et l'hôte
 * de l'origine (ni chemin ni paramètres du Referer), l'indicatif s'il est
 * connecté, pas d'IP. Les en-têtes viennent du navigateur : caractères de
 * contrôle retirés et longueur bornée, pour qu'ils n'ajoutent pas de ligne.
 */
function garde_origine_journaliser($origin, $referer, $host)
{
    $propre = function ($v) {
        return substr(preg_replace('/[\x00-\x1F\x7F]/', '', (string)$v), 0, 100);
    };
    $source = ($origin !== null && $origin !== '') ? (string)$origin : (string)$referer;
    $p = parse_url($source);
    if (is_array($p) && !empty($p['host'])) {
        $source = (isset($p['scheme']) ? $p['scheme'] . '://' : '') . $p['host'] . (isset($p['port']) ? ':' . $p['port'] : '');
    } elseif ($source !== 'null') {
        $source = '(illisible)';
    }
    $page = strtok((string)($_SERVER['SCRIPT_NAME'] ?? ''), '?');
    $pilote = isset($_SESSION['user']['callsign']) ? ' pilote=' . $propre($_SESSION['user']['callsign']) : '';
    require_once __DIR__ . '/log_func.php';
    logMsg('Formulaire refuse : page=' . $propre($page) . ' origine=' . $propre($source) . ' hote=' . $propre($host) . $pilote, 'garde_origine');
}

/**
 * Arrête un POST venant d'un autre site (HTTP 403).
 */
function garde_origine_verifier()
{
    if (($_SERVER['REQUEST_METHOD'] ?? 'GET') !== 'POST') {
        return;
    }
    $origin = $_SERVER['HTTP_ORIGIN'] ?? null;
    $referer = $_SERVER['HTTP_REFERER'] ?? '';
    $host = $_SERVER['HTTP_HOST'] ?? '';
    if (garde_origine_ok($origin, $referer, $host)) {
        return;
    }
    garde_origine_journaliser($origin, $referer, $host);
    http_response_code(403);
    header('Content-Type: text/plain; charset=utf-8');
    echo "Requête refusée : le formulaire ne vient pas de ce site.\n";
    exit;
}
