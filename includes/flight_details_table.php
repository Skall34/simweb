
<?php
/*
-------------------------------------------------------------
 Script : flight_details_table.php
 Emplacement : includes/

 Description :
 Génère un tableau HTML formaté affichant les détails complets d'un vol.
 Reçoit les données en POST au format JSON et retourne du HTML structuré.

 Utilisation :
 - Appelé via POST avec un paramètre 'details' contenant un objet JSON.
 - Utilisé pour l'affichage des détails de vol dans les modals ou popups.
 - Valide les données reçues avant génération du tableau.

 Format attendu :
 - POST['details'] : JSON contenant les champs du vol (Date vol, Immat, Départ, etc.)

 Auteur :
 - Équipe de développement SimWeb
-------------------------------------------------------------
*/

if ($_SERVER['REQUEST_METHOD'] !== 'POST' || empty($_POST['details'])) {
    http_response_code(400);
    echo "Données manquantes.";
    exit;
}

$details = json_decode($_POST['details'], true);

if (!is_array($details)) {
    http_response_code(400);
    echo "Format invalide.";
    exit;
}

ob_start();
?>


<table class="fd-table">
    <tr><td class="fd-label">Date vol</td><td class="fd-value"><?= htmlspecialchars($details["Date vol"] ?? '') ?></td></tr>
    <tr><td class="fd-label">Immat</td><td class="fd-value"><?= htmlspecialchars($details["Immat"] ?? '') ?></td></tr>
    <tr>
        <td class="fd-label">Aéroport</td>
        <td class="fd-value">
            <table>
                <tr><td class="fd-label">Départ</td><td><?= htmlspecialchars($details["Départ"] ?? '') ?></td></tr>
                <tr><td class="fd-label">Destination</td><td><?= htmlspecialchars($details["Destination"] ?? '') ?></td></tr>
            </table>
        </td>
    </tr>
    <tr>
        <td class="fd-label">Fuel</td>
        <td class="fd-value">
            <table>
                <tr><td class="fd-label">Départ</td><td><?= htmlspecialchars($details["Fuel départ"] ?? '') ?></td></tr>
                <tr><td class="fd-label">Arrivée</td><td><?= htmlspecialchars($details["Fuel arrivée"] ?? '') ?></td></tr>
            </table>
        </td>
    </tr>
    <tr>
        <td class="fd-label">Heures</td>
        <td class="fd-value">
            <table>
                <tr><td class="fd-label">Départ</td><td><?= htmlspecialchars($details["Heure départ"] ?? '') ?></td></tr>
                <tr><td class="fd-label">Arrivée</td><td><?= htmlspecialchars($details["Heure arrivée"] ?? '') ?></td></tr>
            </table>
        </td>
    </tr>
    <tr><td class="fd-label">Conso</td><td class="fd-value"><?= htmlspecialchars($details["Conso"] ?? '') ?></td></tr>
    <tr><td class="fd-label">Payload</td><td class="fd-value"><?= htmlspecialchars($details["Payload"] ?? '') ?></td></tr>
    <tr><td class="fd-label">Recette du vol</td><td class="fd-value"><?= htmlspecialchars($details["Recette du vol"] ?? '') ?></td></tr>
    <tr><td class="fd-label">Mission</td><td class="fd-value"><?= htmlspecialchars($details["Mission"] ?? '') ?></td></tr>
</table>

<?php
// Commentaires du vol (Pirep) : placés par le script de la page sous la fenêtre, en pleine largeur (classe fd-comments).
// SimAddon écrit le texte du pilote, puis « Événements du vol : » et un événement par ligne « JJ/MM/AAAA HH:mm — texte ».
$pirep = (string)($details["Pirep"] ?? '');
$texte = [];
$titre_evenements = '';
$evenements = [];
foreach (preg_split('/\r\n|\r|\n/', $pirep) as $ligne) {
    $ligne = trim($ligne);
    if ($ligne === '') {
        continue;
    }
    if (preg_match('#^(\d{2}/\d{2})/\d{4} (\d{2}:\d{2}) \x{2014} (.+)$#u', $ligne, $m)) {
        $evenements[] = [$m[1] . ' ' . $m[2], $m[3]];
    } elseif (preg_match('#^(.*?)\s*(\x{00C9}v\x{00E9}nements du vol) :$#u', $ligne, $m)) {
        if ($m[1] !== '') {
            $texte[] = $m[1];
        }
        $titre_evenements = $m[2];
    } else {
        $texte[] = $ligne;
    }
}
if ($texte || $evenements):
?>
<div class="fd-comments">
    <h4 class="fd-comments-title">Pirep</h4>
    <?php if ($texte): ?>
        <p class="fd-comments-text"><?= nl2br(htmlspecialchars(implode("\n", $texte))) ?></p>
    <?php endif; ?>
    <?php if ($evenements): ?>
        <?php if ($titre_evenements !== ''): ?><p class="fd-events-title"><?= htmlspecialchars($titre_evenements) ?></p><?php endif; ?>
        <div class="fd-events">
            <table class="fd-events-table">
                <?php foreach ($evenements as $ev): ?>
                <tr><td class="fd-event-time"><?= htmlspecialchars($ev[0]) ?></td><td><?= htmlspecialchars($ev[1]) ?></td></tr>
                <?php endforeach; ?>
            </table>
        </div>
    <?php endif; ?>
</div>
<?php endif; ?>

<?php
echo ob_get_clean();
