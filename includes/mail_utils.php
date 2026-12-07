<?php
/*
-------------------------------------------------------------
 Utilitaire : mail_utils.php
 Emplacement : includes/

 Description :
 Fournit une fonction centralisée pour envoyer un mail récapitulatif via PHPMailer.
 À utiliser en fin d'exécution des scripts pour notifier l'administrateur.
-------------------------------------------------------------
*/
require_once __DIR__ . '/config.php';
require_once __DIR__ . '/PHPMailer/PHPMailer.php';
require_once __DIR__ . '/PHPMailer/SMTP.php';
require_once __DIR__ . '/PHPMailer/Exception.php';

/**
 * Réponse exacte du serveur SMTP après un échec (code, code étendu, texte), par exemple
 * " [SMTP 550 5.7.1 : Message rejected as spam]". PHPMailer ne donne sinon qu'un message générique
 * (« SMTP Error: data not accepted. ») qui ne dit pas s'il s'agit d'un quota, d'un filtre anti-spam...
 * Chaîne vide si rien d'utile, ou si le détail figure déjà dans le message.
 * Échec de connexion : PHPMailer range alors le numéro d'erreur réseau (111, 110, 0...) à la place
 * du code SMTP et le texte réseau à la place du code étendu ; on n'affiche que ce texte : " [Connection refused]".
 */
function mailSmtpDetail($mail, $message) {
    if (!$mail) {
        return '';
    }
    try {
        $err = $mail->getSMTPInstance()->getError();
    } catch (\Throwable $t) {
        return '';
    }
    $smtpCode = trim((string)($err['smtp_code'] ?? ''));
    $detail = trim(preg_replace('/\s+/', ' ', (string)($err['detail'] ?? '')));
    if ($smtpCode !== '' && !preg_match('/^[2-5]\d\d$/', $smtpCode)) {
        $texte = trim(preg_replace('/\s+/', ' ', trim((string)($err['smtp_code_ex'] ?? '')) . ' ' . $detail));
        return ($texte === '' || strpos($message, $texte) !== false) ? '' : ' [' . $texte . ']';
    }
    $code = trim($smtpCode . ' ' . ($err['smtp_code_ex'] ?? ''));
    if ($detail !== '' && $code !== '' && strpos($detail, $code) === 0) {
        $detail = trim(substr($detail, strlen($code)));
    }
    if ($detail === '' && $code === '') {
        return '';
    }
    if ($detail !== '' && strpos($message, $detail) !== false) {
        return '';
    }
    return ' [SMTP ' . ($code !== '' ? $code . ' : ' : ': ') . $detail . ']';
}

