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
    http_response_code(403);
    header('Content-Type: text/plain; charset=utf-8');
    echo "Requête refusée : le formulaire ne vient pas de ce site.\n";
    exit;
}
