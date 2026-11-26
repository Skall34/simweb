<?php
/*
-------------------------------------------------------------
 Script : image_avion.php
 Emplacement : includes/

 Description :
 Enregistre la photo d'un avion en JPEG, réduite automatiquement
 pour tenir sous une taille maximale (250 Ko par défaut).
 Formats acceptés : JPEG, PNG, GIF, WEBP (selon les fonctions GD disponibles).
 La photo est remise à l'endroit (orientation EXIF) et ses métadonnées
 (position GPS, appareil photo...) ne sont pas conservées.

 Utilisation :
 - $code = image_avion_enregistrer($fichierTemporaire, $destination);
 - Codes rendus : ok, format, dimensions, gd, trop_lourd, ecriture.
-------------------------------------------------------------
*/

const IMAGE_AVION_MAX_OCTETS = 250 * 1024;
const IMAGE_AVION_MAX_COTE = 1600;
const IMAGE_AVION_MAX_PIXELS = 40000000; // au-delà, la mémoire de PHP risque de manquer

function image_avion_enregistrer(string $source, string $destination, int $maxOctets = IMAGE_AVION_MAX_OCTETS): string
{
    $info = @getimagesize($source);
    $chargeurs = [
        IMAGETYPE_JPEG => 'imagecreatefromjpeg',
        IMAGETYPE_PNG  => 'imagecreatefrompng',
        IMAGETYPE_GIF  => 'imagecreatefromgif',
        IMAGETYPE_WEBP => 'imagecreatefromwebp',
    ];
    if ($info === false || !isset($chargeurs[$info[2]])) {
        return 'format';
    }
    [$largeur, $hauteur, $type] = $info;
    if ($largeur < 1 || $hauteur < 1 || $largeur * $hauteur > IMAGE_AVION_MAX_PIXELS) {
        return 'dimensions';
    }

    // Sans GD, on ne peut que garder un JPEG déjà assez léger, tel quel
    if (!function_exists('imagecreatetruecolor') || !function_exists('imagejpeg')) {
        if ($type === IMAGETYPE_JPEG && filesize($source) <= $maxOctets) {
            return image_avion_ecrire($destination, (string)file_get_contents($source));
        }
        return 'gd';
    }
    if (!function_exists($chargeurs[$type])) {
        return 'format';
    }

    $image = @$chargeurs[$type]($source);
    if ($image === false) {
        return 'format';
    }
    $image = image_avion_redresser($image, $source, $type);
    $largeur = imagesx($image);
    $hauteur = imagesy($image);

    $cote = IMAGE_AVION_MAX_COTE;
    while ($cote >= 200) {
        $echelle = min(1, $cote / max($largeur, $hauteur));
        $l = max(1, (int)round($largeur * $echelle));
        $h = max(1, (int)round($hauteur * $echelle));
        $copie = imagecreatetruecolor($l, $h);
        // fond blanc pour les images transparentes (PNG, GIF, WEBP)
        imagefill($copie, 0, 0, imagecolorallocate($copie, 255, 255, 255));
        imagecopyresampled($copie, $image, 0, 0, 0, 0, $l, $h, $largeur, $hauteur);
        foreach ([85, 75, 65, 55] as $qualite) {
            ob_start();
            imagejpeg($copie, null, $qualite);
            $jpeg = (string)ob_get_clean();
            if (strlen($jpeg) <= $maxOctets) {
                imagedestroy($copie);
                imagedestroy($image);
                return image_avion_ecrire($destination, $jpeg);
            }
        }
        imagedestroy($copie);
        $cote = (int)($cote * 0.75);
    }
    imagedestroy($image);
    return 'trop_lourd';
}

/** Remet à l'endroit une photo prise de côté (orientation EXIF des JPEG). */
function image_avion_redresser($image, string $source, int $type)
{
    if ($type !== IMAGETYPE_JPEG || !function_exists('exif_read_data')) {
        return $image;
    }
    $exif = @exif_read_data($source);
    $angle = [3 => 180, 6 => -90, 8 => 90][(int)($exif['Orientation'] ?? 1)] ?? 0;
    if ($angle !== 0) {
        $tournee = imagerotate($image, $angle, 0);
        if ($tournee !== false) {
            imagedestroy($image);
            return $tournee;
        }
    }
    return $image;
}

/** Écrit dans un fichier temporaire puis le renomme : jamais de photo à moitié écrite. */
function image_avion_ecrire(string $destination, string $contenu): string
{
    $tmp = $destination . '.tmp';
    if (@file_put_contents($tmp, $contenu) !== strlen($contenu) || !@rename($tmp, $destination)) {
        @unlink($tmp);
        return 'ecriture';
    }
    return 'ok';
}