function sendSummaryMail($subject, $body, $to = null, $maxRetries = 10, $options = []) {
    // Verifier si les constantes SMTP sont definies
    if (!defined('SMTP_HOST') || !defined('SMTP_USERNAME') || !defined('SMTP_PASSWORD')) {
        error_log('Mail non envoye : configuration SMTP manquante (config.php non configure)');
        return 'Configuration SMTP manquante';
    }
    
    // Si aucun destinataire specifie, utiliser l'admin
    if ($to === null) {
        if (!defined('VA_ADMIN_EMAIL')) {
            error_log('Mail non envoye : VA_ADMIN_EMAIL non defini');
            return 'Email administrateur non configure';
        }
        $to = VA_ADMIN_EMAIL;
    }
    
    // Extraire les pièces jointes si présentes
    $attachments = isset($options['attachments']) ? $options['attachments'] : [];
    
    $lastError = '';
    $delaySeconds = 3; // Delai initial entre les tentatives
    $retryLog = []; // Historique des tentatives pour logging
    $startTime = microtime(true);
    $attemptsDone = 0;
    $totalWaitSeconds = 0;
    
    // Options de retry
    $initialDelaySeconds = isset($options['initialDelaySeconds']) ? intval($options['initialDelaySeconds']) : 0;
    $baseDelaySeconds = isset($options['baseDelaySeconds']) ? intval($options['baseDelaySeconds']) : 3;
    $maxDelaySeconds = isset($options['maxDelaySeconds']) ? intval($options['maxDelaySeconds']) : 30;
    // Budget d'attente cumule : borne la duree totale d'un appel synchrone (API, page web)
    $maxTotalWaitSeconds = isset($options['maxTotalWaitSeconds']) ? intval($options['maxTotalWaitSeconds']) : 120;
    $jitterSeconds = isset($options['jitterSeconds']) ? intval($options['jitterSeconds']) : 3;
    $enableLock = isset($options['enableLock']) ? (bool)$options['enableLock'] : true;
    $lockFilePath = isset($options['lockFile']) ? $options['lockFile'] : (sys_get_temp_dir() . DIRECTORY_SEPARATOR . 'simweb_mail.lock');
    $smtpTimeout = isset($options['smtpTimeout']) ? intval($options['smtpTimeout']) : 15;
    $lockHandle = null;
    
    // Appliquer le delai de base
    $delaySeconds = max($baseDelaySeconds, 1);
    
    // Attente initiale (ex: decaler l'envoi apres minuit)
    if ($initialDelaySeconds > 0) {
        $msg = "INFO: Attente initiale avant envoi: {$initialDelaySeconds}s";
        error_log($msg);
        $retryLog[] = $msg;
        sleep($initialDelaySeconds);
    }
    
    // Verrou fichier pour serialiser les envois
    if ($enableLock) {
        $lockHandle = @fopen($lockFilePath, 'c');
        if ($lockHandle) {
            if (!@flock($lockHandle, LOCK_EX)) {
                $msg = "WARN: Impossible d'obtenir le verrou d'envoi ($lockFilePath)";
                error_log($msg);
                $retryLog[] = $msg;
            }
        } else {
            $msg = "WARN: Ouverture du fichier de verrou echouee ($lockFilePath)";
            error_log($msg);
            $retryLog[] = $msg;
        }
    }
    
    for ($attempt = 1; $attempt <= $maxRetries; $attempt++) {
        $mail = null;
        try {
            $mail = new PHPMailer\PHPMailer\PHPMailer(true);
            $mail->isSMTP();
            $mail->Host = SMTP_HOST;
            $mail->SMTPAuth = true;
            $mail->Username = SMTP_USERNAME;
            $mail->Password = SMTP_PASSWORD;
            $mail->SMTPSecure = defined('SMTP_SECURE') ? SMTP_SECURE : 'tls';
            $mail->Port = defined('SMTP_PORT') ? SMTP_PORT : 587;
            $mail->Timeout = $smtpTimeout;
            $mail->setFrom(
                defined('SMTP_FROM_EMAIL') ? SMTP_FROM_EMAIL : SMTP_USERNAME,
                defined('SMTP_FROM_NAME') ? SMTP_FROM_NAME : 'Virtual Airline'
            );
            $mail->addAddress($to);
            $mail->Subject = $subject;
            $mail->CharSet = 'UTF-8';
            
            // Envoi en HTML uniquement si le corps contient des balises HTML
            if (preg_match('/<[^>]+>/', $body)) {
                $mail->isHTML(true);
                $mail->Encoding = 'base64';
                $mail->Body = $body;
                if (isset($options['altBody']) && $options['altBody'] !== '') {
                    // Version texte fournie par l'appelant (lisible, avec ses retours à la ligne)
                    $mail->AltBody = $options['altBody'];
                } else {
                    // AltBody sans balises ni espaces multiples
                    $altBody = strip_tags($body);
                    $altBody = preg_replace('/\s+/', ' ', $altBody);
                    $mail->AltBody = trim($altBody);
                }
            } else {
                // Texte brut : encodage quoted-printable comme l'API qui fonctionne
                $mail->isHTML(false);
                $mail->Encoding = 'quoted-printable';
                $mail->Body = $body;
            }
            
            // Ajouter les pièces jointes
            if (!empty($attachments)) {
                foreach ($attachments as $attachment) {
                    if (is_array($attachment)) {
                        $mail->addAttachment($attachment['path'], $attachment['name'] ?? '');
                    } else {
                        $mail->addAttachment($attachment);
                    }
                }
            }
            
            $mail->send();
            if ($attempt > 1) {
                $msg = "SUCCESS: Mail envoye avec succes apres $attempt tentatives (to: $to)";
                error_log($msg);
                $retryLog[] = $msg;
            }
            
            // Liberer le verrou si acquis
            if ($lockHandle) {
                @flock($lockHandle, LOCK_UN);
                @fclose($lockHandle);
            }

            // Retourner true avec les infos de retry si necessaire
            $totalElapsed = round((microtime(true) - $startTime), 3);
            if ($attempt > 1) {
                $retryLog[] = "SUMMARY: Tentatives={$attempt}, DureeTotale={$totalElapsed}s";
                return ['success' => true, 'attempts' => $attempt, 'log' => $retryLog, 'elapsed' => $totalElapsed];
            }
            return true;
        } catch (Exception $e) {
            $lastError = $e->getMessage() . mailSmtpDetail($mail, $e->getMessage());
            $attemptsDone = $attempt;
            $msg = "FAILED: Tentative $attempt/$maxRetries echouee (to: $to) : " . $lastError;
            error_log($msg);
            $retryLog[] = $msg;
            
            // Si ce n'est pas la derniere tentative, attendre avant de reessayer
            if ($attempt < $maxRetries) {
                $jitter = ($jitterSeconds > 0) ? rand(0, $jitterSeconds) : 0;
                $wait = $delaySeconds + $jitter;
                if ($maxTotalWaitSeconds > 0 && ($totalWaitSeconds + $wait) >= $maxTotalWaitSeconds) {
                    $wait = $maxTotalWaitSeconds - $totalWaitSeconds;
                    if ($wait <= 0) {
                        $msg = "INFO: Budget d'attente global atteint ({$maxTotalWaitSeconds}s), abandon apres $attempt tentatives";
                        error_log($msg);
                        $retryLog[] = $msg;
                        break;
                    }
                }
                $retryLog[] = "INFO: Attente avant retry: {$wait}s (base={$delaySeconds}s, jitter={$jitter}s)";
                sleep($wait);
                $totalWaitSeconds += $wait;
                // Backoff exponentiel plafonne : couvre une fenetre de throttling plus large
                $delaySeconds = min($delaySeconds * 2, $maxDelaySeconds);
            }
        }
    }
    
    // Toutes les tentatives ont echoue
    $msg = "FATAL: Echec definitif envoi mail apres $attemptsDone tentatives (to: $to) : $lastError";
    error_log($msg);
    $retryLog[] = $msg;
    $totalElapsed = round((microtime(true) - $startTime), 3);
    $retryLog[] = "SUMMARY: Tentatives={$attemptsDone}, DureeTotale={$totalElapsed}s";
    
    // Liberer le verrou si acquis
    if ($lockHandle) {
        @flock($lockHandle, LOCK_UN);
        @fclose($lockHandle);
    }

    return ['success' => false, 'error' => $lastError, 'attempts' => $attemptsDone, 'log' => $retryLog, 'elapsed' => $totalElapsed];
}

