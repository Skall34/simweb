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
                // AltBody sans balises ni espaces multiples
                $altBody = strip_tags($body);
                $altBody = preg_replace('/\s+/', ' ', $altBody);
                $mail->AltBody = trim($altBody);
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
