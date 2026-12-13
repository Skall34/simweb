<?php
/*
-------------------------------------------------------------
 Script : maintenance.php
 Emplacement : scripts/

 Description :
 Ce script gère la maintenance automatique des appareils de la flotte.
 Il traite l'usure normale, la sortie de maintenance, et la maintenance après crash (3 jours).
 Chaque entrée en maintenance génère un coût financier :
 - Usure normale : cout_maintenance du type d'appareil (FLEET_TYPE)
 - Crash : cout_maintenance × multiplicateur_crash (VARIABLES_CONFIG) × 10 % (l'assurance paie 90 %)
 Le coût est enregistré dans finances_depenses et impacte la balance commerciale.
 Les opérations et erreurs sont loguées dans scripts/logs/maintenance.log via logMsg().

 Notification :
 Un mail récapitulatif automatique est envoyé à l'administrateur à la fin du script pour indiquer le succès du traitement.

 Fonctionnement :
 1. Sélectionne tous les appareils actifs dans FLOTTE (avec jointure FLEET_TYPE).
 2. Récupère le multiplicateur crash depuis VARIABLES_CONFIG.
 3. Pour chaque appareil :
    - Si usure < 10% et statut normal, passage en maintenance + coût maintenance.
    - Si en maintenance, sortie ou réinitialisation selon compteur : en attente de vol de
      contrôle (controle_a_faire=1), sauf les hélicoptères, remis en service (etat=100).
    - Si crash, passage en maintenance crash (3 jours) + coût maintenance × multiplicateur.
 4. Logue chaque étape et erreur dans le fichier log.
 5. Envoie un mail récapitulatif automatique à la fin du script.

 Utilisation :
 - À lancer régulièrement pour automatiser la gestion de la maintenance.
 - Vérifier le log en cas d'anomalie ou d'échec d'opération.

 Auteur :
 - Automatisé avec GitHub Copilot
-------------------------------------------------------------
*/
// Active l'envoi du mail récapitulatif (désactivable via SIMWEB_MAIL_SUMMARY=0, ex. en environnement de test)
$mailSummaryEnabled = getenv('SIMWEB_MAIL_SUMMARY') !== '0';
require_once __DIR__ . '/../includes/db_connect.php';
require_once __DIR__ . '/../includes/log_func.php';
require_once __DIR__ . '/../includes/mail_utils.php';
require_once __DIR__ . '/../includes/fonctions_financieres.php';
require_once __DIR__ . '/../includes/fonctions_maintenance.php';
require_once __DIR__ . '/../includes/fonctions_controle_vol.php';
require_once __DIR__ . '/../lang.php';
require_once __DIR__ . '/../includes/config.php';
if (!isset($_SESSION['lang'])) $_SESSION['lang'] = VA_DEFAULT_LANGUAGE;

$logFile = __DIR__ . '/logs/maintenance.log';

date_default_timezone_set('Europe/Paris');