/*
-------------------------------------------------------------
 Mails HTML mis en page (décision du 06/12/2026, _ia hors dépôt)
 Gabarit commun tiré de la « carte d'embarquement » : fond bleu nuit, carte blanche,
 bandeau bleu marine (nom de la compagnie à gauche, libellé à droite), pied en pointillés.
 Styles en ligne : obligatoires dans un mail. Toutes les valeurs passent par mailEchapper().
-------------------------------------------------------------
*/

/** Échappement HTML de toute valeur insérée dans un mail (UTF-8 invalide remplacé, jamais une chaîne vide). */
function mailEchapper($v) {
    return htmlspecialchars((string)$v, ENT_QUOTES | ENT_SUBSTITUTE, 'UTF-8');
}

/** Nom de la compagnie (VA_NAME), « Skywings » si la configuration ne le donne pas. */
function mailCompagnie() {
    return defined('VA_NAME') ? (string)VA_NAME : 'Skywings';
}

/**
 * Document HTML complet du gabarit commun.
 * $lang : attribut lang du document ; $titre : <title> (texte brut) ; $bandeau : libellé à droite du bandeau (texte brut) ;
 * $lignes : lignes de tableau déjà construites (<tr><td colspan="2">...</td></tr>) ; $pied : HTML du pied (déjà échappé).
 */
function mailGabarit($lang, $titre, $bandeau, $lignes, $pied) {
    $e = 'mailEchapper';
    return '<!DOCTYPE html><html lang="' . $e($lang) . '"><head><meta charset="utf-8"><title>' . $e($titre) . '</title></head>'
        . '<body style="margin:0;padding:0;background:#1a3552;">'
        . '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#1a3552;">'
        . '<tr><td align="center" style="padding:24px 10px;">'
        . '<table role="presentation" width="560" cellpadding="0" cellspacing="0" style="max-width:560px;width:100%;background:#ffffff;border-radius:10px;font-family:\'Segoe UI\',Tahoma,Arial,sans-serif;">'
        . '<tr>'
        . '<td style="background:#004080;color:#ffffff;padding:12px 20px;border-radius:10px 0 0 0;font-size:15px;font-weight:bold;">' . $e(strtoupper(mailCompagnie())) . '</td>'
        . '<td align="right" style="background:#004080;color:#b3c6e0;padding:12px 20px;border-radius:0 10px 0 0;font-size:12px;letter-spacing:1px;">' . $e($bandeau) . '</td>'
        . '</tr>'
        . $lignes
        . '<tr><td colspan="2" style="border-top:2px dashed #b3c6e0;padding:10px 20px;color:#999999;font-size:12px;">' . $pied . '</td></tr>'
        . '</table>'
        . '</td></tr></table>'
        . '</body></html>';
}

/** Ligne de texte libre (HTML déjà échappé) : salutation, phrase d'introduction. */
function mailLigneTexte($html) {
    return '<tr><td colspan="2" style="padding:16px 20px 0;font-size:14px;color:#222222;line-height:1.5;">' . $html . '</td></tr>';
}

/** Trajet en gros : départ, symbole central (HTML), arrivée, avec leurs libellés (texte brut). */
function mailLigneTrajet($dep, $arr, $lblDep, $lblArr, $milieu = '✈') {
    $e = 'mailEchapper';
    $gris = 'color:#888888;font-size:12px;';
    return '<tr><td colspan="2" style="padding:18px 20px 6px;">'
        . '<table role="presentation" width="100%" cellpadding="0" cellspacing="0">'
        . '<tr><td style="' . $gris . '">' . $e($lblDep) . '</td><td></td><td align="right" style="' . $gris . '">' . $e($lblArr) . '</td></tr>'
        . '<tr>'
        . '<td style="font-size:36px;font-weight:bold;color:#1a3552;">' . $e($dep) . '</td>'
        . '<td align="center" style="font-size:26px;color:#478ED4;">' . $milieu . '</td>'
        . '<td align="right" style="font-size:36px;font-weight:bold;color:#1a3552;">' . $e($arr) . '</td>'
        . '</tr></table>'
        . '</td></tr>';
}

/**
 * Rangée de colonnes « libellé au-dessus, valeur en gras, précision en dessous ».
 * $colonnes : liste de ['label' => texte, 'valeur' => HTML déjà échappé, 'sous' => texte facultatif] ;
 * la dernière colonne est alignée à droite.
 */
function mailLigneColonnes(array $colonnes) {
    $e = 'mailEchapper';
    $gris = 'color:#888888;font-size:12px;';
    $valeur = 'font-weight:bold;color:#222222;font-size:14px;';
    $petit = 'color:#555555;font-size:12px;font-weight:normal;';
    $n = count($colonnes);
    $l1 = '';
    $l2 = '';
    foreach (array_values($colonnes) as $i => $c) {
        $align = ($i === $n - 1 && $n > 1) ? ' align="right"' : '';
        $l1 .= '<td valign="top"' . $align . ' style="' . $gris . '">' . $e($c['label']) . '</td>';
        $sous = trim((string)($c['sous'] ?? ''));
        $l2 .= '<td valign="top"' . $align . ' style="' . $valeur . '">' . $c['valeur']
            . ($sous !== '' ? '<br><span style="' . $petit . '">' . $e($sous) . '</span>' : '') . '</td>';
    }
    return '<tr><td colspan="2" style="padding:6px 20px 16px;">'
        . '<table role="presentation" width="100%" cellpadding="0" cellspacing="0">'
        . '<tr>' . $l1 . '</tr><tr>' . $l2 . '</tr></table>'
        . '</td></tr>';
}

