<?php
require_once __DIR__ . '/../../includes/require_login.php';
require_once __DIR__ . '/../../includes/header.php';
require_once __DIR__ . '/../../includes/menu_logged.php';
?>
<main>
    <?php afficherCoefficientMission(); ?>
    <h1 style="text-align:center;color:#1a3552;margin-top:24px;margin-bottom:18px;">Hydravions</h1>
    <div style="display:flex;justify-content:center;margin-bottom:24px;">
        <img src="/assets/images/hydravions_1.JPG" alt="Hydravions Canada" style="max-width:600px;width:100%;border-radius:10px;box-shadow:0 2px 12px rgba(0,0,0,0.08);">
    </div>
    <section style="max-width:700px;margin:0 auto 32px auto;font-size:1.15em;line-height:1.6;background:var(--fond-carte);padding:24px;border-radius:10px;box-shadow:0 2px 12px rgba(0,0,0,0.06);">
        <h2 style="color:#1a3552;">Une balade en hydravions !</h2>
        <p>Traversons le Canada dans toute sa largeur à bord d'hydravions, plus ou moins gros, plus ou moins vieux !<br><br>
        Nous allons profiter de toute la richesse hydrographique de ce grand pays !</p>
        <div style="text-align:center;margin:18px 0;">
            <iframe src="https://www.google.com/maps/d/embed?mid=1ZEXVuAhNKBcZhTkN2gUL6l9u3_MH_YM&ehbc=2E312F" width="640" height="480"></iframe>
        </div>
    </section>
    <section style="max-width:700px;margin:0 auto 32px auto;background:var(--fond-carte);padding:24px;border-radius:10px;box-shadow:0 2px 12px rgba(0,0,0,0.04);">
        <h2 style="color:#1a3552;">Sceneries</h2>
        <p>Vous trouverez ci-dessous des scènes pour MSFS2020. Soit pour des bases manquantes, soit juste pour ajouter des places de parking sur l'eau, afin de commencer la balade moteur éteint.</p>
        <ul style="list-style:disc inside; padding-left:20px; font-size:1.08em;">
            <li style="margin-bottom:10px;"><a href="https://drive.google.com/file/d/1uc1I_ZD1BYsSrGybxRaLLJE2Dh3hH-aZ/view?usp=drive_link" target="_blank" style="color:#1a3552;font-weight:bold;text-decoration:underline;display:inline-block;">Télécharger le zip de toutes les scènes</a></li>
            <li><a href="https://docs.google.com/folderview?id=1jY2StxB27Ot6sKyqbMu0JwvTVHnCX79N" target="_blank" style="color:#1a3552;font-weight:bold;text-decoration:underline;display:inline-block;">Ouvrir le dossier Drive (MSFS2020)</a></li>
        </ul>
    </section>
</main>
<?php require_once __DIR__ . '/../../includes/footer.php'; ?>
