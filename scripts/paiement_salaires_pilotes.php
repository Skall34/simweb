<?php

/**
 * Script de paiement mensuel des salaires des pilotes
 *
 * - Calcule le salaire mensuel de chaque pilote selon :
 *   - Heures de vol du mois précédent (taux horaire selon grade)
 *   - Bonus fret : 2€ par kg de payload transporté (champ 'payload' dans CARNET_DE_VOL_GENERAL)
 * - Insère le salaire dans la table SALAIRES
 * - Met à jour le revenu cumulé du pilote (PILOTES.revenus)
 * - Met à jour le paiement des salaires dans BALANCE_COMMERCIALE (champ paiement_salaires)
 * - Envoie un mail au pilote avec le détail (heures, fret, bonus, total)
 * - Envoie un mail récapitulatif à l'administrateur (VA_ADMIN_EMAIL)
 * - Logue chaque étape dans logs/paiement_salaires.log
 */

require_once __DIR__ . '/../includes/config.php';
require_once __DIR__ . '/../includes/db_connect.php';
require_once __DIR__ . '/../includes/mail_utils.php';
require_once __DIR__ . '/../includes/log_func.php';
require_once __DIR__ . '/../includes/fonctions_financieres.php';
require_once __DIR__ . '/../includes/generer_fiche_paie.php';
require_once __DIR__ . '/../includes/cron_garde.php';
require_once __DIR__ . '/../lang.php';

// Définir la langue par défaut pour les scripts (pas de session)
if (!isset($_SESSION['lang'])) {
    $_SESSION['lang'] = VA_DEFAULT_LANGUAGE;
}

// Mode test : si true, les mails aux pilotes sont envoyés à l'admin uniquement
$test_mode = false; // Passe à true pour tester sans envoi aux pilotes

// Date du paiement : 1er jour du mois de versement (le mois courant ; le salaire porte sur le mois précédent).
// C'est la convention de tout l'historique de SALAIRES : l'ancienne formule
// 'first day of this month -1 day' donnait déjà le 1er du mois courant (PHP applique « first day of » en dernier).
// M-04 (27/11) l'avait changée en « 1er du mois payé » : la garde trouvait alors les salaires du mois
// précédent (même date) et sautait tous les pilotes (incident du 01/12/2026).
$date_paiement = date('Y-m-01');

logMsg('[SALAIRE] Début du script de paiement des salaires', __DIR__ . '/logs/paiement_salaires.log');

// M-04 : pas deux exécutions en même temps ; un pilote déjà payé pour la période est sauté (voir plus bas)
cron_prendre_verrou($pdo, 'paiement_salaires', __DIR__ . '/logs/paiement_salaires.log');
$stmtDejaPaye = $pdo->prepare("SELECT COUNT(*) FROM SALAIRES WHERE id_pilote = ? AND date_de_paiement = ?");

$stmtPilotes = $pdo->query("SELECT id, email, grade_id, prenom, nom, callsign, langue FROM PILOTES WHERE actif = 1 AND email IS NOT NULL AND email != ''");
$pilotes = $stmtPilotes->fetchAll(PDO::FETCH_ASSOC);

// Trace du nombre de pilotes et de leur callsign
$nb_pilotes = count($pilotes);
$callsigns = array_map(function($p) { return $p['callsign']; }, $pilotes);
logMsg('[TRACE] Nombre de pilotes trouvés : ' . $nb_pilotes . ' | Callsigns : ' . implode(', ', $callsigns), __DIR__ . '/logs/paiement_salaires.log');

$debut_mois = date('Y-m-01', strtotime('first day of last month'));
$fin_mois = date('Y-m-01');
$recap = [];

