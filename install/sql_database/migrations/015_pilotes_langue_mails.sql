-- Migration 015 : langue des mails et préférence de mails des pilotes (06/12/2026).
--   langue        : langue des mails envoyés au pilote (fr, en, es), mise à jour quand il change de langue sur le site
--   mails_actifs  : 1 = reçoit les mails de réservation et de vol ; 0 = les a coupés (case de « Mon compte »).
--                   Les mails de salaire et de promotion partent dans tous les cas.
-- Sauvegarde : exporter la table PILOTES (structure + données) avant.
-- Ordre : exécuter CETTE MIGRATION D'ABORD, puis envoyer le code PHP qui lit ces colonnes.
--   Le nouveau code supporte aussi l'absence des colonnes (mail au pilote seul absent, tracé).
-- Un second passage échoue sur « Duplicate column name 'langue' » : sans conséquence (déjà appliquée).
-- Testée sur MariaDB 11.8 (batterie, section 25) et MySQL 8.0.46 (06/12/2026).
--   L'ancien code ne lit pas ces colonnes : la migration seule ne change rien au site.
-- Pilotes existants : langue 'fr', mails_actifs 1.
-- Compatible MySQL 8 et MariaDB (pas de IF NOT EXISTS sur ADD COLUMN, absent de MySQL 8).
-- A executer sur base existante uniquement (install neuve : colonnes dans 01_Main_Database.sql).

ALTER TABLE `PILOTES`
  ADD COLUMN `langue` char(2) COLLATE utf8mb4_general_ci NOT NULL DEFAULT 'fr' COMMENT 'langue des mails (fr, en, es)',
  ADD COLUMN `mails_actifs` tinyint(1) NOT NULL DEFAULT '1' COMMENT 'mails de reservation et de vol (0 = desabonne)';

-- Verification :
--   SHOW COLUMNS FROM PILOTES LIKE 'langue';
--   SELECT langue, mails_actifs, COUNT(*) FROM PILOTES GROUP BY langue, mails_actifs;  -- fr / 1 pour tous
-- Rollback (perd les langues et les préférences enregistrées ; le code du lot 2 supporte l'absence des colonnes) :
--   ALTER TABLE `PILOTES` DROP COLUMN `mails_actifs`, DROP COLUMN `langue`;
