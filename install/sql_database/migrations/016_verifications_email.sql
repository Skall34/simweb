-- Migration 016 : validation du compte par retour de mail (22/12/2026, G-17).
--   Un pilote qui s'inscrit est créé avec PILOTES.actif = 0 et reçoit un lien. Le clic le passe à actif = 1.
--   Cette table garde le jeton en attente : une ligne par compte non encore confirmé. Le jeton lui-même
--   n'est jamais stocké, seulement son empreinte SHA-256 (comme un mot de passe).
--   La ligne disparaît à la confirmation, ou avec le compte (ON DELETE CASCADE).
-- Sauvegarde : rien à sauvegarder (table neuve), aucune donnée existante n'est touchée.
-- Ordre : exécuter CETTE MIGRATION D'ABORD, puis envoyer le code PHP (register.php, login.php, ...).
--   L'ancien code ignore cette table : la migration seule ne change rien au site.
--   Le nouveau code SANS la table casse : l'inscription échoue (erreur affichée), api/api_getCallsigns.php répond 500,
--   pages/comparer_vols.php et la fiche d'un compte inactif de l'admin plantent. Ne jamais envoyer le code avant la migration.
-- Pilotes existants : inchangés (actif et mots de passe ne bougent pas, aucun jeton).
-- Un second passage est sans effet (IF NOT EXISTS). Compatible MySQL 8 et MariaDB.
-- A executer sur base existante uniquement (install neuve : table dans 01_Main_Database.sql).

CREATE TABLE IF NOT EXISTS `verifications_email` (
  `id` int NOT NULL AUTO_INCREMENT,
  `pilote_id` int NOT NULL,
  `token_hash` char(64) COLLATE utf8mb4_general_ci NOT NULL COMMENT 'SHA-256 du jeton envoye par mail',
  `expires_at` datetime NOT NULL COMMENT 'creation + 48 h (heure de la base)',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_verif_pilote` (`pilote_id`),
  UNIQUE KEY `uq_verif_token` (`token_hash`),
  KEY `idx_verif_expires` (`expires_at`),
  CONSTRAINT `fk_verif_pilote` FOREIGN KEY (`pilote_id`) REFERENCES `PILOTES` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

-- Verification :
--   SHOW CREATE TABLE verifications_email;
--   SELECT COUNT(*) FROM verifications_email;   -- 0 juste apres la migration
-- Rollback, dans CET ordre (le nouveau code plante si la table disparait alors qu'il tourne encore) :
--   0) renvoyer par FTP l'ANCIEN code (register.php, login.php, admin_gestion_pilotes.php, api_getCallsigns.php, comparer_vols.php) ;
--   1) lister les comptes en attente :
--        SELECT p.id, p.callsign, p.email, v.expires_at FROM PILOTES p JOIN verifications_email v ON v.pilote_id = p.id;
--   2) valider seulement ceux qu'on reconnait (jamais « tous » : ce sont peut-etre des robots) :
--        UPDATE PILOTES SET actif = 1 WHERE id IN (<ids reconnus>);
--   3) supprimer les autres, sans activite (le jeton part avec, par cascade) :
--        DELETE FROM PILOTES WHERE id IN (<ids inconnus>) AND admin = 0;
--   4) DROP TABLE `verifications_email`;
-- Remarque : l'ancien register.php recree des comptes actifs sans confirmation.
