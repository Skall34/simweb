<?php
require_once __DIR__ . '/../../includes/require_login.php';
require_once __DIR__ . '/../../includes/header.php';
require_once __DIR__ . '/../../includes/menu_logged.php';
?>
<main>
    <?php afficherCoefficientMission(); ?>
    <h1 style="text-align:center;color:#1a3552;margin-top:24px;margin-bottom:18px;">Mission Tour de l'Alaska</h1>
    <section style="max-width:700px;margin:0 auto 32px auto;font-size:1.15em;line-height:1.6;background:var(--fond-carte);padding:24px;border-radius:10px;box-shadow:0 2px 12px rgba(0,0,0,0.06);">
        <h2 style="color:#1a3552;">Description de la mission</h2>
        <p>Vous avez à votre disposition le plan de vol LittleNavMap, ainsi qu'un fichier Excel pour préparer vos vols.<br>
        Certaines étapes peuvent peut-être être regroupées sur une même soirée (voir le fichier Excel).</p>

        <ul style="list-style:disc inside;padding-left:20px;">
            <li><a href="../../assets/files/VFR%20Ted%20Stevens%20Anchorage%20Intl%20%28PANC%29%20to%20Palmer%20Muni%20%28PAAQ%29.lnmpln" download style="color:#1a3552;font-weight:bold;text-decoration:underline;">Télécharger le plan de vol LittleNavMap</a></li>
            <li><a href="../../assets/files/Tour_Alaska_DesertAir_DC3_Boucle_Nord.xlsx" download style="color:#1a3552;font-weight:bold;text-decoration:underline;">Télécharger le fichier Excel de préparation des vols</a></li>
        </ul>

        <p>Cette mission a pour objectif de transporter du fret dans des contrées éloignées de l'Alaska. Nous avons été mandatés par <strong>"Desert Air"</strong> pour cette saison hivernale, car ils en profitent pour mettre à jour (rétrofit) leurs DC3 en Basler.</p>

        <div style="text-align:center;margin:18px 0;">
            <iframe src="https://www.google.com/maps/d/embed?mid=1FRupxQlgXWOC1vG7OkAnMZJf8x9i5YM" width="640" height="480" style="max-width:100%;border:0;" loading="lazy" title="Carte de la mission Alaska"></iframe>
            <br>
            <a href="https://www.google.com/maps/d/edit?mid=1FRupxQlgXWOC1vG7OkAnMZJf8x9i5YM&amp;usp=sharing" target="_blank" rel="noopener" style="color:#1a3552;font-weight:bold;text-decoration:underline;">Ouvrir la carte dans Google Maps</a>
        </div>
    </section>

    <section style="max-width:700px;margin:0 auto 32px auto;background:var(--fond-carte);padding:24px;border-radius:10px;box-shadow:0 2px 12px rgba(0,0,0,0.04);line-height:1.6;">
        <h2 style="color:#1a3552;">Avions préconisés</h2>
        <ul style="list-style:disc inside;padding-left:20px;">
            <li><strong>DC3</strong> : à conserver pour les grosses livraisons vers des pistes suffisamment longues. Sa grande cabine reste un avantage considérable.</li>
            <li><strong>DHC6</strong> : le choix idéal pour desservir régulièrement de petits terrains avec une charge intéressante.</li>
            <li><strong>Kodiak 100</strong> : très intéressant pour environ une tonne de fret sur une étape courte, avec une gestion plus simple et moins de carburant consommé.</li>
        </ul>
        <p>Mais tout autre type d'avion est à votre choix : aucune obligation, chacun est libre.</p>
    </section>

    <section style="max-width:700px;margin:0 auto 32px auto;background:var(--fond-carte);padding:24px;border-radius:10px;box-shadow:0 2px 12px rgba(0,0,0,0.06);line-height:1.6;">
        <h2 style="color:#1a3552;">Gestion du carburant</h2>
        <p>Pour ceux qui utiliseront le DC3/C47 classique, attention à la gestion du carburant : toutes les escales ne disposent pas de 100LL. Il faudra parfois limiter la charge marchande pour embarquer l'essence nécessaire aux étapes suivantes, et/ou prendre de l'essence dans des fûts utilisés uniquement au sol pour refaire le plein.</p>
        <p>Deux fûts de 55 US gallons (150 kg d'essence) sont à disposition dans les escales, soit environ <strong>740 lb (336 kg)</strong> fûts compris (pleins). C'est donc environ 740 lb de fret commercial en moins si vous embarquez les deux fûts pleins. Un fût vide pèse 18 kg : un fût plein représente donc 150 + 18 = 168 kg de charge.</p>
    </section>

    <section style="max-width:700px;margin:0 auto 32px auto;background:var(--fond-carte);padding:24px;border-radius:10px;box-shadow:0 2px 12px rgba(0,0,0,0.04);line-height:1.6;">
        <h2 style="color:#1a3552;">Objectif</h2>
        <p>Transporter le maximum de fret dans des contrées éloignées de l'Alaska, en gardant à l'esprit qu'on ne peut se ravitailler que dans les stations disposant d'Avgas ou de kérosène. Là où ce n'est pas possible, il faut diminuer la charge marchande pour emporter le carburant nécessaire à l'étape suivante, à moins de le prendre dans les fûts.</p>
        <p>On cumule les charges marchandes transportées : l'objectif est de transporter le plus de fret possible sans consommer trop de carburant ! Chacun peut établir un ratio entre le gain par kg transporté et le coût du carburant consommé, en fonction de l'avion utilisé.</p>
        <p>Vous n'êtes pas obligé de jouer le jeu ainsi : vous pouvez simplement faire les étapes qui, en elles-mêmes, ne sont pas simples. Chacun est libre, mais cela donne une dimension supplémentaire à la mission.</p>
        <p>Emmenez avec vous un pilote américain ayant un port d'arme, car le fusil à bord est fortement conseillé. Pensez aussi à réserver un peu de charge pour un kit de bord (huile, une roue, ampoules de rechange et matériel de survie). Attention aux longueurs de piste en fonction de votre charge et, bien sûr, à la météo, que nous nous efforcerons de garder en réel.</p>
        <p><strong>À vos calculs...</strong></p>
    </section>

    <section style="max-width:700px;margin:0 auto 32px auto;background:var(--fond-carte);padding:24px;border-radius:10px;box-shadow:0 2px 12px rgba(0,0,0,0.06);">
        <h2 style="color:#1a3552;">Liens utiles</h2>
        <ul style="list-style:disc inside;padding-left:20px;font-size:1.08em;line-height:1.6;">
            <li style="margin-bottom:10px;"><a href="https://weathercams.faa.gov/map/-153.49781,67.4783,-146.46656,68.77541/station/PAKP/details/station" target="_blank" rel="noopener" style="color:#1a3552;font-weight:bold;text-decoration:underline;">FAA Weather Cams</a> : indispensable pour connaître l'état du terrain de destination, notamment la visibilité (le METAR ne suffit souvent pas).</li>
            <li><a href="https://forums.x-plane.org/files/file/84631-alaska-by-air/" target="_blank" rel="noopener" style="color:#1a3552;font-weight:bold;text-decoration:underline;">Alaska by Air (X-Plane)</a> : pour les x-planiens, un grand nombre de terrains supplémentaires, parfois avec des scènes.</li>
        </ul>
        <p>Désolé pour ceux qui utilisent MSFS (2020 ou 2024) : je n'ai pas les ressources pour vous, mais je compte sur Henry pour vous fournir les infos nécessaires.</p>
    </section>
</main>
<?php require_once __DIR__ . '/../../includes/footer.php'; ?>
