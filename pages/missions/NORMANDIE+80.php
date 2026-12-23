<?php
require_once __DIR__ . '/../../includes/require_login.php';
require_once __DIR__ . '/../../includes/header.php';
require_once __DIR__ . '/../../includes/menu_logged.php';
?>
<main>
    <?php afficherCoefficientMission(); ?>
    <h1 style="text-align:center;color:#1a3552;margin-top:24px;margin-bottom:18px;">Normandie 80 ans</h1>
    <div style="display:flex;justify-content:center;margin-bottom:24px;gap:24px;flex-wrap:wrap;">
        <img src="/assets/images/Normandie_1.jpg" alt="Plages du Débarquement" style="max-width:420px;width:100%;border-radius:10px;box-shadow:0 2px 12px rgba(0,0,0,0.08);">
        <img src="/assets/images/Normandie_2.jpg" alt="Cérémonie 80 ans" style="max-width:420px;width:100%;border-radius:10px;box-shadow:0 2px 12px rgba(0,0,0,0.08);">
    </div>
    <section style="max-width:700px;margin:0 auto 32px auto;font-size:1.15em;line-height:1.6;background:var(--fond-carte);padding:24px;border-radius:10px;box-shadow:0 2px 12px rgba(0,0,0,0.06);">
        <h2 style="color:#1a3552;">Mission commémorative : 80 ans du Débarquement</h2>
        <p>
            En juin 2024, la Normandie célèbre le 80<sup>ème</sup> anniversaire du Débarquement allié du 6 juin 1944.<br>
            À cette occasion, nous vous proposons une mission spéciale : survoler les plages historiques (Utah, Omaha, Gold, Juno, Sword), visiter les sites emblématiques et participer à la commémoration aérienne.<br><br>
            Profitez de l'ambiance unique, des rassemblements et des cérémonies qui auront lieu tout au long du mois de juin.<br>
            <b>Objectif :</b> relier les principaux aérodromes normands, survoler les plages et rendre hommage aux héros du D-Day.
        </p>
        <ul style="list-style:disc inside; padding-left:20px; font-size:1.08em;">
            <li>Départ possible : Caen, Cherbourg, Deauville, Carpiquet, Saint-Laurent-sur-Mer...</li>
            <li>Survol des plages du débarquement et des sites commémoratifs</li>
            <li>Participation libre à la cérémonie aérienne virtuelle</li>
        </ul>
    </section>
    <section style="max-width:700px;margin:0 auto 32px auto;background:var(--fond-carte);padding:24px;border-radius:10px;box-shadow:0 2px 12px rgba(0,0,0,0.04);">
        <h2 style="color:#1a3552;">Pour aller plus loin</h2>
        <p>Quelques ressources pour préparer votre vol et en savoir plus :</p>
        <ul style="list-style:disc inside; padding-left:20px; font-size:1.08em;">
            <li><a href="https://www.normandie-tourisme.fr/80e-anniversaire-du-debarquement/" target="_blank" style="color:#1565c0;font-weight:600;text-decoration:underline;">Site officiel des commémorations</a></li>
            <li><a href="https://www.dday-overlord.com/" target="_blank" style="color:#1565c0;font-weight:600;text-decoration:underline;">D-Day Overlord (infos historiques)</a></li>
            <li><a href="https://www.google.com/maps/d/viewer?mid=1ZEXVuAhNKBcZhTkN2gUL6l9u3_MH_YM&hl=fr" target="_blank" style="color:#1565c0;font-weight:600;text-decoration:underline;">Carte Google des sites du D-Day</a></li>
        </ul>
    </section>
</main>
<?php require_once __DIR__ . '/../../includes/footer.php'; ?>
