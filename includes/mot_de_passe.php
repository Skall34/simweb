<?php
/**
 * Règles communes aux mots de passe des pilotes.
 *
 * - G-15 : longueur minimale, vérifiée à l'inscription, au changement (Mon compte)
 *   et à la réinitialisation par mail. Les mots de passe déjà en base ne sont pas touchés.
 * - G-13 : changer son mot de passe révoque les jetons SimAddon du pilote
 *   (SimAddon redemande alors la connexion au site).
 */

const MOT_DE_PASSE_LONGUEUR_MIN = 8;

/** Vrai si le mot de passe est trop court (compté en caractères, pas en octets). */
function mot_de_passe_trop_court($mdp)
{
    if (!is_string($mdp)) {
        return true;
    }
    $longueur = function_exists('mb_strlen') ? mb_strlen($mdp, 'UTF-8') : strlen($mdp);
    return $longueur < MOT_DE_PASSE_LONGUEUR_MIN;
}

/**
 * Supprime tous les jetons SimAddon d'un pilote.
 *
 * @return int nombre de jetons supprimés
 */
function revoquer_jetons_simaddon(PDO $pdo, $piloteId)
{
    $stmt = $pdo->prepare('DELETE FROM simaddon_tokens WHERE user_id = ?');
    $stmt->execute([(int)$piloteId]);
    return $stmt->rowCount();
}
