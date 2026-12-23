<?php
// Section 21 de la batterie : appelle le vrai sendSummaryMail contre le faux SMTP (fake_smtp.py).
// Lancé dans un conteneur php:8.4-cli jetable, avec includes/ du dépôt et un config.ini de test.
// Sortie : une ligne JSON par cas (stdout) ; les error_log de mail_utils partent sur stderr.
require '/app/includes/mail_utils.php';

$opts = ['baseDelaySeconds' => 1, 'maxDelaySeconds' => 1, 'jitterSeconds' => 0, 'enableLock' => false, 'smtpTimeout' => 5];
$cas = [
    'ok'     => ['to' => 'ok@example.invalid', 'essais' => 2],
    'spam'   => ['to' => 'spam@example.invalid', 'essais' => 2],
    'quota'  => ['to' => 'quota@example.invalid', 'essais' => 2],
    // verrou actif (réglage par défaut des appelants) : les lignes « Verrou d'envoi acquis/libéré » doivent avoir disparu
    'flaky'  => ['to' => 'flaky@example.invalid', 'essais' => 3, 'opts' => ['enableLock' => true, 'lockFile' => '/tmp/simweb_mail_test.lock']],
    'rcptko' => ['to' => 'rcptko@example.invalid', 'essais' => 1],
    // Repli SMTP -> mail() (23/12/2026) : le faux SMTP répond « 550 5.7.0 Mail quota exceeded » comme OVH.
    // La fonction mail() de PHP écrit dans /tmp/via_mail.eml (sendmail_path donné par run_tests.sh).
    'ovhquota'      => ['to' => 'ovhquota@example.invalid', 'essais' => 3],
    'ovhquota_seul' => ['to' => 'ovhquota@example.invalid', 'essais' => 1],
    'ovhquota_html' => ['to' => 'ovhquota@example.invalid', 'essais' => 1,
                        'body' => '<p>Bonjour <b>pilote</b></p>', 'opts' => ['altBody' => 'Bonjour pilote (texte)']],
];
// Testeur 23/12/2026 : le repli doit garder objet accentué, corps et pièce jointe (fiche de paie, certificat) ; une adresse invalide reste un échec
file_put_contents('/tmp/fiche_test.pdf', "%PDF-1.4 fiche de test\n");
$cas['ovhquota_pj'] = ['to' => 'ovhquota@example.invalid', 'essais' => 1, 'sujet' => 'Réservation confirmée – été', 'body' => "Bonjour é à € ligne1\nligne2",
                       'opts' => ['attachments' => [['path' => '/tmp/fiche_test.pdf', 'name' => 'Fiche de paie é.pdf']]]];
$cas['adresse_invalide'] = ['to' => 'pas-une-adresse', 'essais' => 2];
$seul = $argv[1] ?? null;
foreach ($cas as $nom => $c) {
    if ($seul !== null && $seul !== $nom) {
        continue;
    }
    @unlink('/tmp/via_mail.eml');
    $t0 = microtime(true);
    $r = sendSummaryMail($c['sujet'] ?? "Test $nom", $c['body'] ?? "Corps du test $nom", $c['to'], $c['essais'], array_merge($opts, $c['opts'] ?? []));
    $duree = round(microtime(true) - $t0, 2);
    $viaMail = is_file('/tmp/via_mail.eml') ? file_get_contents('/tmp/via_mail.eml') : '';
    echo json_encode([
        'cas' => $nom,
        'succes' => $r === true || (is_array($r) && !empty($r['success'])),
        'premier_essai' => $r === true,
        'tentatives' => is_array($r) ? ($r['attempts'] ?? null) : 1,
        'erreur' => is_array($r) ? ($r['error'] ?? '') : (is_string($r) ? $r : ''),
        'log' => is_array($r) ? implode("\n", $r['log'] ?? []) : '',
        'transport' => is_array($r) ? ($r['transport'] ?? 'smtp') : 'smtp',
        'duree' => $duree,
        'via_mail' => $viaMail,
    ], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES), "\n";
}