/**
 * Mail « Nouvelle réservation » envoyé à l'administrateur (pages/reserver_ligne.php),
 * en HTML façon carte d'embarquement, avec une version texte pour les messageries sans HTML.
 * Champs de $d : callsign, pilote_id, pilote_nom, icao_dep, icao_arr, ligne_id, immat, type_avion, date (horodatage).
 * Toutes les valeurs sont échappées (le nom du pilote est saisi à l'inscription). Nom de la compagnie : VA_NAME.
 * Français seul (mail adressé à l'admin, décision de JF du 06/12/2026).
 * Retour : ['subject' => ..., 'html' => ..., 'text' => ...] ; à envoyer par
 * sendSummaryMail($r['subject'], $r['html'], null, 10, ['altBody' => $r['text']]).
 */
function mailReservationContenu(array $d) {
    $e = 'mailEchapper';
    $compagnie = mailCompagnie();
    $callsign = (string)($d['callsign'] ?? '');
    $nom = trim((string)($d['pilote_nom'] ?? ''));
    $dep = (string)($d['icao_dep'] ?? '');
    $arr = (string)($d['icao_arr'] ?? '');
    $immat = (string)($d['immat'] ?? '');
    $type = trim((string)($d['type_avion'] ?? ''));
    $ts = isset($d['date']) ? (int)$d['date'] : time();
    $dateLongue = date('d/m/Y', $ts) . ' à ' . date('H:i', $ts);

    // Objet sur une ligne : jamais de retour à la ligne venu des données
    $subject = preg_replace('/[\r\n]+/', ' ', "[SimWeb] Nouvelle réservation : $immat ($dep → $arr)");

    $lignes = mailLigneTrajet($dep, $arr, 'DÉPART', 'ARRIVÉE')
        . mailLigneColonnes([
            ['label' => 'PILOTE', 'valeur' => $e($callsign), 'sous' => $nom],
            ['label' => 'APPAREIL', 'valeur' => $e($immat), 'sous' => $type],
            ['label' => 'LIGNE', 'valeur' => 'n°&nbsp;' . $e($d['ligne_id'] ?? '')],
            ['label' => 'RÉSERVÉ LE', 'valeur' => $e(date('d/m H:i', $ts))],
        ]);
    $pied = 'Message automatique du site ' . $e($compagnie) . ' · pilote n°&nbsp;' . $e($d['pilote_id'] ?? '') . ' · bon vol&nbsp;!';
    $html = mailGabarit('fr', $subject, "CARTE D'EMBARQUEMENT · RÉSERVATION", $lignes, $pied);

    $text = "Bonjour,\n\nUne nouvelle réservation a été effectuée.\n\n"
        . "Pilote : $callsign" . ($nom !== '' ? ", $nom" : '') . " (id : " . ($d['pilote_id'] ?? '') . ")\n"
        . "Ligne : $dep → $arr (id : " . ($d['ligne_id'] ?? '') . ")\n"
        . "Appareil : $immat" . ($type !== '' ? " ($type)" : '') . "\n"
        . "Réservé le : $dateLongue\n\n"
        . "Ceci est un message automatique du site $compagnie.\n";

    return ['subject' => $subject, 'html' => $html, 'text' => $text];
}

/** Pied des mails envoyés aux pilotes : message automatique + rappel que la case de « Mon Compte » coupe ces mails (pas de lien, JF 06/12/2026). */
function mailPiedPilote($lang) {
    $e = 'mailEchapper';
    return $e(t_mail('mail_pilote_footer_auto', ['compagnie' => mailCompagnie()], $lang))
        . '<br>' . $e(t_mail('mail_pilote_settings_hint', [], $lang));
}

/**
 * Mail « Réservation confirmée » envoyé au pilote, dans sa langue (PILOTES.langue), modèle carte d'embarquement.
 * Champs de $d : callsign, prenom, icao_dep, icao_arr, ligne_id, immat, type_avion, date, delai_heures (expiration).
 * Envoyé seulement si PILOTES.mails_actifs = 1 (case de « Mon Compte »).
 * Retour : ['subject', 'html', 'text'] ; envoi : sendSummaryMail(..., $email, n, ['altBody' => text]).
 */
