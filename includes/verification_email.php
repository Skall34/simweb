<?php
/*
-------------------------------------------------------------
 Script : verification_email.php
 Emplacement : includes/

 Description :
 Validation du compte par retour de mail (G-17, 22/12/2026).
 Un pilote qui s'inscrit est créé avec PILOTES.actif = 0 : tout ce qui filtre sur actif = 1
 (connexion, liste des pilotes, salaires...) l'ignore. Un lien envoyé par mail le passe à actif = 1.
 Le jeton n'est jamais stocké : seulement son empreinte SHA-256 (table verifications_email,
 migration 016), une ligne par compte non confirmé.

 Contient aussi le jeton signé du formulaire d'inscription (piège à robots : un formulaire
 envoyé sans jeton, ou moins de 3 secondes après son affichage, est refusé).

 Utilisation :
 - register.php, pages/verifier_email.php, pages/renvoyer_verification.php, login.php,
   admin/admin_gestion_pilotes.php.
-------------------------------------------------------------
*/
require_once __DIR__ . '/log_func.php';

const VERIF_VALIDITE_HEURES = 48;      // durée de vie du lien
const VERIF_PURGE_JOURS = 5;           // un compte non confirmé est supprimé 5 jours après l'expiration du lien (7 jours en tout)
const VERIF_DELAI_RENVOI_SECONDES = 120; // pas deux mails de confirmation pour le même compte à moins de 2 minutes
const INSCRIPTION_DELAI_MIN = 3;       // secondes entre l'affichage du formulaire et son envoi
const INSCRIPTION_AGE_MAX = 43200;     // un formulaire affiché depuis plus de 12 h est refusé

/** Empreinte stockée d'un jeton. */
function verif_hash_jeton($jeton) {
    return hash('sha256', (string)$jeton);
}

/**
 * Crée (ou remplace) le jeton du compte, valable VERIF_VALIDITE_HEURES. Retourne le jeton en clair, à mettre dans le mail.
 * Date d'expiration calculée par la base (comme rate_limit.php) : comparée à NOW() de la base, sans dépendre du fuseau de PHP.
 */
function verif_creer_jeton(PDO $pdo, $piloteId) {
    $jeton = bin2hex(random_bytes(32));
    // Une seule instruction : deux demandes en même temps (double clic) ne font plus échouer la seconde sur la clé unique
    $pdo->prepare('REPLACE INTO verifications_email (pilote_id, token_hash, expires_at) VALUES (?, ?, DATE_ADD(NOW(), INTERVAL ' . (int)VERIF_VALIDITE_HEURES . ' HOUR))')
        ->execute([(int)$piloteId, verif_hash_jeton($jeton)]);
    return $jeton;
}

/** Vrai si ce compte attend sa confirmation (un jeton existe, périmé ou non). */
function verif_en_attente(PDO $pdo, $piloteId) {
    $st = $pdo->prepare('SELECT 1 FROM verifications_email v JOIN PILOTES p ON p.id = v.pilote_id WHERE v.pilote_id = ? AND p.actif = 0');
    $st->execute([(int)$piloteId]);
    return (bool)$st->fetchColumn();
}

