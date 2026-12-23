<?php
require_once __DIR__ . '/../../includes/require_login.php';
require_once __DIR__ . '/../../includes/header.php';
require_once __DIR__ . '/../../includes/menu_logged.php';
?>
<main>
    <?php afficherCoefficientMission(); ?>
    <h1 style="text-align:center;color:#1a3552;margin-top:24px;margin-bottom:18px;">77e édition du festival de Cannes</h1>
   <div style="display:flex;justify-content:center;margin-bottom:24px;">
        <img src="../../assets/images/cannes_1.jpg" alt="Grand Nord" style="max-width:600px;width:100%;border-radius:10px;box-shadow:0 2px 12px rgba(0,0,0,0.08);">
    </div>
    <section style="max-width:700px;margin:0 auto 32px auto;font-size:1.15em;line-height:1.6;background:var(--fond-carte);padding:24px;border-radius:10px;box-shadow:0 2px 12px rgba(0,0,0,0.06);">
        <h2 style="color:#1a3552;">Mission événement : Cannes 2024</h2>
        <p><strong>Période :</strong> du <b>14 au 25 mai 2024</b></p>
        <p>Tous les vols entre le <b>10 et 27 mai (inclus)</b> qui partiront ou arriveront de <b>Nice (LFMN)</b> ou <b>Cannes Mandelieu (LFMD)</b> rapporteront <span style="color:#c00;font-weight:bold;">5 fois plus d'argent</span> à la Compagnie.<br>
        La mission s'appelle <b>"Cannes 2024"</b>.</p>
    </section>
</main>
<?php require_once __DIR__ . '/../../includes/footer.php'; ?>
