-- Seed de test local docker uniquement (donnees fictives) - idempotent
USE VA_Database;

DELETE FROM simaddon_tokens WHERE token = 'token-test-123';
DELETE FROM PILOTES WHERE callsign = 'TEST01';
DELETE FROM MISSIONS WHERE libelle IN ('Vol Libre','Op Liner','Taxi','Mission De Contrôle');
DELETE FROM FLOTTE WHERE immat LIKE 'F-TEST%';
DELETE FROM FLEET_TYPE WHERE fleet_type IN ('Cessna 172','PA-44 Seminole','A320neo','H125');

-- Types d'appareils
INSERT INTO FLEET_TYPE (fleet_type, type, cout_horaire, cout_appareil, cout_maintenance) VALUES
('Cessna 172', 'Monomoteur', 120.00, 80000.00, 500.00),
('PA-44 Seminole', 'Bimoteur', 300.00, 250000.00, 1500.00),
('A320neo', 'Liner', 2500.00, 90000000.00, 50000.00),
('H125', 'Helico', 900.00, 3000000.00, 5000.00);

-- Appareils
INSERT INTO FLOTTE (fleet_type, immat, localisation, hub, status, etat, fuel_restant, compteur_immo, en_vol, nb_maintenance, Actif)
SELECT ft.id, x.immat, 'LFPG', 'LFPG', 0, 100, x.fuel, 0, 0, 0, 1
FROM FLEET_TYPE ft
JOIN (
  SELECT 'Cessna 172' AS t, 'F-TEST1' AS immat, 500 AS fuel UNION ALL
  SELECT 'PA-44 Seminole', 'F-TEST2', 800 UNION ALL
  SELECT 'A320neo', 'F-TEST3', 5000 UNION ALL
  SELECT 'H125', 'F-TEST4', 1200
) x ON x.t = ft.fleet_type;

-- Pilote de test (admin)
INSERT INTO PILOTES (callsign, grade_id, password, prenom, nom, email, admin, actif)
VALUES ('TEST01', 1, 'x', 'Jean', 'Test', 'test@localhost.local', 1, 1);

-- Missions de test
INSERT INTO MISSIONS (libelle, majoration_mission, Active) VALUES
('Vol Libre', 1.00, 1),
('Op Liner', 1.50, 1),
('Taxi', 1.10, 1),
('Mission De Contrôle', 1.00, 1);

-- Token simaddon de test pour TEST01
INSERT INTO simaddon_tokens (user_id, token, expires_at)
SELECT id, 'token-test-123', NULL FROM PILOTES WHERE callsign = 'TEST01';