/** Compte en attente et lien encore valable pour ce jeton : ['pilote_id','callsign'] ou null. Ne modifie rien. */
function verif_chercher_jeton(PDO $pdo, $jeton) {
    if (!is_string($jeton) || !preg_match('/^[0-9a-f]{64}$/', $jeton)) {
        return null;
    }
    $st = $pdo->prepare('SELECT v.pilote_id, p.callsign FROM verifications_email v JOIN PILOTES p ON p.id = v.pilote_id
                         WHERE v.token_hash = ? AND v.expires_at > NOW() AND p.actif = 0');
    $st->execute([verif_hash_jeton($jeton)]);
    $row = $st->fetch(PDO::FETCH_ASSOC);
    return $row ?: null;
}

/**
 * Confirme le compte : actif = 1 et jeton supprimé, dans une transaction (un second clic, ou deux clics en même temps,
 * ne confirme qu'une fois). Retourne le pilote (callsign, prenom, nom, email, langue) ou null si le lien n'est pas valable.
 */
function verif_confirmer(PDO $pdo, $jeton) {
    if (!is_string($jeton) || !preg_match('/^[0-9a-f]{64}$/', $jeton)) {
        return null;
    }
    $pdo->beginTransaction();
    try {
        $st = $pdo->prepare('SELECT v.id AS verif_id, p.id, p.callsign, p.prenom, p.nom, p.email, p.langue
                             FROM verifications_email v JOIN PILOTES p ON p.id = v.pilote_id
                             WHERE v.token_hash = ? AND v.expires_at > NOW() AND p.actif = 0 FOR UPDATE');
        $st->execute([verif_hash_jeton($jeton)]);
        $p = $st->fetch(PDO::FETCH_ASSOC);
        if (!$p) {
            $pdo->rollBack();
            return null;
        }
        $del = $pdo->prepare('DELETE FROM verifications_email WHERE id = ?');
        $del->execute([(int)$p['verif_id']]);
        if ($del->rowCount() !== 1) {
            $pdo->rollBack();
            return null;
        }
        $pdo->prepare('UPDATE PILOTES SET actif = 1 WHERE id = ?')->execute([(int)$p['id']]);
        $pdo->commit();
    } catch (\Throwable $e) {
        if ($pdo->inTransaction()) {
            $pdo->rollBack();
        }
        throw $e;
    }
    unset($p['verif_id']);
    return $p;
}

/**
 * Valide le compte à la main (admin) : actif = 1 et jeton supprimé. Faux si le compte n'attendait pas sa confirmation.
 */
function verif_valider_manuellement(PDO $pdo, $piloteId) {
    if (!verif_en_attente($pdo, $piloteId)) {
        return false;
    }
    $pdo->beginTransaction();
    try {
        $pdo->prepare('DELETE FROM verifications_email WHERE pilote_id = ?')->execute([(int)$piloteId]);
        $pdo->prepare('UPDATE PILOTES SET actif = 1 WHERE id = ?')->execute([(int)$piloteId]);
        $pdo->commit();
    } catch (\Throwable $e) {
        if ($pdo->inTransaction()) {
            $pdo->rollBack();
        }
        throw $e;
    }
    return true;
}

/**
 * Supprime des comptes jamais confirmés (ni vol, ni salaire, ni réservation, pas administrateur) :
 *  - ceux dont le lien a expiré depuis VERIF_PURGE_JOURS jours (nettoyage de fond, à chaque inscription et renvoi) ;
 *  - si $email est donné : celui de cette adresse, seulement si son lien a expiré (la même personne se réinscrit).
 *    Un lien encore valable n'est JAMAIS repris : sinon un tiers qui connaît l'adresse supprimerait le compte en attente
 *    d'un autre (revue sécurité du 22/12/2026). L'indicatif d'un compte en attente reste retenu jusqu'à la purge.
 * Supprime aussi les lignes de jeton restées sur un compte devenu actif (validé à la main en SQL).
 * Un compte à la fois : une clé étrangère qui en bloque un n'empêche pas les autres. Retourne le nombre de comptes supprimés.
 */
function verif_nettoyer(PDO $pdo, $email = null) {
    $total = 0;
    $log = __DIR__ . '/../scripts/logs/inscriptions.log';
    try {
        $pdo->exec('DELETE v FROM verifications_email v JOIN PILOTES p ON p.id = v.pilote_id WHERE p.actif = 1');
        $conditions = ['v.expires_at < DATE_SUB(NOW(), INTERVAL ' . (int)VERIF_PURGE_JOURS . ' DAY)'];
        $params = [];
        if ($email !== null && $email !== '') {
            $conditions[] = '(p.email = ? AND v.expires_at <= NOW())';
            $params[] = $email;
        }
        $st = $pdo->prepare('SELECT p.id FROM PILOTES p JOIN verifications_email v ON v.pilote_id = p.id
                WHERE p.actif = 0 AND p.admin = 0 AND (' . implode(' OR ', $conditions) . ')
                AND NOT EXISTS (SELECT 1 FROM CARNET_DE_VOL_GENERAL c WHERE c.pilote_id = p.id)
                AND NOT EXISTS (SELECT 1 FROM SALAIRES s WHERE s.id_pilote = p.id)
                AND NOT EXISTS (SELECT 1 FROM RESERVATIONS r WHERE r.pilote_id = p.id)');
        $st->execute($params);
        $ids = $st->fetchAll(PDO::FETCH_COLUMN);
    } catch (\Throwable $e) {
        logMsg('Nettoyage des comptes non confirmes impossible : ' . $e->getMessage(), $log);
        return 0;
    }
    $del = $pdo->prepare('DELETE FROM PILOTES WHERE id = ? AND actif = 0 AND admin = 0');
    foreach ($ids as $id) {
        try {
            $del->execute([(int)$id]);
            $total += $del->rowCount();
        } catch (\Throwable $e) {
            logMsg("Nettoyage des comptes non confirmes impossible (pilote $id) : " . $e->getMessage(), $log);
        }
    }
    return $total;
}

/** Secondes à attendre avant un nouveau mail de confirmation pour ce compte (0 = tout de suite). */
function verif_attente_renvoi(PDO $pdo, $piloteId) {
    $st = $pdo->prepare('SELECT GREATEST(0, ' . (int)VERIF_DELAI_RENVOI_SECONDES . ' - (' . (int)VERIF_VALIDITE_HEURES . ' * 3600 - TIMESTAMPDIFF(SECOND, NOW(), expires_at))) FROM verifications_email WHERE pilote_id = ?');
    $st->execute([(int)$piloteId]);
    $v = $st->fetchColumn();
    return $v === false ? 0 : (int)$v;
}

/**
 * Envoie le mail de confirmation (dans la langue du pilote).
 * $rapide = vrai (défaut) : appel que le visiteur attend (inscription, admin) : 2 essais, 6 s d'attente de chaque réponse du serveur
 * (délai SMTP borné), une quinzaine de secondes au pire avec un serveur muet. Faux : appel après la réponse (renvoi), réessais habituels.
 * $pilote : callsign, prenom, email, langue. Retourne vrai si le serveur de mail a accepté le message ; l'erreur va au log.
 */
function verif_envoyer_mail($jeton, array $pilote, $logFichier = null, $rapide = true) {
    require_once __DIR__ . '/mail_utils.php';
    $logFichier = $logFichier ?? (__DIR__ . '/../scripts/logs/inscriptions.log');
    $callsign = (string)($pilote['callsign'] ?? '');
    try {
        $lien = mailUrlSite('pages/verifier_email.php?token=' . $jeton);
        $c = mailVerificationContenu($lien, $pilote['langue'] ?? 'fr', $pilote['prenom'] ?? '', $callsign);
        $options = ['altBody' => $c['text']];
        if ($rapide) {
            $options += ['smtpTimeout' => 6, 'maxTotalWaitSeconds' => 5];
        }
        $r = sendSummaryMail($c['subject'], $c['html'], $pilote['email'], $rapide ? 2 : 3, $options);
        if ($r === true || (is_array($r) && !empty($r['success']))) {
            logMsg("SUCCESS: Mail de confirmation envoye - callsign: $callsign", $logFichier);
            return true;
        }
        logMsg("ERREUR: Echec envoi mail de confirmation - callsign: $callsign : " . (is_array($r) ? ($r['error'] ?? '') : (string)$r), $logFichier);
    } catch (\Throwable $e) {
        logMsg("EXCEPTION: mail de confirmation - callsign: $callsign : " . $e->getMessage(), $logFichier);
    }
    return false;
}

/**
 * Mails de l'inscription, une fois l'adresse confirmée (avant : à l'inscription) : alerte à l'admin, puis bienvenue au pilote.
 * À appeler après terminerReponse() : le visiteur n'attend pas le serveur de mail.
 * $mi : callsign, prenom, nom, email, langue.
 */
function verif_mails_apres_confirmation(PDO $pdo, array $mi) {
    require_once __DIR__ . '/mail_utils.php';
    $logInscr = __DIR__ . '/../scripts/logs/inscriptions.log';
    try {
        $corpsAdmin = "Un nouveau pilote vient de s'inscrire :\n"
            . "Callsign : {$mi['callsign']}\n"
            . "Nom : {$mi['prenom']} {$mi['nom']}\n"
            . "Email : {$mi['email']}\n"
            . "Langue : {$mi['langue']}\n";
        $rA = sendSummaryMail('Nouvelle inscription pilote', $corpsAdmin, null, 3, ['habillage' => 'NOUVEAU PILOTE', 'maxTotalWaitSeconds' => 30]);
        if ($rA === true || (is_array($rA) && !empty($rA['success']))) {
            logMsg("SUCCESS: Mail admin envoye (inscription) - callsign: {$mi['callsign']}", $logInscr);
        } else {
            logMsg("ERREUR: Echec envoi mail admin (inscription) - callsign: {$mi['callsign']} : " . (is_array($rA) ? ($rA['error'] ?? '') : (string)$rA), $logInscr);
        }
    } catch (\Throwable $e) {
        logMsg("EXCEPTION: mail admin (inscription) - callsign: {$mi['callsign']} : " . $e->getMessage(), $logInscr);
    }
    try {
        if (!filter_var($mi['email'], FILTER_VALIDATE_EMAIL)) {
            logMsg("Mail de bienvenue non envoye (adresse invalide) - callsign: {$mi['callsign']}", $logInscr);
        } else {
            $cb = mailBienvenueContenu([
                'callsign' => $mi['callsign'],
                'prenom' => $mi['prenom'],
                'lien_simaddon' => mailLienSimAddon($pdo),
            ], $mi['langue']);
            logMsg("Envoi mail de bienvenue - callsign: {$mi['callsign']} - langue: {$mi['langue']}", $logInscr);
            $rB = sendSummaryMail($cb['subject'], $cb['html'], $mi['email'], 3, ['altBody' => $cb['text'], 'maxTotalWaitSeconds' => 30]);
            if ($rB === true || (is_array($rB) && !empty($rB['success']))) {
                logMsg("SUCCESS: Mail de bienvenue envoye - callsign: {$mi['callsign']} - langue: {$mi['langue']}", $logInscr);
            } else {
                logMsg("ERREUR: Echec envoi mail de bienvenue - callsign: {$mi['callsign']} : " . (is_array($rB) ? ($rB['error'] ?? '') : (string)$rB), $logInscr);
            }
        }
    } catch (\Throwable $e) {
        logMsg("EXCEPTION: mail de bienvenue - callsign: {$mi['callsign']} : " . $e->getMessage(), $logInscr);
    }
}

// ---------------------------------------------------------------------------------------------
// Jeton signé du formulaire d'inscription (piège à robots)
// ---------------------------------------------------------------------------------------------

/** Clé de signature : dérivée des identifiants de la base (secret du serveur, jamais affiché). */
function inscription_cle_signature() {
    return hash('sha256', 'inscription|' . (defined('DB_PASS') ? DB_PASS : '') . '|' . (defined('DB_NAME') ? DB_NAME : ''));
}

/** Jeton à mettre dans le formulaire : « heure.signature ». */
function inscription_jeton_creer($maintenant = null) {
    $t = (int)($maintenant ?? time());
    return $t . '.' . hash_hmac('sha256', (string)$t, inscription_cle_signature());
}

/**
 * Contrôle le jeton reçu. Retourne 'ok', 'trop_vite' (moins de $delaiMin secondes), 'expire' (plus de $ageMax secondes)
 * ou 'invalide' (absent, altéré, de la forme attendue ou non).
 */
function inscription_jeton_controler($jeton, $maintenant = null, $delaiMin = INSCRIPTION_DELAI_MIN, $ageMax = INSCRIPTION_AGE_MAX) {
    if (!is_string($jeton) || !preg_match('/^(\d{1,12})\.([0-9a-f]{64})$/', $jeton, $m)) {
        return 'invalide';
    }
    if (!hash_equals(hash_hmac('sha256', $m[1], inscription_cle_signature()), $m[2])) {
        return 'invalide';
    }
    $age = (int)($maintenant ?? time()) - (int)$m[1];
    if ($age < 0 || $age < $delaiMin) {
        return 'trop_vite';
    }
    return $age > $ageMax ? 'expire' : 'ok';
}