function mailReservationPiloteContenu(array $d, $lang) {
    // t_mail() et langue_autorisee() viennent de lang.php. Attention (lot 3, API) : si lang.php est chargé pour la
    // première fois ici, $LANG reste local à cette fonction (t() ne traduit plus) et session_start() s'exécute :
    // charger lang.php en tête du script appelant.
    require_once __DIR__ . '/../lang.php';
    $lang = langue_autorisee($lang) ? $lang : 'fr';
    $tr = function ($k, $p = []) use ($lang) { return t_mail($k, $p, $lang); };
    $e = 'mailEchapper';
    $compagnie = mailCompagnie();
    $prenom = trim((string)($d['prenom'] ?? ''));
    $callsign = (string)($d['callsign'] ?? '');
    $dep = (string)($d['icao_dep'] ?? '');
    $arr = (string)($d['icao_arr'] ?? '');
    $immat = (string)($d['immat'] ?? '');
    $type = trim((string)($d['type_avion'] ?? ''));
    $ts = isset($d['date']) ? (int)$d['date'] : time();
    $delai = (int)($d['delai_heures'] ?? 24);

    $subject = preg_replace('/[\r\n]+/', ' ', $tr('mail_resa_pilote_subject', ['compagnie' => $compagnie, 'dep' => $dep, 'arr' => $arr]));
    $bonjour = $prenom !== '' ? $tr('mail_pilote_hello', ['prenom' => $prenom]) : $tr('mail_pilote_hello_anon');
    $intro = $tr('mail_resa_pilote_intro');
    $expire = $tr('mail_resa_pilote_expiry', ['heures' => $delai]);

    $lignes = mailLigneTexte($e($bonjour) . '<br>' . $e($intro))
        . mailLigneTrajet($dep, $arr, $tr('mail_lbl_departure'), $tr('mail_lbl_arrival'))
        . mailLigneColonnes([
            ['label' => $tr('mail_lbl_pilot'), 'valeur' => $e($callsign)],
            ['label' => $tr('mail_lbl_aircraft'), 'valeur' => $e($immat), 'sous' => $type],
            ['label' => $tr('mail_lbl_line'), 'valeur' => str_replace(' ', '&nbsp;', $e($tr('mail_lbl_line_number', ['num' => $d['ligne_id'] ?? ''])))],
            ['label' => $tr('mail_lbl_reserved_on'), 'valeur' => $e(date('d/m H:i', $ts))],
        ])
        . '<tr><td colspan="2" style="padding:0 20px 16px;font-size:13px;color:#555555;">' . $e($expire) . '</td></tr>';
    $html = mailGabarit($lang, $subject, $tr('mail_resa_pilote_banner'), $lignes, mailPiedPilote($lang));

    $text = $bonjour . "\n\n" . $intro . "\n\n"
        . $tr('mail_lbl_pilot_text') . " $callsign\n"
        . $tr('mail_lbl_line_text') . " $dep → $arr (" . $tr('mail_lbl_line_number', ['num' => $d['ligne_id'] ?? '']) . ")\n"
        . $tr('mail_lbl_aircraft_text') . " $immat" . ($type !== '' ? " ($type)" : '') . "\n"
        . $tr('mail_lbl_reserved_on_text') . " " . date('d/m/Y H:i', $ts) . "\n\n"
        . $expire . "\n\n"
        . $tr('mail_pilote_footer_auto', ['compagnie' => $compagnie]) . "\n"
        . $tr('mail_pilote_settings_hint') . "\n";

    return ['subject' => $subject, 'html' => $html, 'text' => $text];
}

/*
-------------------------------------------------------------
 Lot 3 des mails (07/12/2026) : mails d'un vol (enregistré ou rejeté), envoyés APRÈS la réponse
 à SimAddon ou au navigateur. SimAddon abandonne à 100 s : un mail qui réessaie ne doit jamais
 retarder la réponse (avant le lot 3, le mail de rejet partait avant le 422, sans délai réglé).
-------------------------------------------------------------
*/

/**
 * Termine la réponse HTTP (SimAddon ou navigateur), puis laisse le script continuer (mails avec réessais).
 * PHP-FPM (OVH) : fastcgi_finish_request(). Apache mod_php (Docker local) : tout le contenu tamponné est
 * renvoyé avec Content-Length et Connection: close, ce qui suffit au client pour lire la réponse en entier.
 * Le script appelant doit avoir lancé ob_start() avant toute sortie (sinon la longueur ne peut pas être donnée).
 */
function terminerReponse() {
    ignore_user_abort(true); // un client qui ferme la connexion n'interrompt pas les mails
    @set_time_limit(180);    // rejet : mail admin puis mail pilote, 30 s d'attente chacun au plus, plus le verrou d'envoi
    if (session_status() === PHP_SESSION_ACTIVE) {
        session_write_close(); // ne pas bloquer les autres pages du pilote pendant les mails
    }
    if (function_exists('fastcgi_finish_request')) {
        fastcgi_finish_request();
        return;
    }
    if (headers_sent()) {
        flush();
        return;
    }
    $contenu = '';
    while (ob_get_level() > 0) {
        $contenu = ob_get_clean() . $contenu;
    }
    header('Content-Length: ' . strlen($contenu));
    header('Connection: close');
    echo $contenu;
    flush();
}

/** Nombre au format de la langue : 12 450,5 (fr, es) ou 12,450.5 (en). Espace insécable comme séparateur des milliers. */
function mailNombre($n, $decimales, $lang) {
    if ($lang === 'en') {
        return number_format((float)$n, $decimales, '.', ',');
    }
    return number_format((float)$n, $decimales, ',', "\u{00A0}");
}

/** Montant avec le symbole de la devise du site (VA_CURRENCY_SYMBOL, avant ou après selon VA_CURRENCY_POSITION). */
function mailMontant($n, $lang) {
    $symbole = defined('VA_CURRENCY_SYMBOL') ? VA_CURRENCY_SYMBOL : '€';
    $valeur = mailNombre($n, 0, $lang);
    return (defined('VA_CURRENCY_POSITION') && VA_CURRENCY_POSITION === 'before')
        ? $symbole . $valeur : $valeur . "\u{00A0}" . $symbole;
}

