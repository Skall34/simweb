<?php
require_once __DIR__ . '/../includes/require_admin.php';
require_once __DIR__ . '/../lang.php';
require_once __DIR__ . '/../includes/nom_pilote.php';
require_once __DIR__ . '/../includes/verification_email.php';
require_once __DIR__ . '/../includes/mail_utils.php';

// Récupère tous les callsigns
$stmt = $pdo->query('SELECT id, callsign FROM PILOTES ORDER BY callsign');
$pilotes = $stmt->fetchAll(PDO::FETCH_ASSOC);

// Récupère tous les grades
$stmt = $pdo->query('SELECT id, nom FROM GRADES ORDER BY id');
$grades = $stmt->fetchAll(PDO::FETCH_ASSOC);

// Récupère les infos du pilote sélectionné
// Aucun pilote sélectionné par défaut
$selected_id = isset($_POST['pilote_id']) ? intval($_POST['pilote_id']) : null;
$info = null;
$total_heures = '00,00';
if ($selected_id) {
    $stmt = $pdo->prepare('SELECT * FROM PILOTES WHERE id = ?');
    $stmt->execute([$selected_id]);
    $info = $stmt->fetch(PDO::FETCH_ASSOC);
    
    // Calcul du total des heures de vol
    if ($info) {
        $stmt = $pdo->prepare('SELECT SEC_TO_TIME(SUM(TIME_TO_SEC(temps_vol))) as total FROM CARNET_DE_VOL_GENERAL WHERE pilote_id = ? AND annule = 0');
        $stmt->execute([$selected_id]);
        $result = $stmt->fetch(PDO::FETCH_ASSOC);
        $temps = $result['total'] ?? '00:00:00';
        // Formatage : HH,MM (sans les secondes)
        $parts = explode(':', $temps);
        $total_heures = $parts[0] . ',' . $parts[1];
    }
}

// G-11 : seul un super-admin peut changer l'e-mail, les droits ou le statut d'un super-admin
// (sinon un admin pourrait changer son e-mail puis demander un nouveau mot de passe).
$superAdmins = array_filter(array_map('trim', explode(',', VA_SUPER_ADMIN_CALLSIGNS)));
$moiSuperAdmin = in_array((string)$callsign, $superAdmins, true);
$cibleProtegee = $info && !$moiSuperAdmin && in_array((string)$info['callsign'], $superAdmins, true);

// Mise à jour des infos
$message = '';
$messageSucces = null; // null : succès deviné par le mot-clé du message (anciens messages) ; true/false : imposé