try {
    logMsg("--- Début maintenance ---", $logFile);

    // Récupérer le multiplicateur crash depuis VARIABLES_CONFIG
    $multiplicateur_crash = 3; // valeur par défaut
    $stmtMult = $pdo->prepare("SELECT valeur FROM VARIABLES_CONFIG WHERE nom = 'multiplicateur_crash'");
    if ($stmtMult->execute()) {
        $valMult = $stmtMult->fetchColumn();
        if ($valMult !== false && is_numeric($valMult)) {
            $multiplicateur_crash = intval($valMult);
        }
    }
    logMsg("Multiplicateur crash : ×$multiplicateur_crash", $logFile);

    // Récupérer tous les avions avec le coût de maintenance du type
    $stmt = $pdo->query("
        SELECT f.id, f.immat, f.status, f.etat, f.compteur_immo, f.nb_maintenance, f.controle_a_faire,
               ft.cout_maintenance, ft.fleet_type AS type_nom, ft.type AS categorie
        FROM FLOTTE f
        LEFT JOIN FLEET_TYPE ft ON f.fleet_type = ft.id
        WHERE f.actif = 1
    ");
    $flottes = $stmt->fetchAll(PDO::FETCH_ASSOC);
    $count_entree = 0;
    $count_sortie = 0;
    $entree_immat = [];
    $sortie_immat = [];
    $cout_total = 0;
    $details_couts = [];

    foreach ($flottes as $avion) {
        $id = $avion['id'];
        $immat = $avion['immat'];
        $status = (int)$avion['status'];
        $etat = (float)$avion['etat'];
        $compteur_immo = (int)$avion['compteur_immo'];
        $nb_maintenance = (int)$avion['nb_maintenance'];
        $controle_a_faire = (int)($avion['controle_a_faire'] ?? 0);
        $cout_maintenance = floatval($avion['cout_maintenance'] ?? 0);
        $type_nom = $avion['type_nom'] ?? '';
        // Hélicoptère : pas de vol de contrôle, remis en service à la sortie de maintenance
        $sansControle = categorieSansVolControle((string)($avion['categorie'] ?? ''));
        $sqlSortieSansControle = "UPDATE FLOTTE SET status = 0, etat = 100, compteur_immo = 0, controle_a_faire = 0 WHERE id = :id";

        if ($immat !== '') {
            logMsg("Avion $immat ($type_nom) : état=$etat / statut=$status / compteur_immo=$compteur_immo / coût_maint=$cout_maintenance", $logFile);

            // Un appareil en attente de vol de contrôle (controle_a_faire=1) ne repasse pas
            // en maintenance par usure : il attend son vol de contrôle.
            if ($status === 0 && $etat < 10 && $controle_a_faire === 0) {
                // Entrée en maintenance usure normale
                logMsg("L'avion $immat passe en maintenance (usure normale)", $logFile);
                $sql = "UPDATE FLOTTE SET status = 1, etat = 0, compteur_immo = 1, nb_maintenance = (nb_maintenance + 1) WHERE id = :id";
                $stmtUp = $pdo->prepare($sql);
                $stmtUp->execute(['id' => $id]);
                $count_entree++;
                $entree_immat[] = $immat;

                // Coût financier maintenance usure
                if ($cout_maintenance > 0) {
                    $commentaire = "Maintenance usure — $immat ($type_nom)";
                    mettreAJourDepenses($cout_maintenance, $id, $immat, 'SYSTEM', 'maintenance', $commentaire);
                    $cout_total += $cout_maintenance;
                    $details_couts[] = "$immat : " . number_format($cout_maintenance, 2, ',', ' ') . " € (usure)";
                    logMsg("Coût maintenance enregistré : $cout_maintenance € pour $immat (usure)", $logFile);
                    // Log dans MAINTENANCES_LOG
                    logMaintenance($pdo, $id, 'usure', (int)$etat, 0, $cout_maintenance, $commentaire, $logFile);
                }

            } elseif ($status === 1) {
                if ($compteur_immo === 1) {
                    logMsg("L'avion $immat sort de maintenance après 1 jour (usure)", $logFile);
                    // L'appareil passe à status=0 (sélectionnable dans l'ACARS) mais reste bloqué
                    // aux missions normales via controle_a_faire=1, etat=0 jusqu'au vol de contrôle :
                    // etat=100 ne sera remis qu'à la validation de ce vol (marquerControleEffectue)
                    $sql = $sansControle ? $sqlSortieSansControle : "UPDATE FLOTTE SET status = 0, compteur_immo = 0, controle_a_faire = 1 WHERE id = :id";
                    $stmtUp = $pdo->prepare($sql);
                    $stmtUp->execute(['id' => $id]);
                    $count_sortie++;
                    $sortie_immat[] = $immat;
                    // Log sortie maintenance
                    if ($sansControle) {
                        logMaintenance($pdo, $id, 'sortie', 0, 100, null, "Sortie maintenance usure — $immat (hélicoptère : remis en service sans vol de contrôle)", $logFile);
                    } else {
                        logMaintenance($pdo, $id, 'sortie', 0, 0, null, "Sortie maintenance usure — $immat (en attente de vol de contrôle)", $logFile);
                    }
                } elseif ($compteur_immo > 1) {
                    logMsg("L'avion $immat en maintenance, compteur_immo > 1, réinitialisation", $logFile);
                    // status=0 (sélectionnable ACARS), etat=0 + controle_a_faire=1 jusqu'au vol de contrôle
                    $sql = $sansControle ? $sqlSortieSansControle : "UPDATE FLOTTE SET status = 0, etat = 0, compteur_immo = 0, controle_a_faire = 1 WHERE id = :id";
                    $stmtUp = $pdo->prepare($sql);
                    $stmtUp->execute(['id' => $id]);
                    $count_sortie++;
                    $sortie_immat[] = $immat;
                    // Log sortie maintenance
                    if ($sansControle) {
                        logMaintenance($pdo, $id, 'sortie', 0, 100, null, "Sortie maintenance (réinit.) — $immat (hélicoptère : remis en service sans vol de contrôle)", $logFile);
                    } else {
                        logMaintenance($pdo, $id, 'sortie', 0, 0, null, "Sortie maintenance (réinit.) — $immat (en attente de vol de contrôle)", $logFile);
                    }
                }

            } elseif ($status === 2) {
                if ($compteur_immo === 0) {
                    // Entrée en maintenance crash
                    logMsg("L'avion $immat a subi un crash. Passage en maintenance crash (3 jours)", $logFile);
                    $sql = "UPDATE FLOTTE SET compteur_immo = 1, nb_maintenance = (nb_maintenance + 1) WHERE id = :id";
                    $stmtUp = $pdo->prepare($sql);
                    $stmtUp->execute(['id' => $id]);
                    $count_entree++;
                    $entree_immat[] = $immat;

                    // Coût financier maintenance crash (× multiplicateur ; l'assurance en prend 90 %, 11/12/2026)
                    if ($cout_maintenance > 0) {
                        $cout_crash = coutMaintenanceCrash($cout_maintenance, $multiplicateur_crash);
                        $commentaire = "Maintenance crash (×$multiplicateur_crash, assurance 90 %) — $immat ($type_nom)";
                        mettreAJourDepenses($cout_crash, $id, $immat, 'SYSTEM', 'maintenance_crash', $commentaire);
                        $cout_total += $cout_crash;
                        $details_couts[] = "$immat : " . number_format($cout_crash, 2, ',', ' ') . " € (crash ×$multiplicateur_crash, assurance 90 %)";
                        logMsg("Coût maintenance crash enregistré : $cout_crash € pour $immat (×$multiplicateur_crash)", $logFile);
                        // Log dans MAINTENANCES_LOG
                        logMaintenance($pdo, $id, 'crash', (int)$etat, 0, $cout_crash, $commentaire, $logFile);
                    }

                } elseif ($compteur_immo >= 1 && $compteur_immo < 3) {
                    logMsg("L'avion $immat est en maintenance crash. Incrémentation compteur_immo à " . ($compteur_immo + 1), $logFile);
                    $sql = "UPDATE FLOTTE SET compteur_immo = (compteur_immo + 1) WHERE id = :id";
                    $stmtUp = $pdo->prepare($sql);
                    $stmtUp->execute(['id' => $id]);
                } elseif ($compteur_immo >= 3) {
                    logMsg("L'avion $immat sort de maintenance après crash (3 jours). Réinitialisation compteurs.", $logFile);
                    // Réparé : status=0 pour être sélectionnable dans l'ACARS, mais etat=0 +
                    // controle_a_faire=1 jusqu'au vol de contrôle (bloqué aux missions normales)
                    $sql = $sansControle ? $sqlSortieSansControle : "UPDATE FLOTTE SET status = 0, etat = 0, compteur_immo = 0, controle_a_faire = 1 WHERE id = :id";
                    $stmtUp = $pdo->prepare($sql);
                    $stmtUp->execute(['id' => $id]);
                    $count_sortie++;
                    $sortie_immat[] = $immat;
                    // Log sortie maintenance crash
                    if ($sansControle) {
                        logMaintenance($pdo, $id, 'sortie_crash', 1, 100, null, "Sortie maintenance crash — $immat (hélicoptère : remis en service sans vol de contrôle)", $logFile);
                    } else {
                        logMaintenance($pdo, $id, 'sortie_crash', 1, 0, null, "Sortie maintenance crash — $immat (en attente de vol de contrôle)", $logFile);
                    }
                }
            }
        }
    }
    // Récapitulatif
    $cout_total_fmt = number_format($cout_total, 2, ',', ' ');
    $logRecap = "--- Maintenance flotte ---\n";
    $logRecap .= "Appareils entrés en maintenance : $count_entree";
    if ($count_entree > 0) {
        $logRecap .= "\n - " . implode(', ', $entree_immat);
    }
    $logRecap .= "\nAppareils sortis de maintenance : $count_sortie";
    if ($count_sortie > 0) {
        $logRecap .= "\n - " . implode(', ', $sortie_immat);
    }
    $logRecap .= "\nCoût total maintenance : $cout_total_fmt €";
    if (!empty($details_couts)) {
        $logRecap .= "\n" . implode("\n", array_map(fn($d) => " - $d", $details_couts));
    }
    $logRecap .= "\n------------------------\n";
    logMsg($logRecap, $logFile);
    $message = "Maintenance terminée avec succès.\n";
    $message .= "Appareils entrés en maintenance : $count_entree";
    if ($count_entree > 0) {
        $message .= "\n - " . implode(', ', $entree_immat);
    }
    $message .= "\nAppareils sortis de maintenance : $count_sortie";
    if ($count_sortie > 0) {
        $message .= "\n - " . implode(', ', $sortie_immat);
    }
    $message .= "\nCoût total maintenance : $cout_total_fmt €";
    echo $message . "\n";
    // Envoi du mail recapitulatif enrichi
    if ($mailSummaryEnabled && function_exists('sendSummaryMail')) {
        $subject = "[SimWeb] Rapport maintenance flotte - " . date('d/m/Y H:i');
        $body = "Bonjour,\n\nLa maintenance automatique de la flotte s'est terminée avec succès.\n";
        $body .= "\nAppareils entrés en maintenance : $count_entree";
        if ($count_entree > 0) {
            $body .= "\n - " . implode(', ', $entree_immat);
        }
        $body .= "\nAppareils sortis de maintenance : $count_sortie";
        if ($count_sortie > 0) {
            $body .= "\n - " . implode(', ', $sortie_immat);
        }
        $body .= "\n\nCoût total maintenance : $cout_total_fmt €";
        if (!empty($details_couts)) {
            $body .= "\nDétail :\n - " . implode("\n - ", $details_couts);
        }
        $body .= "\n\nCeci est un message automatique.";
        $to = VA_ADMIN_EMAIL;
        $mailResult = sendSummaryMail($subject, $body, $to, 10, ['habillage' => 'CRON · MAINTENANCE']);
        if ($mailResult === true || $mailResult === null || (is_array($mailResult) && !empty($mailResult['success']))) {
            logMsg("Mail recapitulatif envoye a $to", $logFile);
        } else {
            $errMsg = is_array($mailResult) ? (isset($mailResult['error']) ? $mailResult['error'] : json_encode($mailResult, JSON_UNESCAPED_UNICODE)) : (string)$mailResult;
            logMsg("Erreur lors de l'envoi du mail recapitulatif : $errMsg", $logFile);
        }
    }
} catch (PDOException $e) {
    logMsg("Erreur lors de la maintenance : " . $e->getMessage(), $logFile);
    echo t('cli_error') . " " . $e->getMessage() . "\n";
}