foreach ($pilotes as $index => $pilote) {
    logMsg('[TRACE] --- Début traitement pilote ---', __DIR__ . '/logs/paiement_salaires.log');
    echo "<pre>--- Début traitement pilote ---\n";
    logMsg('[TRACE] Pilote : ' . $pilote['callsign'], __DIR__ . '/logs/paiement_salaires.log');
    echo "Pilote : " . htmlspecialchars($pilote['callsign']) . "\n";
    
    try {
        $stmtTaux = $pdo->prepare("SELECT taux_horaire FROM GRADES WHERE id = ?");
        $stmtTaux->execute([$pilote['grade_id']]);
        $taux_horaire = (float)$stmtTaux->fetchColumn();
        logMsg('[TRACE] Taux horaire : ' . $taux_horaire, __DIR__ . '/logs/paiement_salaires.log');
        echo "Taux horaire : $taux_horaire\n";
    } catch (Exception $e) {
        logMsg('[ERREUR] Récupération taux horaire : ' . $e->getMessage(), __DIR__ . '/logs/paiement_salaires.log');
        echo "ERREUR Récupération taux horaire : " . htmlspecialchars($e->getMessage()) . "\n";
        continue;
    }

    try {
        $stmtHeures = $pdo->prepare("SELECT SUM(TIME_TO_SEC(temps_vol)) FROM CARNET_DE_VOL_GENERAL WHERE pilote_id = ? AND annule = 0 AND date_vol >= ? AND date_vol < ?");
        $stmtHeures->execute([$pilote['id'], $debut_mois, $fin_mois]);
        $total_sec = (int)$stmtHeures->fetchColumn();
        $heures_mois = $total_sec / 3600;
        logMsg('[TRACE] Total secondes vol : ' . $total_sec . ' | Heures mois : ' . $heures_mois, __DIR__ . '/logs/paiement_salaires.log');
        echo "Total secondes vol : $total_sec | Heures mois : $heures_mois\n";
    } catch (Exception $e) {
        logMsg('[ERREUR] Calcul heures de vol : ' . $e->getMessage(), __DIR__ . '/logs/paiement_salaires.log');
        echo "ERREUR Calcul heures de vol : " . htmlspecialchars($e->getMessage()) . "\n";
        continue;
    }

    try {
    // Récupère le bonus fret par kg depuis VARIABLES_CONFIG
    $stmtBonus = $pdo->prepare("SELECT valeur FROM VARIABLES_CONFIG WHERE nom = 'bonus_fret_kg'");
    $stmtBonus->execute();
    $bonus_fret_kg = (float)$stmtBonus->fetchColumn();
    $stmtFret = $pdo->prepare("SELECT SUM(payload) FROM CARNET_DE_VOL_GENERAL WHERE pilote_id = ? AND annule = 0 AND date_vol >= ? AND date_vol < ?");
    $stmtFret->execute([$pilote['id'], $debut_mois, $fin_mois]);
    $total_fret_kg = (float)$stmtFret->fetchColumn();
    $bonus_fret = round($total_fret_kg * $bonus_fret_kg, 2); // bonus administrable
    logMsg('[TRACE] Total fret (kg) : ' . $total_fret_kg . ' | Bonus fret : ' . $bonus_fret, __DIR__ . '/logs/paiement_salaires.log');
    echo "Total fret (kg) : $total_fret_kg | Bonus fret : $bonus_fret\n";
    } catch (Exception $e) {
        logMsg('[ERREUR] Calcul fret : ' . $e->getMessage(), __DIR__ . '/logs/paiement_salaires.log');
        echo "ERREUR Calcul fret : " . htmlspecialchars($e->getMessage()) . "\n";
        continue;
    }

    try {
        // Prime de risque : un vol de contrôle post-maintenance effectué sur le mois donne droit à une prime
        $stmtPrime = $pdo->prepare("SELECT valeur FROM VARIABLES_CONFIG WHERE nom = 'prime_controle_vol'");
        $stmtPrime->execute();
        $prime_controle_vol = (float)$stmtPrime->fetchColumn();
        if ($prime_controle_vol <= 0) $prime_controle_vol = 500.00; // valeur par défaut si variable absente
        $stmtCtrl = $pdo->prepare("SELECT COUNT(*) FROM CARNET_DE_VOL_GENERAL c JOIN MISSIONS m ON m.id = c.mission_id WHERE c.pilote_id = ? AND c.annule = 0 AND m.est_controle = 1 AND DATE(c.date_vol) >= ? AND DATE(c.date_vol) < ?");
        $stmtCtrl->execute([$pilote['id'], $debut_mois, $fin_mois]);
        $nb_controles = (int)$stmtCtrl->fetchColumn();
        $prime_risque = round($nb_controles * $prime_controle_vol, 2);
        logMsg('[TRACE] Vols de controle : ' . $nb_controles . ' | Prime de risque : ' . $prime_risque, __DIR__ . '/logs/paiement_salaires.log');
        echo "Vols de controle : $nb_controles | Prime de risque : $prime_risque\n";
    } catch (Exception $e) {
        logMsg('[ERREUR] Calcul prime de risque : ' . $e->getMessage(), __DIR__ . '/logs/paiement_salaires.log');
        echo "ERREUR Calcul prime de risque : " . htmlspecialchars($e->getMessage()) . "\n";
        $nb_controles = 0;
        $prime_risque = 0;
    }

    $montant = round($heures_mois * $taux_horaire + $bonus_fret + $prime_risque, 2);
    logMsg('[TRACE] Montant calculé : ' . $montant, __DIR__ . '/logs/paiement_salaires.log');
    echo "Montant calculé : $montant\n";

    // Ignorer les pilotes sans aucune rémunération sur la période (heures, fret ou prime de risque)
    if (($heures_mois <= 0 || (($total_sec === null || $total_sec == 0) && ($total_fret_kg === null || $total_fret_kg == 0))) && $prime_risque <= 0) {
        logMsg('[INFO] Aucune heure de vol pour ce pilote sur la période, traitement ignoré.', __DIR__ . '/logs/paiement_salaires.log');
        echo "Aucune heure de vol pour ce pilote sur la période, traitement ignoré.\n--- Fin traitement pilote ---\n\n";
        continue;
    }

    // M-04 : salaire de cette période déjà versé (script relancé) -> rien à refaire, ni mail
    $stmtDejaPaye->execute([$pilote['id'], $date_paiement]);
    if ((int)$stmtDejaPaye->fetchColumn() > 0) {
        logMsg('[INFO] Salaire déjà versé pour la période ' . $date_paiement . ' : pilote ignoré.', __DIR__ . '/logs/paiement_salaires.log');
        echo "Salaire déjà versé pour cette période : ignoré.\n--- Fin traitement pilote ---\n\n";
        continue;
    }

    try {
        $stmtSalaire = $pdo->prepare("INSERT INTO SALAIRES (id_pilote, date_de_paiement, montant) VALUES (?, ?, ?)");
        $stmtSalaire->execute([$pilote['id'], $date_paiement, $montant]);
        logMsg('[TRACE] Insertion salaire OK', __DIR__ . '/logs/paiement_salaires.log');
        echo "Insertion salaire OK\n";
    } catch (Exception $e) {
        logMsg('[ERREUR] Insertion salaire : ' . $e->getMessage(), __DIR__ . '/logs/paiement_salaires.log');
        echo "ERREUR Insertion salaire : " . htmlspecialchars($e->getMessage()) . "\n";
        continue;
    }

    try {
        $stmtUpdate = $pdo->prepare("UPDATE PILOTES SET revenus = revenus + ? WHERE id = ?");
        $stmtUpdate->execute([$montant, $pilote['id']]);
        logMsg('[TRACE] Update revenus pilote OK', __DIR__ . '/logs/paiement_salaires.log');
        echo "Update revenus pilote OK\n";
    } catch (Exception $e) {
        logMsg('[ERREUR] Update revenus pilote : ' . $e->getMessage(), __DIR__ . '/logs/paiement_salaires.log');
        echo "ERREUR Update revenus pilote : " . htmlspecialchars($e->getMessage()) . "\n";
        continue;
    }

    $log_msg = "[TRACE] Salaire: " . $pilote['callsign'] . " (" . $pilote['prenom'] . " " . $pilote['nom'] . ") - Heures: " . number_format($heures_mois, 2) . " - Fret: " . number_format($total_fret_kg, 2) . "kg - Bonus fret: " . number_format($bonus_fret, 2) . chr(128) . " - Montant: " . number_format($montant, 2) . chr(128);
    logMsg($log_msg, __DIR__ . '/logs/paiement_salaires.log');
    
    // Générer la fiche de paie PDF
    $periode = date('m/Y', strtotime('first day of last month'));
    $pdfData = [
        'company_name' => defined('VA_NAME') ? VA_NAME : 'Virtual Airline',
        'company_address' => defined('VA_ADDRESS') ? VA_ADDRESS : '',
        'siret' => defined('VA_SIRET') ? VA_SIRET : '123 456 789 00012',
        'prenom' => $pilote['prenom'],
        'nom' => $pilote['nom'],
        'callsign' => $pilote['callsign'],
        'pilote_id' => $pilote['id'],
        'periode' => $periode,
        'heures' => $heures_mois,
        'taux_horaire' => $taux_horaire,
        'bonus_fret' => $bonus_fret,
        'fret_kg' => $total_fret_kg,
        'prime_risque' => $prime_risque,
        'nb_controles' => $nb_controles,
        'date_paiement' => date('d/m/Y', strtotime($date_paiement))
    ];
    
    try {
        $pdfPath = genererFichePaiePDF($pdfData);
        logMsg('[TRACE] Fiche de paie PDF générée : ' . $pdfPath, __DIR__ . '/logs/paiement_salaires.log');
        echo "Fiche de paie PDF générée : $pdfPath\n";
    } catch (Exception $e) {
        logMsg('[ERREUR] Génération PDF fiche de paie : ' . $e->getMessage(), __DIR__ . '/logs/paiement_salaires.log');
        echo "ERREUR Génération PDF fiche de paie : " . htmlspecialchars($e->getMessage()) . "\n";
        $pdfPath = null;
    }
    
    // Log utile : mail envoyé ou erreur
    $to = $test_mode ? VA_ADMIN_EMAIL : $pilote['email'];
    // Mail en HTML dans la langue du pilote (lot 4 des mails, 08/12/2026), version texte jointe
    // Une erreur dans la mise en page du mail ne doit jamais arrêter la boucle (salaire déjà versé) : repli en texte simple
    try {
    $contenuSalaire = mailSalaireContenu([
        'callsign' => $pilote['callsign'],
        'prenom' => $pilote['prenom'],
        'mois_ts' => strtotime($debut_mois),
        'date_paiement' => $date_paiement,
        'heures' => $heures_mois,
        'taux_horaire' => $taux_horaire ?? 0,
        'bonus_fret' => $bonus_fret,
        'fret_kg' => $total_fret_kg,
        'prime_risque' => $prime_risque,
        'nb_controles' => $nb_controles,
        'montant' => $montant,
        'pdf' => ($pdfPath && file_exists($pdfPath)),
    ], $pilote['langue'] ?? 'fr');
    } catch (\Throwable $e) {
        logMsg('[ERREUR] Mise en page du mail de salaire (' . $pilote['callsign'] . ') : ' . $e->getMessage() . ' ; envoi en texte simple', __DIR__ . '/logs/paiement_salaires.log');
        $texteSalaire = 'Salaire versé : ' . number_format((float)$montant, 2, ',', ' ') . ' €';
        $contenuSalaire = ['subject' => 'Votre salaire', 'html' => $texteSalaire, 'text' => $texteSalaire];
    }
    $subject = $contenuSalaire['subject'];
    $message = $contenuSalaire['html'];

    try {
        if ($index === count($pilotes) - 1) {
            sleep(5);
        }
        // Préparer les options avec la pièce jointe
        $mailOptions = ['altBody' => $contenuSalaire['text']];
        if ($pdfPath && file_exists($pdfPath)) {
            $mailOptions['attachments'] = [
                [
                    'path' => $pdfPath,
                    'name' => 'fiche_paie_' . $pilote['callsign'] . '_' . str_replace('/', '-', $periode) . '.pdf'
                ]
            ];
        }
        
        $mailResult = sendSummaryMail($subject, $message, $to, 10, $mailOptions);
        if ($mailResult === true || $mailResult === null || (is_array($mailResult) && !empty($mailResult['success']))) {
            logMsg("[TRACE] Mail de salaire envoye a $to avec fiche de paie", __DIR__ . '/logs/paiement_salaires.log');
        } else {
            $errMsg = is_array($mailResult) ? (isset($mailResult['error']) ? $mailResult['error'] : json_encode($mailResult, JSON_UNESCAPED_UNICODE)) : (string)$mailResult;
            logMsg("[ERREUR] Envoi mail salaire à $to : $errMsg", __DIR__ . '/logs/paiement_salaires.log');
        }
        
        sleep(1);
    } catch (Exception $e) {
        logMsg('[ERREUR] Envoi mail salaire : ' . $e->getMessage(), __DIR__ . '/logs/paiement_salaires.log');
    } finally {
        // Toujours supprimer le fichier PDF temporaire, même en cas d'erreur
        if ($pdfPath && file_exists($pdfPath)) {
            @unlink($pdfPath);
            logMsg('[TRACE] PDF temporaire supprimé : ' . $pdfPath, __DIR__ . '/logs/paiement_salaires.log');
        }
    }
    // Log utile : fin traitement pilote
    $recap[] = date('Y-m-d H:i:s') . ' | ' . $pilote['callsign'] . ' (' . $pilote['prenom'] . ' ' . $pilote['nom'] . ') - Heures: ' . number_format($heures_mois, 2) . ' - Fret: ' . number_format($total_fret_kg, 2) . 'kg - Bonus fret: ' . number_format($bonus_fret, 2) . '€ - Prime risque: ' . number_format($prime_risque, 2) . '€ - Montant: ' . number_format($montant, 2) . "€\n";
    // On cumule le montant total des salaires versés
    if (!isset($total_salaires)) $total_salaires = 0;
    $total_salaires += $montant;
    logMsg('[TRACE] Fin traitement pilote : ' . $pilote['callsign'], __DIR__ . '/logs/paiement_salaires.log');
}

