<?php
require_once __DIR__ . '/../../includes/require_login.php';
include __DIR__ . '/../../includes/header.php';
include __DIR__ . '/../../includes/menu_logged.php';
?>
<main>
    <?php afficherCoefficientMission(); ?>
    <h1 style="text-align:center;color:#1a3552;margin-top:24px;margin-bottom:18px;">Opération Papouasie</h1>
    <div style="display:flex;justify-content:center;margin-bottom:24px;gap:24px;flex-wrap:wrap;">
        <img src="/assets/images/Papouasie_1.jpg" alt="Tapini" style="max-width:420px;width:100%;border-radius:10px;box-shadow:0 2px 12px rgba(0,0,0,0.08);">
        <img src="/assets/images/Papouasie_2.jpg" alt="Village reculé Papouasie" style="max-width:620px;width:100%;border-radius:10px;box-shadow:0 2px 12px rgba(0,0,0,0.08);">
    </div>
    <section style="max-width:700px;margin:0 auto 32px auto;font-size:1.15em;line-height:1.6;background:var(--fond-carte);padding:24px;border-radius:10px;box-shadow:0 2px 12px rgba(0,0,0,0.06);">
        <h2 style="color:#1a3552;">Mission : Vol humanitaire en Papouasie</h2>
        <p>
            Autour de Port Moresby, la capitale de la Papouasie-Nouvelle-Guinée, de nombreux villages isolés dépendent de l'aviation pour recevoir des vivres et du matériel.<br>
            Votre mission : acheminer des vivres, médicaments et fournitures vers ces villages reculés, souvent accessibles uniquement par avion léger.<br><br>
            <b>Objectif :</b> explorer les pistes courtes et difficiles, optimiser vos chargements et assurer la sécurité des livraisons !<br>
            Tous les types d'appareils légers sont acceptés, l'aventure est au rendez-vous.
        </p>
        <ul style="list-style:disc inside; padding-left:20px; font-size:1.08em;">
            <li>Départ : Port Moresby (AYPY)</li>
            <li>Arrivée : villages et pistes isolées de Papouasie</li>
            <li>Type de vol : vivres, matériel, aide humanitaire</li>
            <li>Appareil conseillé : avion léger, STOL</li>
        </ul>
    </section>
    <section style="max-width:700px;margin:0 auto 32px auto;background:var(--fond-carte);padding:24px;border-radius:10px;box-shadow:0 2px 12px rgba(0,0,0,0.04);">
        <h2 style="color:#1a3552;">Pour aller plus loin</h2>
        <p>Quelques ressources utiles :</p>
        <ul style="list-style:disc inside; padding-left:20px; font-size:1.08em;">
            <li><a href="https://en.wikipedia.org/wiki/List_of_airports_in_Papua_New_Guinea" target="_blank" style="color:#1565c0;font-weight:600;text-decoration:underline;">Liste des aéroports en Papouasie</a></li>
        </ul>
    </section>
</main>
<?php include __DIR__ . '/../../includes/footer.php'; ?>
