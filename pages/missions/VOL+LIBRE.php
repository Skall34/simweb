<?php
require_once __DIR__ . '/../../includes/require_login.php';
require_once __DIR__ . '/../../includes/header.php';
require_once __DIR__ . '/../../includes/menu_logged.php';
?>
<main>
    <?php afficherCoefficientMission(); ?>
    <h1 style="text-align:center;color:#1a3552;margin-top:24px;margin-bottom:18px;">Vol libre</h1>
    <div style="display:flex;justify-content:center;margin-bottom:24px;gap:24px;flex-wrap:wrap;">
        <img src="/assets/images/Vol_libre_1.jpg" alt="Vol libre monde" style="max-width:420px;width:100%;border-radius:10px;box-shadow:0 2px 12px rgba(0,0,0,0.08);">
    </div>
    <section style="max-width:700px;margin:0 auto 32px auto;font-size:1.15em;line-height:1.6;background:var(--fond-carte);padding:24px;border-radius:10px;box-shadow:0 2px 12px rgba(0,0,0,0.06);">
        <h2 style="color:#1a3552;">Mission : Vol libre</h2>
        <p>
            Comme son nom l'indique, le vol libre n'impose aucune restriction : destination, appareil, type de vol... tout est permis !<br>
            Profitez de la liberté totale pour explorer le monde, tester de nouveaux avions ou simplement voler pour le plaisir.<br><br>
            <b>À noter :</b> les vols libres rapportent moins que les missions officielles.<br>
            <b>Objectif :</b> voler où vous voulez, quand vous voulez, sans contrainte.<br>
        </p>
        <ul style="list-style:disc inside; padding-left:20px; font-size:1.08em;">
            <li>Aucune restriction de départ, d'arrivée ou d'appareil</li>
            <li>Type de vol : libre</li>
            <li>Recette réduite par rapport aux missions</li>
        </ul>
    </section>
    <section style="max-width:700px;margin:0 auto 32px auto;background:var(--fond-carte);padding:24px;border-radius:10px;box-shadow:0 2px 12px rgba(0,0,0,0.04);">
        <h2 style="color:#1a3552;">Pour aller plus loin</h2>
        <p>Quelques ressources pour inspirer vos vols :</p>
        <ul style="list-style:disc inside; padding-left:20px; font-size:1.08em;">
            <li><a href="https://en.wikipedia.org/wiki/List_of_airports_by_country" target="_blank" style="color:#1565c0;font-weight:600;text-decoration:underline;">Liste des aéroports mondiaux</a></li>
        </ul>
    </section>
</main>
<?php require_once __DIR__ . '/../../includes/footer.php'; ?>
