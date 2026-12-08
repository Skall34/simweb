<?php
/**
 * Certificat de promotion en PDF (A4 paysage), joint au mail de promotion (lot 4 des mails, 08/12/2026).
 * Modèle choisi par JF sur l'aperçu : double filet doré, étoiles, nom, indicatif, grade et date.
 * Textes dans la langue du pilote (clés cert_* de lang/*.php). FPDF : polices de base en Windows-1252.
 */

require_once __DIR__ . '/../assets/fpdf.php';

/** Texte UTF-8 vers Windows-1252 (polices de base de FPDF) ; caractère absent : « ? ». */
function certificatTexte($s) {
    $s = (string)$s;
    if (function_exists('mb_convert_encoding')) {
        return mb_convert_encoding($s, 'Windows-1252', 'UTF-8');
    }
    $r = @iconv('UTF-8', 'Windows-1252//TRANSLIT', $s);
    return $r === false ? $s : $r;
}

/**
 * Génère le certificat et rend le chemin du fichier PDF (dossier temporaire ; à supprimer par l'appelant après l'envoi).
 * Champs de $d : prenom, nom, callsign, grade, date (horodatage), heures (total, décimales).
 */
function genererCertificatPromotionPDF(array $d, $lang) {
    require_once __DIR__ . '/../lang.php';
    $lang = langue_autorisee($lang) ? $lang : 'fr';
    $tr = function ($k, $p = []) use ($lang) { return certificatTexte(t_mail($k, $p, $lang)); };
    $compagnie = defined('VA_NAME') ? (string)VA_NAME : 'Skywings';
    $nom = trim(trim((string)($d['prenom'] ?? '')) . ' ' . trim((string)($d['nom'] ?? '')));
    $callsign = (string)($d['callsign'] ?? '');
    $date = date($lang === 'en' ? 'm/d/Y' : 'd/m/Y', (int)($d['date'] ?? time()));

    $pdf = new FPDF('L', 'mm', 'A4');
    $pdf->SetAutoPageBreak(false);
    $pdf->SetTitle(certificatTexte(t_mail('cert_title', [], $lang)));
    $pdf->SetAuthor(certificatTexte($compagnie));
    $pdf->AddPage();

    // Fond crème et double filet doré
    $pdf->SetFillColor(253, 250, 240);
    $pdf->Rect(0, 0, 297, 210, 'F');
    $pdf->SetDrawColor(184, 150, 46);
    $pdf->SetLineWidth(1.6);
    $pdf->Rect(10, 10, 277, 190);
    $pdf->SetLineWidth(0.5);
    $pdf->Rect(14, 14, 269, 182);

    // Bandeau : nom de la compagnie
    $pdf->SetTextColor(26, 53, 82);
    $pdf->SetFont('Helvetica', 'B', 16);
    $pdf->SetXY(14, 24);
    $pdf->Cell(269, 8, certificatTexte(strtoupper($compagnie)), 0, 1, 'C');

    // Étoiles (ZapfDingbats : « H » = étoile pleine)
    $pdf->SetTextColor(184, 150, 46);
    $pdf->SetFont('ZapfDingbats', '', 26);
    $pdf->SetXY(14, 36);
    $pdf->Cell(269, 12, 'H  H  H', 0, 1, 'C');

    $pdf->SetTextColor(120, 120, 120);
    $pdf->SetFont('Helvetica', '', 13);
    $pdf->SetXY(14, 54);
    $pdf->Cell(269, 8, $tr('cert_title'), 0, 1, 'C');

    $pdf->SetTextColor(51, 51, 51);
    $pdf->SetFont('Times', 'I', 16);
    $pdf->SetXY(14, 72);
    $pdf->Cell(269, 8, $tr('cert_attests', ['compagnie' => $compagnie]), 0, 1, 'C');

    $pdf->SetTextColor(26, 53, 82);
    $pdf->SetFont('Times', 'B', 30);
    $pdf->SetXY(14, 84);
    $pdf->Cell(269, 14, certificatTexte($nom !== '' ? $nom : $callsign), 0, 1, 'C');
    $pdf->SetFont('Helvetica', '', 12);
    $pdf->SetTextColor(85, 85, 85);
    $pdf->SetXY(14, 99);
    $pdf->Cell(269, 6, certificatTexte($callsign), 0, 1, 'C');

    $pdf->SetTextColor(51, 51, 51);
    $pdf->SetFont('Times', 'I', 16);
    $pdf->SetXY(14, 112);
    $pdf->Cell(269, 8, $tr('cert_promoted_to'), 0, 1, 'C');

    $pdf->SetTextColor(184, 150, 46);
    $pdf->SetFont('Times', 'B', 38);
    $pdf->SetXY(14, 124);
    $pdf->Cell(269, 18, certificatTexte((string)($d['grade'] ?? '')), 0, 1, 'C');

    $minutes = (int)round(max(0, (float)($d['heures'] ?? 0)) * 60);
    $pdf->SetTextColor(85, 85, 85);
    $pdf->SetFont('Helvetica', '', 12);
    $pdf->SetXY(14, 148);
    $pdf->Cell(269, 6, $tr('cert_hours', ['heures' => t_mail('mail_fmt_duration', ['h' => intdiv($minutes, 60), 'm' => sprintf('%02d', $minutes % 60)], $lang)]), 0, 1, 'C');

    // Date et signature
    $pdf->SetDrawColor(150, 150, 150);
    $pdf->SetLineWidth(0.3);
    $pdf->Line(50, 178, 120, 178);
    $pdf->Line(177, 178, 247, 178);
    $pdf->SetFont('Helvetica', '', 11);
    $pdf->SetTextColor(51, 51, 51);
    $pdf->SetXY(50, 170);
    $pdf->Cell(70, 6, certificatTexte($date), 0, 0, 'C');
    $pdf->SetXY(177, 170);
    $pdf->SetFont('Times', 'I', 13);
    $pdf->Cell(70, 6, $tr('cert_signature', ['compagnie' => $compagnie]), 0, 0, 'C');
    $pdf->SetFont('Helvetica', '', 9);
    $pdf->SetTextColor(136, 136, 136);
    $pdf->SetXY(50, 180);
    $pdf->Cell(70, 5, $tr('cert_date_label'), 0, 0, 'C');
    $pdf->SetXY(177, 180);
    $pdf->Cell(70, 5, $tr('cert_signature_label'), 0, 0, 'C');

    // Extension .pdf : PHPMailer en déduit le type de la pièce jointe (sinon application/octet-stream)
    $base = tempnam(sys_get_temp_dir(), 'certif_');
    @unlink($base);
    $chemin = $base . '.pdf';
    $pdf->Output('F', $chemin);
    return $chemin;
}
