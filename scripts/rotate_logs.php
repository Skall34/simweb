<?php
/*
-------------------------------------------------------------
 Script : rotate_logs.php
 Emplacement : scripts/

 Description :
 Rotation mensuelle des logs du dossier scripts/logs/.
 Chaque ligne d'un fichier .log (sauf rotate_logs.log) datée d'un mois passé part dans l'archive de son mois,
 logs_AAAA-MM.zip, sous le nom du fichier. Les lignes du mois en cours restent dans le fichier.
 Un fichier dont toutes les lignes sont anciennes est vidé (il n'est pas supprimé : voir plus bas).
 Supprime les archives de la rotation précédente et les plus anciennes (gardées 30 jours environ, JF, 11/12/2026). Trace dans scripts/logs/rotate_logs.log, puis mail récapitulatif à l'admin.

 Fonctionnement :
 - Une ligne qui ne commence pas par une date (bloc de plusieurs lignes, ligne vide) suit la ligne datée qui la précède.
 - Les logs actifs sont découpés aussi (avant le 05/12/2026, seuls les fichiers non modifiés le mois écoulé
   étaient archivés : importer_vol_direct.log, maintenance.log, login.log... grossissaient sans fin).
 - Le fichier est verrouillé (flock) pendant la découpe : logMsg() écrit avec LOCK_EX, une ligne écrite à ce moment
   attend la fin de la découpe au lieu d'être perdue. Pour la même raison, un fichier vidé n'est pas supprimé.
 - Si l'archive du mois existe déjà, les lignes sont ajoutées à la suite de ce qu'elle contient. Relancé, le script
   ne trouve plus rien à archiver ; si une exécution s'est arrêtée entre l'archive et la découpe, les lignes déjà
   archivées ne sont pas ajoutées une seconde fois.
 - En cas d'échec de l'archive, le fichier n'est pas modifié.
 - Première exécution après une longue interruption : les mois en retard sont rattrapés, une archive par mois.

 Utilisation :
 - Tâche planifiée en début de mois (prod OVH : le 1er à 04:14, après les crons mensuels).
 - Vérifier rotate_logs.log ou le mail en cas d'anomalie.
 - Tests : docker-test/run_tests.sh, section 22.
-------------------------------------------------------------
*/
require_once __DIR__ . '/../includes/config.php';
require_once __DIR__ . '/../includes/log_func.php';
require_once __DIR__ . '/../includes/mail_utils.php';
require_once __DIR__ . '/../lang.php'; // t() pour le mail récapitulatif (absent avant le 05/12/2026 : le script s'arrêtait en erreur au mail)

$logDir = __DIR__ . '/logs/';
$logFile = $logDir . 'rotate_logs.log';
$mailSummaryEnabled = true;
$archivedFiles = [];
$deletedArchives = [];
$errors = [];
logMsg('[TRACE] Démarrage de la rotation des logs', $logFile);
if (!is_dir($logDir)) {
    $msg = "Dossier logs introuvable: $logDir";
    logMsg($msg, $logFile);
    echo "$msg\n";
    exit;
}

$currentMonth = date('Y-m');

/**
 * Découpe un fichier de log : renvoie [lignes par mois passé, lignes à garder].
 * Les lignes sans date suivent la ligne datée qui les précède ; celles d'avant la première date suivent la première date.
 */
function decouperLog($fh, $currentMonth) {
    $old = [];
    $keep = '';
    $month = null;
    $avant = '';
    while (($line = fgets($fh)) !== false) {
        if (preg_match('/^\[?(\d{4}-\d{2})-\d{2}/', $line, $m)) {
            $month = $m[1];
        }
        if ($month === null) {
            $avant .= $line;
            continue;
        }
        if ($avant !== '') {
            $line = $avant . $line;
            $avant = '';
        }
        if ($month < $currentMonth) {
            $old[$month] = ($old[$month] ?? '') . $line;
        } else {
            $keep .= $line;
        }
    }
    // fichier sans aucune date : on n'y touche pas
    $keep .= $avant;
    return [$old, $keep];
}

/**
 * Ajoute $texte à l'entrée $nom de l'archive du mois. Renvoie true si c'est fait (ou déjà fait).
 * En cas d'échec : $erreur pour le log (français), $erreurMail pour le mail (traduit).
 */
function ajouterArchive($zipFile, $nom, $texte, &$erreur, &$erreurMail) {
    $zip = new ZipArchive();
    $r = $zip->open($zipFile, ZipArchive::CREATE);
    if ($r !== true) {
        $erreur = "ouverture impossible (code $r)";
        $erreurMail = t('script_rotate_err_zip_open', ['zip' => basename($zipFile), 'code' => $r]);
        return false;
    }
    $existant = $zip->getFromName($nom);
    if ($existant !== false && $existant !== '' && str_ends_with($existant, $texte)) {
        $zip->close(); // déjà archivé par une exécution interrompue
        return true;
    }
    if ($existant !== false && $existant !== '' && !str_ends_with($existant, "\n")) {
        $existant .= "\n";
    }
    $zip->addFromString($nom, ($existant === false ? '' : $existant) . $texte);
    if (!$zip->close()) {
        $erreur = 'écriture impossible';
        $erreurMail = t('script_rotate_err_zip_write', ['zip' => basename($zipFile)]);
        return false;
    }
    return true;
}