// Compte en attente de la confirmation de son adresse (G-17, 22/12/2026) : valider à la main, ou renvoyer le lien
// (utile si le mail n'arrive pas : quota de mails du serveur). Un compte déjà actif ou désactivé par l'admin n'est pas concerné.
if ($info && (isset($_POST['valider_mail']) || isset($_POST['renvoyer_mail']))) {
    if (isset($_POST['valider_mail'])) {
        if (verif_valider_manuellement($pdo, $selected_id)) {
            logMsg("Compte valide sans mail par l'admin {$callsign} - callsign: {$info['callsign']}", __DIR__ . '/../scripts/logs/inscriptions.log');
            $message = t('admin_pilots_mail_validated');
            $messageSucces = true;
            $stmtI = $pdo->prepare('SELECT * FROM PILOTES WHERE id = ?');
            $stmtI->execute([$selected_id]);
            $info = $stmtI->fetch(PDO::FETCH_ASSOC);
        } else {
            $message = t('admin_pilots_mail_not_pending');
            $messageSucces = false;
        }
    } elseif (verif_en_attente($pdo, $selected_id)) {
        $jetonRenvoi = verif_creer_jeton($pdo, $selected_id);
        $okRenvoi = verif_envoyer_mail($jetonRenvoi, $info);
        logMsg("Lien de confirmation renvoye par l'admin {$callsign} - callsign: {$info['callsign']}", __DIR__ . '/../scripts/logs/inscriptions.log');
        $message = $okRenvoi ? t('admin_pilots_mail_resent') : t('admin_pilots_mail_resend_failed');
        $messageSucces = $okRenvoi;
    } else {
        $message = t('admin_pilots_mail_not_pending');
        $messageSucces = false;
    }
}
if (isset($_POST['update']) && $info) {
    // champ_texte() : un champ envoyé en tableau devient '' (plus d'erreur PHP), 09/12/2026
    $prenom = champ_texte($_POST['prenom'] ?? '');
    $nom = champ_texte($_POST['nom'] ?? '');
    $email = champ_texte($_POST['email'] ?? '');
    $admin = isset($_POST['admin']) ? 1 : 0;
    $actif = isset($_POST['actif']) ? 1 : 0;
    $grade_id = intval($_POST['grade_id'] ?? 1);
    if ($cibleProtegee) {
        $email = $info['email'];
        $admin = (int)$info['admin'];
        $actif = (int)$info['actif'];
    }
    $stmt = $pdo->prepare('UPDATE PILOTES SET prenom = ?, nom = ?, email = ?, admin = ?, actif = ?, grade_id = ? WHERE id = ?');
    // contrôle seulement d'un champ modifié : un nom déjà en base (ancien code) ne bloque pas le grade ou l'état du pilote
    if (($prenom !== (string)$info['prenom'] && !nom_pilote_valide($prenom))
        || ($nom !== (string)$info['nom'] && !nom_pilote_valide($nom))) {
        // rien n'est enregistré, le formulaire du pilote reste ouvert
        $message = t('admin_pilots_error_name_invalid', ['max' => NOM_PILOTE_LONGUEUR_MAX]);
    } elseif ($stmt->execute([$prenom, $nom, $email, $admin, $actif, $grade_id, $selected_id])) {
        // Case « Actif » cochée sur un compte en attente de confirmation : c'est une validation à la main, le jeton ne sert plus
        if ($actif === 1) {
            $pdo->prepare('DELETE FROM verifications_email WHERE pilote_id = ?')->execute([$selected_id]);
        } elseif ((int)$info['actif'] === 0 && $email !== (string)$info['email'] && verif_en_attente($pdo, $selected_id)) {
            // Adresse corrigée sur un compte en attente : l'ancien lien (parti vers l'ancienne adresse) ne doit plus servir,
            // un nouveau part vers la nouvelle adresse
            $nouveau = verif_creer_jeton($pdo, $selected_id);
            verif_envoyer_mail($nouveau, ['callsign' => $info['callsign'], 'prenom' => $prenom, 'email' => $email, 'langue' => $info['langue'] ?? 'fr']);
            logMsg("Adresse corrigee par l'admin {$callsign} sur un compte en attente, nouveau lien envoye - callsign: {$info['callsign']}", __DIR__ . '/../scripts/logs/inscriptions.log');
        }
        $message = t('admin_pilots_success_update');
        // Réinitialise la sélection du pilote
        $selected_id = null;
        $info = null;
    } else {
        $message = t('admin_pilots_error_update');
    }
}