/** Durée en heures (décimales) : « 37 h 25 » (clé mail_fmt_duration de la langue). */
function mailDuree($heures, $lang) {
    $minutes = (int)round(max(0, (float)$heures) * 60);
    return t_mail('mail_fmt_duration', ['h' => intdiv($minutes, 60), 'm' => sprintf('%02d', $minutes % 60)], $lang);
}

/** Durée d'un vol HH:MM:SS (CARNET_DE_VOL_GENERAL.temps_vol) en heures décimales. */
function mailHeuresDepuisTemps($temps) {
    if (!preg_match('/^(\d+):(\d{1,2})(?::(\d{1,2}))?$/', trim((string)$temps), $m)) {
        return 0;
    }
    return (int)$m[1] + (int)$m[2] / 60 + (int)($m[3] ?? 0) / 3600;
}

/** Encadré du motif d'un rejet (motifs séparés par « | » : un par ligne). $libelle : texte brut. */
function mailLigneMotif($libelle, $motif) {
    $e = 'mailEchapper';
    $lignes = array_filter(array_map('trim', explode('|', (string)$motif)), 'strlen');
    return '<tr><td colspan="2" style="padding:0 20px 16px;">'
        . '<div style="background:#fdecea;border-left:4px solid #c0392b;padding:10px 12px;font-size:13px;color:#222222;line-height:1.5;">'
        . '<b>' . $e($libelle) . '</b><br>' . implode('<br>', array_map($e, $lignes))
        . '</div></td></tr>';
}

/**
 * Barre de progression vers le grade suivant (présentation B choisie par JF le 06/12/2026).
 * $p : résultat de progressionGrade() (includes/fonctions_importer_vol.php). Retour : ['html' => lignes, 'text' => texte].
 */
function mailProgressionGrade(array $p, $lang) {
    $e = 'mailEchapper';
    $gris = 'color:#888888;font-size:12px;';
    $petit = 'color:#555555;font-size:12px;';
    if (!empty($p['max'])) {
        $t = t_mail('mail_grade_max', ['grade' => $p['actuel'] ?? ''], $lang);
        return ['html' => '<tr><td colspan="2" style="padding:0 20px 16px;font-size:13px;color:#2e7d32;">' . $e($t) . '</td></tr>', 'text' => $t];
    }
    $heures = mailDuree($p['heures'], $lang);
    $seuil = t_mail('mail_fmt_hours', ['h' => mailNombre($p['seuil'], 0, $lang)], $lang);
    $reste = mailDuree(max(0, $p['seuil'] - $p['heures']), $lang);
    $pct = $p['seuil'] > 0 ? (int)floor(100 * $p['heures'] / $p['seuil']) : 100;
    $pct = max(1, min(100, $pct));
    $barre = '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#e6edf5;border-radius:5px;"><tr>'
        . '<td width="' . $pct . '%" style="background:#478ED4;height:10px;border-radius:5px;font-size:0;line-height:0;">&nbsp;</td>'
        . ($pct < 100 ? '<td style="font-size:0;line-height:0;">&nbsp;</td>' : '')
        . '</tr></table>';
    $bas = !empty($p['du'])
        ? '<td colspan="2" style="' . $petit . 'color:#2e7d32;">' . $e(t_mail('mail_grade_due', ['grade' => $p['suivant']], $lang)) . '</td>'
        : '<td style="' . $petit . '">' . $e(t_mail('mail_grade_progress', ['heures' => $heures, 'seuil' => $seuil], $lang)) . '</td>'
          . '<td align="right" style="' . $petit . '">' . $e(t_mail('mail_grade_remaining', ['reste' => $reste], $lang)) . '</td>';
    $html = '<tr><td colspan="2" style="padding:0 20px 16px;">'
        . '<table role="presentation" width="100%" cellpadding="0" cellspacing="0"><tr>'
        . '<td style="' . $gris . '">' . $e($p['actuel'] ?? '') . '</td><td align="right" style="' . $gris . '">' . $e($p['suivant']) . '</td>'
        . '</tr></table>'
        . $barre
        . '<table role="presentation" width="100%" cellpadding="0" cellspacing="0"><tr>' . $bas . '</tr></table>'
        . '</td></tr>';
    $text = !empty($p['du'])
        ? t_mail('mail_grade_due', ['grade' => $p['suivant']], $lang)
        : t_mail('mail_grade_next_text', ['grade' => $p['suivant'], 'heures' => $heures, 'seuil' => $seuil, 'reste' => $reste], $lang);
    return ['html' => $html, 'text' => $text];
}

/** Symbole central du trajet avec un tampon (VOL ENREGISTRÉ, VOL REFUSÉ) en dessous. */
function mailTampon($texte, $couleur) {
    return '✈<br><span style="font-size:10px;letter-spacing:1px;font-weight:bold;color:' . $couleur . ';">' . mailEchapper($texte) . '</span>';
}

/**
 * Mail « Vol enregistré » envoyé au pilote, dans sa langue (présentation B : carnet de vol + barre vers le grade suivant).
 * Champs de $d : callsign, prenom, icao_dep, icao_arr, immat, type_avion, temps_vol (HH:MM:SS), payload (kg), note, recette,
 * progression (progressionGrade() ou null : pas de barre).
 */
