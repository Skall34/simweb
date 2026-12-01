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
];
$seul = $argv[1] ?? null;
foreach ($cas as $nom => $c) {
    if ($seul !== null && $seul !== $nom) {
        continue;
    }
    $r = sendSummaryMail("Test $nom", "Corps du test $nom", $c['to'], $c['essais'], array_merge($opts, $c['opts'] ?? []));
    echo json_encode([
        'cas' => $nom,
        'succes' => $r === true || (is_array($r) && !empty($r['success'])),
        'premier_essai' => $r === true,
        'tentatives' => is_array($r) ? ($r['attempts'] ?? null) : 1,
        'erreur' => is_array($r) ? ($r['error'] ?? '') : (is_string($r) ? $r : ''),
        'log' => is_array($r) ? implode("\n", $r['log'] ?? []) : '',
    ], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES), "\n";
}