include __DIR__ . '/../includes/header.php';
include __DIR__ . '/../includes/menu_logged.php';
?>
<main>
    <h2><?= t('admin_pilots_title') ?></h2>
    <?php if ($message): ?>
        <div class="<?= ($messageSucces ?? (strpos($message,t('admin_pilots_success_keyword'))!==false))?'admin-pilots-message-success':'admin-pilots-message-error' ?>">
            <?= htmlspecialchars($message) ?>
        </div>
    <?php endif; ?>
    <form method="post" id="form-pilote">
        <label for="pilote_id"><strong><?= t('admin_pilots_select_callsign') ?></strong></label>
        <select name="pilote_id" id="pilote_id" class="fleet-filter-select input-320" onchange="document.getElementById('form-pilote').submit();">
            <option value=""><?= t('admin_pilots_select_default') ?></option>
            <?php foreach ($pilotes as $p): ?>
                <option value="<?= $p['id'] ?>" <?= $selected_id==$p['id']?'selected':'' ?>><?= htmlspecialchars($p['callsign']) ?></option>
            <?php endforeach; ?>
        </select>
    </form>

    <?php if ($info): ?>
    <?php if ((int)$info['actif'] === 0 && verif_en_attente($pdo, $info['id'])): ?>
    <form method="post" class="form-pilote">
        <input type="hidden" name="pilote_id" value="<?= $info['id'] ?>">
        <p class="admin-pilots-mail-attente"><?= t('admin_pilots_mail_pending') ?></p>
        <div class="form-row form-actions">
            <button type="submit" name="valider_mail" class="btn"><?= t('admin_pilots_btn_validate_mail') ?></button>
            <button type="submit" name="renvoyer_mail" class="btn btn-reset"><?= t('admin_pilots_btn_resend_mail') ?></button>
        </div>
    </form>
    <?php endif; ?>
    <form method="post" class="form-pilote">
        <input type="hidden" name="pilote_id" value="<?= $info['id'] ?>">
        <div class="form-row">
            <label><?= t('admin_pilots_label_callsign') ?></label>
            <input type="text" value="<?= htmlspecialchars($info['callsign']) ?>" disabled>
        </div>
        <div class="form-row">
            <label><?= t('admin_pilots_label_prenom') ?></label>
            <input type="text" name="prenom" maxlength="50" value="<?= htmlspecialchars($info['prenom']) ?>">
        </div>
        <div class="form-row">
            <label><?= t('admin_pilots_label_nom') ?></label>
            <input type="text" name="nom" maxlength="50" value="<?= htmlspecialchars($info['nom']) ?>">
        </div>
        <div class="form-row">
            <label><?= t('admin_pilots_label_email') ?></label>
            <input type="email" name="email" value="<?= htmlspecialchars($info['email']) ?>"<?= $cibleProtegee ? ' disabled' : '' ?>>
        </div>
        <div class="form-row">
            <label><?= t('admin_pilots_label_hours') ?></label>
            <input type="text" value="<?= htmlspecialchars($total_heures) ?>" disabled>
        </div>
        <div class="form-row">
            <label><?= t('admin_pilots_label_grade') ?></label>
            <select name="grade_id" class="fleet-filter-select">
                <?php foreach ($grades as $g): ?>
                    <option value="<?= $g['id'] ?>" <?= (isset($info['grade_id']) && $info['grade_id']==$g['id'])?'selected':'' ?>>
                        <?= htmlspecialchars($g['nom']) ?>
                    </option>
                <?php endforeach; ?>
            </select>
        </div>
        <div class="form-row">
            <label></label>
            <div class="checkbox-group">
                <label class="checkbox-inline">
                    <input type="checkbox" name="admin" value="1" <?= $info['admin']==1?'checked':'' ?><?= $cibleProtegee ? ' disabled' : '' ?>>
                    <?= t('admin_pilots_label_admin') ?>
                </label>
                <label class="checkbox-inline">
                    <input type="checkbox" name="actif" value="1" <?= (isset($info['actif']) && $info['actif']==1)?'checked':'' ?><?= $cibleProtegee ? ' disabled' : '' ?>>
                    <?= t('admin_pilots_label_actif') ?>
                </label>
            </div>
        </div>
        <div class="form-row form-actions">
            <button type="submit" name="update" class="btn"><?= t('admin_pilots_btn_save') ?></button>
            <button type="button" class="btn btn-reset" onclick="window.location.href='admin_gestion_pilotes.php';"><?= t('admin_pilots_btn_reset') ?></button>
        </div>
    </form>
    <?php endif; ?>
</main>
<?php
include __DIR__ . '/../includes/footer.php';
?>