function mailVolEnregistreContenu(array $d, $lang) {
    require_once __DIR__ . '/../lang.php'; // voir mailReservationPiloteContenu()
    $lang = langue_autorisee($lang) ? $lang : 'fr';
    $tr = function ($k, $p = []) use ($lang) { return t_mail($k, $p, $lang); };
    $e = 'mailEchapper';
    $compagnie = mailCompagnie();
    $prenom = trim((string)($d['prenom'] ?? ''));
    $callsign = (string)($d['callsign'] ?? '');
    $dep = (string)($d['icao_dep'] ?? '');
    $arr = (string)($d['icao_arr'] ?? '');
    $immat = (string)($d['immat'] ?? '');
    $type = trim((string)($d['type_avion'] ?? ''));
    $duree = mailDuree(mailHeuresDepuisTemps($d['temps_vol'] ?? ''), $lang);
    $charge = mailNombre($d['payload'] ?? 0, 0, $lang) . "\u{00A0}kg";
    $note = (int)($d['note'] ?? 0) . '/10';
    $recetteN = (float)($d['recette'] ?? 0);
    $recette = mailMontant($recetteN, $lang);

    $subject = preg_replace('/[\r\n]+/', ' ', $tr('mail_vol_ok_subject', ['compagnie' => $compagnie, 'dep' => $dep, 'arr' => $arr]));
    $bonjour = $prenom !== '' ? $tr('mail_pilote_hello', ['prenom' => $prenom]) : $tr('mail_pilote_hello_anon');
    $intro = $tr('mail_vol_ok_intro');
    $prog = !empty($d['progression']) ? mailProgressionGrade($d['progression'], $lang) : null;
    $valRecette = $recetteN < 0 ? '<span style="color:#c0392b;">' . $e($recette) . '</span>' : $e($recette);

    $lignes = mailLigneTexte($e($bonjour) . '<br>' . $e($intro))
        . mailLigneTrajet($dep, $arr, $tr('mail_lbl_departure'), $tr('mail_lbl_arrival'), mailTampon($tr('mail_vol_ok_stamp'), '#2e7d32'))
        . mailLigneColonnes([
            ['label' => $tr('mail_lbl_aircraft'), 'valeur' => $e($immat), 'sous' => $type],
            ['label' => $tr('mail_lbl_duration'), 'valeur' => $e($duree)],
            ['label' => $tr('mail_lbl_payload'), 'valeur' => $e($charge)],
            ['label' => $tr('mail_lbl_rating'), 'valeur' => $e($note)],
            ['label' => $tr('mail_lbl_revenue'), 'valeur' => $valRecette],
        ])
        . ($prog ? $prog['html'] : '');
    $html = mailGabarit($lang, $subject, $tr('mail_vol_ok_banner', ['callsign' => $callsign]), $lignes, mailPiedPilote($lang));

    $text = $bonjour . "\n\n" . $intro . "\n\n"
        . $tr('mail_lbl_pilot_text') . " $callsign\n"
        . $tr('mail_lbl_route_text') . " $dep → $arr\n"
        . $tr('mail_lbl_aircraft_text') . " $immat" . ($type !== '' ? " ($type)" : '') . "\n"
        . $tr('mail_lbl_duration_text') . " $duree\n"
        . $tr('mail_lbl_payload_text') . " $charge\n"
        . $tr('mail_lbl_rating_text') . " $note\n"
        . $tr('mail_lbl_revenue_text') . " $recette\n"
        . ($prog ? "\n" . $prog['text'] . "\n" : '')
        . "\n" . $tr('mail_pilote_footer_auto', ['compagnie' => $compagnie]) . "\n"
        . $tr('mail_pilote_settings_hint') . "\n";

    return ['subject' => $subject, 'html' => $html, 'text' => $text];
}

/**
 * Mail « Vol refusé » envoyé au pilote, dans sa langue, avec la raison telle que le site l'a écrite
 * (en français, comme dans la réponse à SimAddon : décision de JF du 07/12/2026).
 * Champs de $d : callsign, prenom, icao_dep, icao_arr, immat, motif.
 */
function mailVolRejetePiloteContenu(array $d, $lang) {
    require_once __DIR__ . '/../lang.php';
    $lang = langue_autorisee($lang) ? $lang : 'fr';
    $tr = function ($k, $p = []) use ($lang) { return t_mail($k, $p, $lang); };
    $e = 'mailEchapper';
    $compagnie = mailCompagnie();
    $prenom = trim((string)($d['prenom'] ?? ''));
    $callsign = (string)($d['callsign'] ?? '');
    $dep = (string)($d['icao_dep'] ?? '');
    $arr = (string)($d['icao_arr'] ?? '');
    $immat = (string)($d['immat'] ?? '');
    $motif = (string)($d['motif'] ?? '');

    $subject = preg_replace('/[\r\n]+/', ' ', $tr('mail_vol_ko_subject', ['compagnie' => $compagnie, 'dep' => $dep, 'arr' => $arr]));
    $bonjour = $prenom !== '' ? $tr('mail_pilote_hello', ['prenom' => $prenom]) : $tr('mail_pilote_hello_anon');
    $intro = $tr('mail_vol_ko_intro');
    $aide = $tr('mail_vol_ko_help');

    $lignes = mailLigneTexte($e($bonjour) . '<br>' . $e($intro))
        . mailLigneTrajet($dep, $arr, $tr('mail_lbl_departure'), $tr('mail_lbl_arrival'), mailTampon($tr('mail_vol_ko_stamp'), '#c0392b'))
        . mailLigneColonnes([
            ['label' => $tr('mail_lbl_pilot'), 'valeur' => $e($callsign)],
            ['label' => $tr('mail_lbl_aircraft'), 'valeur' => $e($immat)],
        ])
        . mailLigneMotif($tr('mail_vol_ko_reason'), $motif)
        . '<tr><td colspan="2" style="padding:0 20px 16px;font-size:13px;color:#555555;">' . $e($aide) . '</td></tr>';
    $html = mailGabarit($lang, $subject, $tr('mail_vol_ko_banner', ['callsign' => $callsign]), $lignes, mailPiedPilote($lang));

    $text = $bonjour . "\n\n" . $intro . "\n\n"
        . $tr('mail_lbl_pilot_text') . " $callsign\n"
        . $tr('mail_lbl_route_text') . " $dep → $arr\n"
        . $tr('mail_lbl_aircraft_text') . " $immat\n\n"
        . $tr('mail_vol_ko_reason_text') . "\n- " . implode("\n- ", array_filter(array_map('trim', explode('|', $motif)), 'strlen')) . "\n\n"
        . $aide . "\n\n"
        . $tr('mail_pilote_footer_auto', ['compagnie' => $compagnie]) . "\n"
        . $tr('mail_pilote_settings_hint') . "\n";

    return ['subject' => $subject, 'html' => $html, 'text' => $text];
}