// Après la boucle, enregistrer la dépense globale dans finances_depenses si au moins un salaire a été versé
if (!empty($recap) && isset($total_salaires) && $total_salaires > 0) {
    try {
        $nb_pilotes_payes = count($recap);
        $commentaire = "Paiement mensuel des salaires pour $nb_pilotes_payes pilotes";
        mettreAJourDepenses($total_salaires, null, '', 'SYSTEM', 'salaire', $commentaire);
        logMsg("[TRACE] Dépense globale enregistrée dans finances_depenses : $total_salaires € pour $nb_pilotes_payes pilotes", __DIR__ . '/logs/paiement_salaires.log');
        echo "Dépense globale enregistrée dans finances_depenses : $total_salaires € pour $nb_pilotes_payes pilotes\n";
    } catch (Exception $e) {
        logMsg('[ERREUR] Paiement global finances_depenses : ' . $e->getMessage(), __DIR__ . '/logs/paiement_salaires.log');
        echo "ERREUR Paiement global finances_depenses : " . htmlspecialchars($e->getMessage()) . "\n";
    }
}
logMsg('[SALAIRE] Fin du script de paiement des salaires', __DIR__ . '/logs/paiement_salaires.log');
echo "Paiement des salaires terminé.";
// sendSummaryMail renvoie true, un tableau ['success' => true, ...] (envoi réussi après réessai),
// un tableau ['success' => false, 'error' => ...] ou un texte d'erreur.
function salaire_mail_ok($r) { return $r === true || $r === null || (is_array($r) && !empty($r['success'])); }
function salaire_mail_erreur($r) { return is_array($r) ? ($r['error'] ?? json_encode($r, JSON_UNESCAPED_UNICODE)) : (string)$r; }

