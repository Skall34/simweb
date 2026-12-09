<?php
/**
 * Prénom et nom d'un pilote (09/12/2026).
 *
 * PILOTES.prenom et PILOTES.nom sont des VARCHAR(50). Ils sont repris dans les mails
 * (bienvenue, admin), les fiches de paie et le certificat : pas de retour à la ligne
 * ni d'autre caractère de contrôle. Vérifié à l'inscription et dans la gestion des pilotes.
 */

const NOM_PILOTE_LONGUEUR_MAX = 50;

/** Texte reçu d'un formulaire, ou '' si ce n'est pas du texte (champ envoyé en tableau). */
function champ_texte($valeur)
{
    return is_string($valeur) ? trim($valeur) : '';
}

/** Vrai si le prénom ou le nom tient en 50 caractères, en UTF-8 valide, sans caractère de contrôle. */
function nom_pilote_valide($texte)
{
    if (!is_string($texte)) {
        return false;
    }
    // preg_match renvoie false si le texte n'est pas de l'UTF-8 valide
    if (preg_match('/\p{Cc}/u', $texte) !== 0) {
        return false;
    }
    $longueur = function_exists('mb_strlen') ? mb_strlen($texte, 'UTF-8') : strlen($texte);
    return $longueur <= NOM_PILOTE_LONGUEUR_MAX;
}