/**
 * Mail « Vol rejeté » envoyé à l'administrateur (français, comme le mail de réservation), en HTML + texte.
 * Remplace le mail en texte envoyé par PHPMailer direct dans rejeterVolDirect() avant le lot 3.
 * Champs de $d : callsign, immat, icao_dep, icao_arr, mission, note, fuel_dep, fuel_arr, payload,
 * heure_dep, heure_arr, commentaire, motif, source (SimAddon, saisie manuelle), saisi_par (indicatif de la session, saisie manuelle).
 */
function mailVolRejeteAdminContenu(array $d) {
    $e = 'mailEchapper';
    $compagnie = mailCompagnie();
    $callsign = (string)($d['callsign'] ?? '');
    $dep = (string)($d['icao_dep'] ?? '');
    $arr = (string)($d['icao_arr'] ?? '');
    $immat = (string)($d['immat'] ?? '');
    $mission = (string)($d['mission'] ?? '');
    $note = (int)($d['note'] ?? 0) . '/10';
    $fuel = mailNombre($d['fuel_dep'] ?? 0, 0, 'fr') . ' → ' . mailNombre($d['fuel_arr'] ?? 0, 0, 'fr');
    $charge = mailNombre($d['payload'] ?? 0, 0, 'fr') . "\u{00A0}kg";
    $heures = trim((string)($d['heure_dep'] ?? '')) . ' → ' . trim((string)($d['heure_arr'] ?? ''));
    $commentaire = trim((string)($d['commentaire'] ?? ''));
    $motif = (string)($d['motif'] ?? '');
    $source = (string)($d['source'] ?? '');
    $saisiPar = trim((string)($d['saisi_par'] ?? ''));

    $subject = preg_replace('/[\r\n]+/', ' ', "[SimWeb] Vol rejeté : $callsign $dep → $arr");
    $lignes = mailLigneTrajet($dep, $arr, 'DÉPART', 'ARRIVÉE', mailTampon('VOL REJETÉ', '#c0392b'))
        . mailLigneColonnes([
            ['label' => 'PILOTE', 'valeur' => $e($callsign), 'sous' => $saisiPar !== '' && $saisiPar !== $callsign ? "saisi par $saisiPar" : ''],
            ['label' => 'APPAREIL', 'valeur' => $e($immat)],
            ['label' => 'MISSION', 'valeur' => $e($mission)],
            ['label' => 'NOTE', 'valeur' => $e($note)],
        ])
        . mailLigneColonnes([
            ['label' => 'CARBURANT', 'valeur' => $e($fuel)],
            ['label' => 'CHARGE', 'valeur' => $e($charge)],
            ['label' => 'HEURES', 'valeur' => $e($heures)],
        ])
        . mailLigneMotif('Motif du rejet', $motif)
        . ($commentaire !== '' ? mailLigneTexte('<span style="color:#888888;font-size:12px;">COMMENTAIRE</span><br>' . nl2br($e($commentaire))) . '<tr><td colspan="2" style="height:12px;"></td></tr>' : '');
    $pied = 'Message automatique du site ' . $e($compagnie) . ($source !== '' ? ' · ' . $e($source) : '');
    $html = mailGabarit('fr', $subject, 'CARNET DE VOL · VOL REJETÉ', $lignes, $pied);

    $text = "Un vol a été rejeté :\n"
        . "Callsign : $callsign" . ($saisiPar !== '' && $saisiPar !== $callsign ? " (saisi par $saisiPar)" : '') . "\n"
        . "Immatriculation : $immat\n"
        . "Départ : $dep\n"
        . "Arrivée : $arr\n"
        . "Mission : $mission\n"
        . "Note : $note\n"
        . "Carburant : $fuel\n"
        . "Charge : $charge\n"
        . "Heures : $heures\n"
        . ($commentaire !== '' ? "Commentaire : $commentaire\n" : '')
        . "Motif du rejet : $motif\n"
        . ($source !== '' ? "Source : $source\n" : '')
        . "\nCeci est un message automatique du site $compagnie.\n";

    return ['subject' => $subject, 'html' => $html, 'text' => $text];
}
