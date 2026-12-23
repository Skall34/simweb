<?php
require_once __DIR__ . '/../../includes/require_login.php';
require_once __DIR__ . '/../../includes/header.php';
require_once __DIR__ . '/../../includes/menu_logged.php';
?>
<main>
    <?php afficherCoefficientMission(); ?>
    <h1 style="text-align:center;color:#1a3552;margin-top:24px;margin-bottom:18px;">Opération France</h1>
    <div style="display:flex;justify-content:center;margin-bottom:24px;gap:24px;flex-wrap:wrap;">
        <img src="/assets/images/France_1.jpg" alt="Transport de fret France" style="max-width:420px;width:100%;border-radius:10px;box-shadow:0 2px 12px rgba(0,0,0,0.08);">
        <img src="/assets/images/France_2.jpg" alt="Transport de passagers France" style="max-width:420px;width:100%;border-radius:10px;box-shadow:0 2px 12px rgba(0,0,0,0.08);">
    </div>
    <section style="max-width:700px;margin:0 auto 32px auto;font-size:1.15em;line-height:1.6;background:var(--fond-carte);padding:24px;border-radius:10px;box-shadow:0 2px 12px rgba(0,0,0,0.06);">
        <h2 style="color:#1a3552;">Mission : Transport national</h2>
        <p>
            Participez à l'Opération France : transportez du fret ou des passagers entre deux aéroports français, avec l'appareil de votre choix.<br>
            Les recettes de chaque vol dépendent du poids transporté, de la durée du vol et de la qualité de votre pilotage.<br><br>
            <b>Objectif :</b> relier le plus d'aéroports possibles, optimiser vos trajets et maximiser vos gains !<br>
            Tous les types d'appareils sont acceptés, du petit monomoteur au gros porteur.
        </p>
        <ul style="list-style:disc inside; padding-left:20px; font-size:1.08em;">
            <li>Départ et arrivée : tout aéroport français</li>
            <li>Type de vol : fret ou passagers</li>
            <li>Appareil libre</li>
            <li>Recette calculée selon poids, durée et qualité du vol</li>
        </ul>
    </section>
    <section style="max-width:700px;margin:0 auto 32px auto;background:var(--fond-carte);padding:24px;border-radius:10px;box-shadow:0 2px 12px rgba(0,0,0,0.04);">
        <h2 style="color:#1a3552;">Pour aller plus loin</h2>
        <p>Quelques ressources utiles :</p>
        <ul style="list-style:disc inside; padding-left:20px; font-size:1.08em;">
            <li><a href="https://fr.wikipedia.org/wiki/Liste_des_a%C3%A9roports_en_France" target="_blank" style="color:#1565c0;font-weight:600;text-decoration:underline;">Liste des aéroports français</a></li>
        </ul>
    </section>
</main>
<?php require_once __DIR__ . '/../../includes/footer.php'; ?>