// Envoi du mail recapitulatif a l'administrateur
if (!empty($recap)) {
    $subject = t('script_salary_recap_subject');
    $maxLines = 50;
    $recap_limited = array_slice($recap, 0, $maxLines);
    $total_salaires_str = isset($total_salaires) ? number_format($total_salaires, 2, ',', ' ') : '0.00';
    $body = t('script_salary_recap_greeting') . "\n\n";
    $body .= t('script_salary_recap_intro', ['max' => $maxLines]) . "\n" . implode("", $recap_limited) . "\n\n";
    $body .= t('script_salary_recap_total', ['total' => $total_salaires_str . " €"]) . "\n\n";
    $body .= t('script_salary_recap_signature');
    $mailResult = sendSummaryMail($subject, $body, VA_ADMIN_EMAIL, 10, ['habillage' => 'CRON · SALAIRES']);
    if (salaire_mail_ok($mailResult)) {
        logMsg("[TRACE] Mail recapitulatif des salaires envoye a " . VA_ADMIN_EMAIL, __DIR__ . '/logs/paiement_salaires.log');
    } else {
        logMsg("[ERREUR] Envoi mail recapitulatif des salaires a " . VA_ADMIN_EMAIL . " : " . salaire_mail_erreur($mailResult), __DIR__ . '/logs/paiement_salaires.log');
    }
} else {
    $subject = t('script_salary_recap_subject');
    $body = t('script_salary_recap_greeting') . "\n\n";
    $body .= t('script_salary_recap_none') . "\n\n";
    $body .= t('script_salary_recap_signature');
    $mailResult = sendSummaryMail($subject, $body, VA_ADMIN_EMAIL, 10, ['habillage' => 'CRON · SALAIRES']);
    if (salaire_mail_ok($mailResult)) {
        logMsg("[TRACE] Mail recapitulatif (aucun salaire) envoye a " . VA_ADMIN_EMAIL, __DIR__ . '/logs/paiement_salaires.log');
    } else {
        logMsg("[ERREUR] Envoi mail recapitulatif (aucun salaire) a " . VA_ADMIN_EMAIL . " : " . salaire_mail_erreur($mailResult), __DIR__ . '/logs/paiement_salaires.log');
    }
}
