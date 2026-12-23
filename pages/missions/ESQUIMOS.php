<?php
require_once __DIR__ . '/../../includes/require_login.php';
require_once __DIR__ . '/../../includes/header.php';
require_once __DIR__ . '/../../includes/menu_logged.php';
?>
<main>
    <?php afficherCoefficientMission(); ?>
    <h1 style="text-align:center;color:#1a3552;margin-top:24px;margin-bottom:18px;">Esquimos</h1>
    <div style="display:flex;justify-content:center;margin-bottom:24px;">
        <img src="../../assets/images/esquimos_1.jpg" alt="Grand Nord" style="max-width:600px;width:100%;border-radius:10px;box-shadow:0 2px 12px rgba(0,0,0,0.08);">
    </div>
    <section style="max-width:700px;margin:0 auto 32px auto;font-size:1.15em;line-height:1.6;background:var(--fond-carte);padding:24px;border-radius:10px;box-shadow:0 2px 12px rgba(0,0,0,0.06);">
        <h2 style="color:#1a3552;">Le grand nord !</h2>
        <p>Rejoignez nous pour ce long périple à travers les régions les plus inhospitalières et sauvages du globe, mais aussi les paysages les plus incroyables et les plus beaux.<br><br>
        Esquimaux ou Eskimos (ou plus rarement Eskimaux) est utilisé pour nommer principalement les Inuits mais également les Yupiks. Ces peuples autochtones de l'Arctique vivent en Alaska, dans le Grand Nord canadien, au Groenland et en Sibérie orientale. Bien que les Inuits représentent la majorité de la population désignée par le terme Esquimau, ce terme, popularisé par les explorateurs du XIXe siècle, ne distingue aucune ethnie particulière.<br><br>
        Pour ce voyage afin de réaliser des vols entre 1h00 et 2h00 maximum nous vous conseillons de prendre des avions rapides du type bimoteurs.</p>
        <div style="text-align:center;margin:18px 0;">
            <img src="../../assets/images/esquimos_2.jpg" alt="Grand Nord" style="max-width:600px;width:100%;border-radius:10px;box-shadow:0 2px 12px rgba(0,0,0,0.08);">
        </div>
    </section>
    <section style="max-width:700px;margin:0 auto 32px auto;background:var(--fond-carte);padding:24px;border-radius:10px;box-shadow:0 2px 12px rgba(0,0,0,0.04);">
        <h2 style="color:#1a3552;">Le retour !</h2>
        <p>Retour du grand nord canadien, vers l'Europe, en passant par l'Asie centrale.</p>
    </section>
</main>
<?php require_once __DIR__ . '/../../includes/footer.php'; ?>