foreach (glob($logDir . '*.log') as $f) {
    $nom = basename($f);
    if ($nom === basename($logFile)) continue;
    $fh = @fopen($f, 'r+');
    if ($fh === false) {
        $errors[] = "$nom : " . t('script_rotate_err_open');
        logMsg("Erreur: ouverture impossible de $f", $logFile);
        continue;
    }
    if (!flock($fh, LOCK_EX)) {
        fclose($fh);
        $errors[] = "$nom : " . t('script_rotate_err_lock');
        logMsg("Erreur: verrou impossible sur $f", $logFile);
        continue;
    }
    [$old, $keep] = decouperLog($fh, $currentMonth);
    if (empty($old)) {
        flock($fh, LOCK_UN);
        fclose($fh);
        continue;
    }
    ksort($old);
    $ok = true;
    foreach ($old as $mois => $texte) {
        $erreur = '';
        $erreurMail = '';
        if (!ajouterArchive($logDir . "logs_$mois.zip", $nom, $texte, $erreur, $erreurMail)) {
            $ok = false;
            $errors[] = "$nom : $erreurMail";
            logMsg("Erreur: archive logs_$mois.zip pour $nom : $erreur (fichier laissé tel quel)", $logFile);
            break;
        }
    }
    if ($ok) {
        ftruncate($fh, 0);
        rewind($fh);
        $ecrit = fwrite($fh, $keep);
        fflush($fh);
        if ($ecrit === false || $ecrit !== strlen($keep)) {
            // lignes anciennes déjà archivées ; celles du mois en cours n'ont pas pu être réécrites (disque plein ?)
            $errors[] = "$nom : " . t('script_rotate_err_rewrite');
            logMsg("Erreur: réécriture incomplète de $f (" . (int)$ecrit . " octets sur " . strlen($keep) . ")", $logFile);
        }
        $mois = array_keys($old);
        $periode = count($mois) > 1 ? reset($mois) . ' .. ' . end($mois) : reset($mois);
        $archivedFiles[] = "$nom ($periode)";
        logMsg("Archivé: $nom ($periode) -> " . implode(', ', array_map(fn($m) => "logs_$m.zip", $mois)), $logFile);
        echo "Archivé: $nom ($periode)\n";
    }
    flock($fh, LOCK_UN);
    fclose($fh);
}
if (empty($archivedFiles) && empty($errors)) {
    logMsg("[TRACE] Aucune ligne à archiver avant $currentMonth", $logFile);
}

// Conservation : une archive vit d'une rotation à la suivante (30 jours environ, JF, 11/12/2026 ; un an avant).
// Âge = date du fichier zip. 27 jours et pas 30 : l'archive faite le 1er février n'a que 28 jours le 1er mars.
foreach (glob($logDir . "logs_*.zip") as $zip) {
    if (filemtime($zip) < strtotime("-27 days")) {
        unlink($zip);
        $msg = "Archive supprimée: $zip";
        $deletedArchives[] = basename($zip);
        logMsg($msg, $logFile);
        echo "$msg\n";
    }
}
logMsg('[TRACE] Fin de la rotation des logs', $logFile);

// Envoi du mail recapitulatif
if ($mailSummaryEnabled && function_exists('sendSummaryMail')) {
    $subject = str_replace('{date}', date('d/m/Y H:i'), t('script_rotate_mail_subject'));
    $body = t('script_rotate_mail_intro') . "\n";
    if (!empty($archivedFiles)) {
        $body .= "\n" . t('script_rotate_mail_archived') . "\n";
        foreach ($archivedFiles as $f) {
            $body .= " - $f\n";
        }
    } else {
        $body .= "\n" . t('script_rotate_mail_no_archive') . "\n";
    }
    if (!empty($deletedArchives)) {
        $body .= "\n" . t('script_rotate_mail_deleted') . "\n";
        foreach ($deletedArchives as $a) {
            $body .= " - $a\n";
        }
    }
    if (!empty($errors)) {
        $body .= "\n" . t('script_rotate_mail_errors') . "\n";
        foreach ($errors as $e) {
            $body .= " - $e\n";
        }
    }
    $body .= "\n" . t('script_fret_mail_automatic');
    $to = VA_ADMIN_EMAIL;
    $mailResult = sendSummaryMail($subject, $body, $to, 10, ['habillage' => 'CRON · LOGS']);
    if ($mailResult === true || $mailResult === null || (is_array($mailResult) && !empty($mailResult['success']))) {
        logMsg("Mail recapitulatif envoye a $to", $logFile);
    } else {
        $errMsg = is_array($mailResult) ? (isset($mailResult['error']) ? $mailResult['error'] : json_encode($mailResult, JSON_UNESCAPED_UNICODE)) : (string)$mailResult;
        logMsg("Erreur lors de l'envoi du mail recapitulatif : $errMsg", $logFile);
    }
}
// pas de code de sortie en erreur : OVH suspend une tâche planifiée qui échoue ; les erreurs sont dans le log et le mail
