-- Migration 016 : date de la dernière position reçue pour chaque vol en cours (06/12/2026).
--   derniere_maj : mise à jour par api/api_update_status.php à chaque statut « en vol » de SimAddon
--                  (toutes les 30 s pendant un vol). Lue par scripts/cleanup_orphan_reservations.php,
--                  qui libère un avion sans nouvelle position depuis 2 h et prévient l'administrateur.
-- Contexte : des avions restaient « en vol » (FLOTTE.en_vol = 1) quand le message de fin de vol
--   de SimAddon se perdait ; seul un administrateur pouvait les libérer (admin de la flotte).
-- Sauvegarde : exporter la table Live_FLIGHTS (vols en cours, quelques lignes) avant.
-- Ordre : exécuter CETTE MIGRATION D'ABORD, puis envoyer le code PHP.
--   Le nouveau code supporte aussi l'absence de la colonne (statuts acceptés, nettoyage des vols
--   anciens sauté et tracé dans cleanup_orphan_reservations.log).
--   L'ancien code n'écrit pas la colonne : la migration seule ne change rien au site.
-- Lignes existantes : date de la migration (le délai de 2 h part de là).
-- Un second passage échoue sur « Duplicate column name 'derniere_maj' » : sans conséquence (déjà appliquée).
-- Compatible MySQL 8 et MariaDB (pas de IF NOT EXISTS sur ADD COLUMN, absent de MySQL 8).
-- A executer sur base existante uniquement (install neuve : colonne dans 01_Main_Database.sql).

ALTER TABLE `Live_FLIGHTS`
  ADD COLUMN `derniere_maj` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT 'derniere position recue de SimAddon';

-- Verification :
--   SHOW COLUMNS FROM Live_FLIGHTS LIKE 'derniere_maj';
--   SELECT Callsign, Avion, derniere_maj FROM Live_FLIGHTS;
-- Rollback (le code supporte l'absence de la colonne) :
--   ALTER TABLE `Live_FLIGHTS` DROP COLUMN `derniere_maj`;
