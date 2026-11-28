<?php
require_once __DIR__ . '/../../includes/require_login.php';
require_once __DIR__ . '/../../includes/header.php';
require_once __DIR__ . '/../../includes/menu_logged.php';
?>
<div class="container grades-container">
    <h1><?= t('doc_expire_reservations_title') ?></h1>

    <section>
        <h2><?= t('doc_expire_reservations_objectif_title') ?></h2>
        <p><?= t('doc_expire_reservations_objectif_text') ?></p>
    </section>

    <section>
        <h2><?= t('doc_expire_reservations_cas_title') ?></h2>
        <ul>
            <li><?= t('doc_expire_reservations_cas1') ?> (<code>reservation_timeout_hours</code>)</li>
            <li><?= t('doc_expire_reservations_cas2') ?> (<code>reservation_inflight_timeout_hours</code>)</li>
        </ul>
        <p><?= t('doc_expire_reservations_cas_note') ?></p>
    </section>

    <section>
        <h2><?= t('doc_expire_reservations_actions_title') ?></h2>
        <ul>
            <li><?= t('doc_expire_reservations_action1') ?></li>
            <li><?= t('doc_expire_reservations_action2') ?> <code>FLOTTE.reservee = 0</code>.</li>
            <li><?= t('doc_expire_reservations_action3') ?> <code>scripts/logs/expire_reservations.log</code>.</li>
        </ul>
    </section>

    <section>
        <h2><?= t('doc_expire_reservations_automatisation_title') ?></h2>
        <ul>
            <li><?= t('doc_expire_reservations_auto1') ?></li>
            <li><?= t('doc_expire_reservations_auto2') ?></li>
        </ul>
        <p><strong><?= t('doc_expire_reservations_cron_example') ?></strong></p>
        <pre><code>0 * * * * php /path/to/simweb/scripts/expire_reservations.php</code></pre>
    </section>

    <p><a href="/pages/documentation.php"><?= t('doc_back_link') ?></a></p>
</div>
<?php include(__DIR__ . '/../../includes/footer.php'); ?>
