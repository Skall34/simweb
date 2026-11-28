<?php
require_once __DIR__ . '/../../includes/require_login.php';
require_once __DIR__ . '/../../includes/header.php';
require_once __DIR__ . '/../../includes/menu_logged.php';
?>
<div class="container grades-container">
    <h1><?= t('doc_calcul_title') ?></h1>
    <section>
        <h2><?= t('doc_calcul_detail_title') ?></h2>
        <p><?= t('doc_calcul_intro') ?></p>
        <h3><?= t('doc_calcul_params_title') ?></h3>
        <ul>
            <li><strong><?= t('doc_calcul_param_fret') ?></strong> : <?= t('doc_calcul_param_fret_desc') ?></li>
            <li><strong><?= t('doc_calcul_param_distance') ?></strong> : <?= t('doc_calcul_param_distance_desc') ?></li>
            <li><strong><?= t('doc_calcul_param_duree') ?></strong> : <?= t('doc_calcul_param_duree_desc') ?></li>
            <li><strong><?= t('doc_calcul_param_mission') ?></strong> : <?= t('doc_calcul_param_mission_desc') ?></li>
            <li><strong><?= t('doc_calcul_param_carburant') ?></strong> : <?= t('doc_calcul_param_carburant_desc') ?></li>
            <li><strong><?= t('doc_calcul_param_note') ?></strong> : <?= t('doc_calcul_param_note_desc') ?></li>
            <li><strong><?= t('doc_calcul_param_cout_horaire') ?></strong> : <?= t('doc_calcul_param_cout_horaire_desc') ?></li>
        </ul>
        <h3><?= t('doc_calcul_etapes_title') ?></h3>
        <ol>
            <li>
                <h4 class="sous-chapitre"><?= t('doc_calcul_coef_note_title') ?></h4>
                <ul>
                    <li><?= t('doc_calcul_coef_crash') ?></li>
                    <li><?= t('doc_calcul_coef_moyen') ?></li>
                    <li><?= t('doc_calcul_coef_bon') ?></li>
                    <li><?= t('doc_calcul_coef_objectif') ?></li>
                </ul>
            </li>
            <li>
                <h4 class="sous-chapitre"><?= t('doc_calcul_majoration_title') ?></h4>
                <ul>
                    <li><?= t('doc_calcul_majoration_1') ?></li>
                    <li><?= t('doc_calcul_majoration_2') ?></li>
                </ul>
            </li>
            <li>
                <h4 class="sous-chapitre"><?= t('doc_calcul_cout_horaire_title') ?></h4>
                <ul>
                    <li><?= t('doc_calcul_cout_horaire_1') ?></li>
                    <li><?= t('doc_calcul_cout_horaire_2') ?></li>
                </ul>
            </li>
            <li>
                <h4 class="sous-chapitre"><?= t('doc_calcul_court_title') ?></h4>
                <ul>
                    <li><strong><?= t('doc_calcul_court_revenu') ?></strong> : <?= t('doc_calcul_court_revenu_formule') ?></li>
                    <li><strong><?= t('doc_calcul_cout_carburant') ?></strong> : <?= t('doc_calcul_cout_carburant_formule') ?></li>
                    <li><strong><?= t('doc_calcul_cout_appareil') ?></strong> : <?= t('doc_calcul_cout_appareil_formule') ?></li>
                </ul>
            </li>
            <li>
                <h4 class="sous-chapitre"><?= t('doc_calcul_long_title') ?></h4>
                <ul>
                    <li><strong><?= t('doc_calcul_court_revenu') ?></strong> : <?= t('doc_calcul_long_revenu_formule') ?></li>
                    <li><strong><?= t('doc_calcul_cout_carburant') ?></strong> : <?= t('doc_calcul_cout_carburant_formule') ?></li>
                    <li><strong><?= t('doc_calcul_cout_appareil') ?></strong> : <?= t('doc_calcul_cout_appareil_formule') ?></li>
                </ul>
            </li>
            <li>
                <h4 class="sous-chapitre"><?= t('doc_calcul_net_title') ?></h4>
                <ul>
                    <li><?= t('doc_calcul_net_formule_label') ?> :<br><code><?= t('doc_calcul_net_formule') ?></code></li>
                    <li><?= t('doc_calcul_net_audit') ?></li>
                </ul>
            </li>
        </ol>
        <h3><?= t('doc_calcul_exemple_title') ?></h3>
        <ul>
            <li><?= t('doc_calcul_exemple_fret') ?></li>
            <li><?= t('doc_calcul_exemple_duree') ?></li>
            <li><?= t('doc_calcul_exemple_distance') ?></li>
            <li><?= t('doc_calcul_exemple_mission') ?></li>
            <li><?= t('doc_calcul_exemple_carburant') ?></li>
            <li><?= t('doc_calcul_exemple_note') ?></li>
            <li><?= t('doc_calcul_exemple_cout') ?></li>
        </ul>
        <ul class="exemple-calculs">
            <li><?= t('doc_calcul_exemple_calcul1') ?></li>
            <li><?= t('doc_calcul_exemple_calcul2') ?></li>
            <li><?= t('doc_calcul_exemple_calcul3') ?></li>
            <li><?= t('doc_calcul_exemple_calcul4') ?></li>
        </ul>
        <h3><?= t('doc_calcul_fonctions_title') ?></h3>
        <ul>
            <li><code><?= t('doc_calcul_fonction_coef') ?></code></li>
            <li><?= t('doc_calcul_fonction_majoration') ?></li>
            <li><?= t('doc_calcul_fonction_cout') ?></li>
            <li><?= t('doc_calcul_fonction_calcul') ?></li>
        </ul>
    </section>
    <div class="text-center doc-back">
        <a href="/pages/documentation.php" class="btn"><?= t('doc_back_link') ?></a>
    </div>
</div>
<?php require_once __DIR__ . '/../../includes/footer.php'; ?>
