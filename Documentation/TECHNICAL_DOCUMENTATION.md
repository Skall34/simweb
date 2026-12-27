# 📘 Documentation Technique - Virtual Airline Management System

**Version :** 2.0  
**Date :** Décembre 2025  
**Technologies :** PHP 7.4+, MySQL 5.7+, Apache/Nginx  

---

## 📑 Table des Matières

1. [Architecture Générale](#architecture-générale)
2. [Structure de la Base de Données](#structure-de-la-base-de-données)
3. [API REST](#api-rest)
4. [Système d'Authentification](#système-dauthentification)
5. [Moteur de Calcul Financier](#moteur-de-calcul-financier)
6. [Scripts Automatisés](#scripts-automatisés)
7. [Gestion des Logs](#gestion-des-logs)
8. [Sécurité](#sécurité)
9. [Debugging](#debugging)
10. [Performances](#performances)

---

## 🏗️ Architecture Générale

### Vue d'ensemble

Le système est une application web PHP/MySQL suivant une architecture MVC simplifiée :

```
┌─────────────────────────────────────────────────────────────┐
│                    Client (Navigateur)                       │
│                  + SimAddon (addon MSFS / X-Plane)                     │
└─────────────────────────────────┬───────────────────────────┘
                                  │
                     ┌────────────┴────────────┐
                     │    HTTP/HTTPS Request   │
                     │                         │
         ┌───────────┴──────────┐  ┌──────────┴──────────┐
         │   Pages Web (PHP)    │  │   API REST (PHP)    │
         │  - Vues utilisateur  │  │  - SimAddon calls   │
         │  - Admin panels      │  │  - JSON responses   │
         └───────────┬──────────┘  └──────────┬──────────┘
                     │                        │
         ┌───────────┴────────────────────────┴──────────┐
         │        Includes (Business Logic)              │
         │  - fonctions_importer_vol.php                │
         │  - fonctions_financieres.php                 │
         │  - calcul_cout.php                           │
         │  - mail_utils.php                            │
         └───────────┬────────────────────────────────────┘
                     │
         ┌───────────┴──────────┐
         │   Database (MySQL)   │
         │  - 23 tables         │
         │  - Transactions      │
         └──────────────────────┘
```

### Structure des Répertoires

```
simweb/
├── admin/                    # Pages d'administration
│   ├── admin_aeroport.php
│   ├── admin_surfaces.php   # Gestion SURFACES (codes de surface des pistes)
│   ├── admin_flotte.php
│   ├── admin_missions.php
│   └── ...
├── api/                      # API REST pour SimAddon
│   ├── api_import_vol_direct.php      # Import vol ACARS
│   ├── api_getFlotte.php              # Récupération flotte
│   ├── api_check_reservation.php      # Vérif réservation
│   └── ...                            # 15 endpoints au total
├── assets/
│   ├── acars/               # Documentation SimAddon
│   └── images/              # Logos, images
├── css/
│   └── styles.css           # Feuilles de style globales
├── includes/                # Modules PHP critiques
│   ├── db_connect.php       # Connexion BDD
│   ├── config.php           # Configuration générale
│   ├── require_login.php    # Authentification
│   ├── require_admin.php    # Vérification admin
│   ├── header.php / footer.php
│   ├── menu_logged.php / menu_guest.php
│   ├── fonctions_importer_vol.php    # Logique import vol
│   ├── fonctions_fret.php            # Fret minimum des aéroports (cron et menu super-admin)
│   ├── fonctions_financieres.php     # Gestion finances
│   ├── calcul_cout.php               # Calculs métier
│   ├── mail_utils.php                # Envoi emails
│   ├── log_func.php                  # Logging
│   ├── tokens.php                    # Gestion tokens ACARS
│   └── PHPMailer/                    # Lib email
├── install/                 # Installateur web
│   ├── index.php
│   ├── steps/              # Étapes installation
│   └── sql_database/       # Scripts SQL
├── lang/                    # Traductions (i18n)
│   ├── fr.php              # 944 clés de traduction
│   ├── en.php
│   ├── es.php
│   └── check_keys.php      # Vérif cohérence
├── pages/                   # Pages publiques/pilotes
│   ├── flights.php
│   ├── stats.php
│   ├── mon_compte.php
│   ├── saisie_manuelle.php
│   ├── missions/           # Sous-dossier missions
│   └── doc_scripts/        # Documentation intégrée
├── scripts/                 # Scripts automatisés
│   ├── assurance_mensuelle.php
│   ├── paiement_salaires_pilotes.php
│   ├── update_fret.php
│   ├── expire_reservations.php
│   └── logs/               # Logs des scripts
├── index.php               # Page d'accueil
├── login.php / logout.php
├── live_flights.php
└── lang.php                # Gestionnaire de langue
```

### Flux de Données Critiques

#### 1. Import d'un Vol ACARS
```
SimAddon (MSFS / X-Plane)
    ↓ POST /api/api_import_vol_direct.php
    ├─ Authentification (token)
    ├─ Validation données (callsign, immat, ICAO, fuel, payload)
    ├─ Détection doublons (fonctions_importer_vol.php)
    ├─ Calcul distance (haversine)
    ├─ Calcul coût vol (calcul_cout.php)
    ├─ Mise à jour fret (départ/arrivée)
    ├─ Mise à jour flotte (fuel, localisation)
    ├─ Enregistrement carnet vol (CARNET_DE_VOL_GENERAL)
    ├─ Enregistrement trace GPS (TRACE_GPS)
    ├─ Mise à jour finances (finances_recettes)
    ├─ Application usure (basée sur note vol)
    ├─ Envoi mail récapitulatif (avec retry SMTP)
    └─ Logs détaillés (scripts/logs/importer_vol_direct.log)
```

#### 2. Réservation d'Avion
```
Pilote → pages/reserver_ligne.php
    ↓
    ├─ Vérification disponibilité (RESERVATIONS)
    ├─ Vérification localisation avion (FLOTTE)
    ├─ Création réservation (expires_at = NOW() + 24h)
    ├─ Redirection du pilote d'abord (session_write_close, fastcgi_finish_request) : les mails partent ensuite, sans faire attendre la page
    ├─ Mail à l'admin (HTML + version texte, mailReservationContenu(), log scripts/logs/reservations.log ; un échec du mail n'annule jamais la réservation)
    ├─ Mail au pilote dans sa langue (PILOTES.langue), sauf case décochée dans « Mon Compte » (PILOTES.mails_actifs = 0) ; mailReservationPiloteContenu(), 3 essais, 30 s au plus
    ├─ API accessible via api_check_reservation.php
    └─ Expiration auto via scripts/expire_reservations.php (cron daily)
```

---

## 🗄️ Structure de la Base de Données

### Schéma Global (22 Tables)

```sql
-- Tables principales
PILOTES                    -- Utilisateurs/pilotes
FLOTTE                     -- Avions de la compagnie
FLEET_TYPE                 -- Types d'appareils (configs)
MISSIONS                   -- Missions disponibles
GRADES                     -- Système de grades/promotions
AEROPORTS                  -- Aéroports avec fret dynamique
PISTES                     -- Pistes des aéroports (longueur_m en mètres, surface = code SURFACES, FK vers AEROPORTS + FK surface vers SURFACES, UNIQUE(aeroport_ident, designation))
SURFACES                   -- Codes canoniques de surface de piste (ASPH, CONC, GRVL, TURF, ...), une entrée par surface ; PISTES.surface ne contient que ces codes (FK)
CARNET_DE_VOL_GENERAL      -- Historique de tous les vols

-- Tables financières
BALANCE_COMMERCIALE        -- Balance globale VA
finances_recettes          -- Recettes détaillées
finances_depenses          -- Dépenses détaillées
SALAIRES                   -- Historique paie pilotes

-- Tables de réservation
RESERVATIONS               -- Réservations d'avions actives
LIGNES_REGULIERES          -- Lignes régulières (routes)
TYPE_LIGNE                 -- Classification lignes

-- Tables techniques
simaddon_tokens            -- Tokens auth SimAddon
TRACE_GPS                  -- Traces GPS des vols
Live_FLIGHTS               -- Vols en cours (temps réel)
VOLS_REJETES               -- Vols rejetés (audit)

-- Tables système
VARIABLES_CONFIG           -- Variables métier configurables
password_resets            -- Reset mot de passe
verifications_email        -- Jeton de confirmation du compte (une ligne par compte en attente, migration 016)
rate_limits                -- Protection brute-force
-- La date de dernière maj des aéroports n'est plus dans une table dédiée :
-- elle est stockée dans VARIABLES_CONFIG (cle 'aeroports_last_admin_update').
```

### Tables Détaillées

#### PILOTES
```sql
CREATE TABLE PILOTES (
  id INT PRIMARY KEY AUTO_INCREMENT,
  callsign VARCHAR(20) UNIQUE NOT NULL,      -- Identifiant unique pilote
  nom VARCHAR(100),
  prenom VARCHAR(100),
  email VARCHAR(255) UNIQUE NOT NULL,
  password VARCHAR(255) NOT NULL,            -- Hash bcrypt
  grade_id INT,                              -- FK → GRADES
  heures_vol_total DECIMAL(10,2) DEFAULT 0,  -- Cumul heures
  salaire_cumule DECIMAL(15,2) DEFAULT 0,    -- Cumul salaires perçus
  niveau_admin TINYINT DEFAULT 0,            -- 0=pilote, 1=admin, 2=superadmin
  actif TINYINT DEFAULT 1,                   -- 1 = utilisable ; 0 = en attente de confirmation du mail (ligne dans verifications_email) ou désactivé par l'admin
  date_inscription DATETIME DEFAULT CURRENT_TIMESTAMP,
  langue CHAR(2) NOT NULL DEFAULT 'fr',      -- fr|en|es : langue des mails (migration 015), suit le choix du drapeau sur le site
  mails_actifs TINYINT(1) NOT NULL DEFAULT 1, -- 0 = mails de réservation et de vol coupés (case « Mon Compte ») ; salaire et promotion partent toujours
  created_at TIMESTAMP,
  updated_at TIMESTAMP,
  INDEX idx_callsign (callsign),
  INDEX idx_email (email),
  FOREIGN KEY (grade_id) REFERENCES GRADES(id)
);
```

#### FLOTTE
```sql
CREATE TABLE FLOTTE (
  id INT PRIMARY KEY AUTO_INCREMENT,
  immat VARCHAR(20) UNIQUE NOT NULL,         -- F-ABCD, N12345
  type_id INT NOT NULL,                      -- FK → FLEET_TYPE
  localisation VARCHAR(10),                  -- Code ICAO actuel
  fuel_actuel INT DEFAULT 0,                 -- Kg restants
  etat INT DEFAULT 100,                      -- Usure (100% = neuf)
  actif TINYINT DEFAULT 1,                   -- Avion disponible ?
  prix_achat DECIMAL(15,2),                  -- Prix d'achat initial
  date_achat DATE,
  assurance_mensuelle DECIMAL(10,2),         -- Coût assurance/mois
  credit_mensuel DECIMAL(10,2) DEFAULT 0,    -- Mensualité crédit
  nb_mensualites_restantes INT DEFAULT 0,    -- Crédit en cours
  INDEX idx_immat (immat),
  INDEX idx_localisation (localisation),
  INDEX idx_type (type_id),
  FOREIGN KEY (type_id) REFERENCES FLEET_TYPE(id)
);
```

#### CARNET_DE_VOL_GENERAL
```sql
CREATE TABLE CARNET_DE_VOL_GENERAL (
  id INT PRIMARY KEY AUTO_INCREMENT,
  date_vol DATE NOT NULL,
  pilote_id INT NOT NULL,                    -- FK → PILOTES
  appareil_id INT NOT NULL,                  -- FK → FLOTTE
  depart VARCHAR(10) NOT NULL,               -- Code ICAO
  destination VARCHAR(10) NOT NULL,          -- Code ICAO
  fuel_depart DECIMAL(10,2),                 -- Kg départ
  fuel_arrivee DECIMAL(10,2),                -- Kg arrivée
  payload DECIMAL(10,2),                     -- Kg fret
  heure_depart TIME,                         -- HH:MM:SS
  heure_arrivee TIME,                        -- HH:MM:SS
  temps_vol TIME,                            -- Durée effective
  mission_id INT,                            -- FK → MISSIONS
  pirep_maintenance TEXT,                    -- Commentaire pilote
  note_du_vol INT,                           -- 1-10 (qualité vol)
  cout_vol DECIMAL(15,2),                    -- Revenu net (peut être négatif)
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  INDEX idx_pilote (pilote_id),
  INDEX idx_date (date_vol),
  INDEX idx_appareil (appareil_id),
  FOREIGN KEY (pilote_id) REFERENCES PILOTES(id),
  FOREIGN KEY (appareil_id) REFERENCES FLOTTE(id),
  FOREIGN KEY (mission_id) REFERENCES MISSIONS(id)
);
```

#### finances_recettes / finances_depenses
```sql
CREATE TABLE finances_recettes (
  id INT PRIMARY KEY AUTO_INCREMENT,
  date_operation DATETIME DEFAULT CURRENT_TIMESTAMP,
  type VARCHAR(50),                          -- 'vol', 'vente_avion', etc.
  montant DECIMAL(15,2) NOT NULL,
  reference_id INT,                          -- ID vol, avion, etc.
  reference_type VARCHAR(50),                -- Type référence
  commentaire TEXT,
  INDEX idx_date (date_operation),
  INDEX idx_type (type)
);

-- Idem pour finances_depenses (assurance, salaires, achat avion...)
```

#### simaddon_tokens
```sql
CREATE TABLE simaddon_tokens (
  id INT PRIMARY KEY AUTO_INCREMENT,
  pilote_id INT NOT NULL,                    -- FK → PILOTES
  token VARCHAR(64) UNIQUE NOT NULL,         -- SHA-256 unique
  created_at DATETIME DEFAULT CURRENT_TIMESTAMP,
  expires_at DATETIME,                       -- NULL = jamais expire
  last_used_at DATETIME,                     -- Dernière utilisation
  INDEX idx_token (token),
  INDEX idx_pilote (pilote_id),
  FOREIGN KEY (pilote_id) REFERENCES PILOTES(id) ON DELETE CASCADE
);
```

#### VARIABLES_CONFIG
```sql
CREATE TABLE VARIABLES_CONFIG (
  id INT PRIMARY KEY AUTO_INCREMENT,
  cle VARCHAR(100) UNIQUE NOT NULL,          -- nom_variable
  valeur TEXT,                               -- Valeur (peut être JSON)
  description TEXT,                          -- Documentation
  type VARCHAR(20) DEFAULT 'string',         -- string|int|float|bool
  updated_at TIMESTAMP
);

-- Exemples de variables :
-- prix_litre_essence: 0.88  (prix au kg malgré le nom historique, M-12)
-- assurance_base_mois: 500
-- salaire_base_heure: 50
-- etc.
```

### Relations Principales

```
PILOTES (1) ──── (N) CARNET_DE_VOL_GENERAL
   │                      │
   │ (1)                  │ (N)
   │                      │
   └──── (1) GRADES       │
                          │ (1)
                          │
                  FLOTTE ─┘
                    │ (1)
                    │
                    └─── (N) FLEET_TYPE
```

---

## 🔌 API REST

### Endpoints Disponibles

Tous les endpoints sont dans le dossier `api/` et retournent du JSON.

#### 1. **api_import_vol_direct.php** (CRITIQUE)
**Méthode :** POST  
**Auth :** Token SimAddon requis  
**Fonction :** Import d'un vol ACARS complet

**Paramètres POST :**
```php
[
  'callsign'         => 'SKY0014',           // REQUIS
  'immatriculation'  => 'F-GNSS',            // REQUIS
  'departure_icao'   => 'LFLL',              // REQUIS
  'departure_fuel'   => '750',               // REQUIS (kg)
  'departure_time'   => '2025-12-21T08:13',  // REQUIS (ISO 8601)
  'arrival_icao'     => 'LFST',              // REQUIS
  'arrival_fuel'     => '479',               // REQUIS (kg)
  'arrival_time'     => '2025-12-21T09:40',  // REQUIS
  'payload'          => '622',               // REQUIS (kg)
  'note_du_vol'      => '9',                 // REQUIS (1-10)
  'mission'          => 'VOLLIBRE',          // REQUIS
  'commentaire'      => 'Vol parfait',       // OPTIONNEL
  'tracegps'         => 'base64_encoded'     // OPTIONNEL (trace GPS)
]
```

**Réponse succès :**
```json
{
  "status": "success",
  "message": "Vol importé avec succès",
  "vol_id": 38195,
  "cout_vol": -267.85
}
```

**Réponse erreur :**
```json
{
  "status": "error",
  "message": "Pilote 'SKY9999' introuvable dans PILOTES."
}
```

**Contrôles effectués :**
1. Token valide et non expiré
2. Pilote existe et actif
3. Avion existe et actif
4. Codes ICAO valides
5. Fuel départ et conso ≠ 0 (une arrivée à 0 est acceptée : crash, panne sèche, depuis le 16/12/2026)
6. Note entre 1 et 10
7. **Détection doublon** (même pilote, route, payload, fuel, mission - NOTE EXCLUE)

**Traitements :**
1. Déduction fret départ (AEROPORTS)
2. Ajout fret arrivée (AEROPORTS), sauf crash (note 1) : le fret parti est perdu
3. Calcul distance (formule haversine)
4. Calcul coût vol (via `calculerRevenuNetVol()`)
5. Insertion CARNET_DE_VOL_GENERAL
6. Insertion TRACE_GPS (si fournie)
7. Mise à jour FLOTTE (fuel, localisation)
8. Mise à jour finances_recettes
9. Application usure (via `deduireUsure()`)
10. Envoi mail récap (avec retry mécanism 5 tentatives)

#### 2. **api_check_reservation.php**
**Méthode :** POST  
**Auth :** Token SimAddon  
**Fonction :** Vérifie si le pilote a une réservation active

**Paramètres :**
```json
{
  "callsign": "SKY0014"
}
```

**Réponse :**
```json
{
  "reserved": true,
  "immat": "F-GNSS",
  "expires_at": "2025-12-23 15:30:00"
}
```

#### 3. **api_getFlotte.php**
**Méthode :** GET  
**Auth :** Token  
**Fonction :** Liste la flotte disponible

**Paramètre optionnel :**
- `mission` : libellé d'une mission → ne retourne que les appareils actifs dont le type (`FLEET_TYPE.type`) est dans `MISSIONS.types_autorises` (`*` = tous ; mission inconnue = aucun filtre). Côté ACARS (SimAddon) : rappeler cet endpoint à chaque changement de mission pour recharger la liste des immatriculations autorisées.

**Réponse :**
```json
{
  "flotte": [
    {
      "id": 12,
      "immat": "F-GNSS",
      "type": "Cessna 172",
      "localisation": "LFLL",
      "fuel_actuel": 479,
      "etat": 86
    }
  ]
}
```

#### 4. **api_getMissions.php**
**Méthode :** GET  
**Auth :** Token  
**Fonction :** Liste missions actives

**Paramètre optionnel :**
- `type` : catégorie d'appareil (`FLEET_TYPE.type`) → uniquement les missions compatibles (`MISSIONS.types_autorises`, `*` = toutes)

#### 5. **api_getAirports.php**
**Méthode :** GET  
**Auth :** Token  
**Fonction :** Liste aéroports avec fret ; chaque aéroport inclut `pistes` (`id`, `designation`, `longueur_m` en mètres, `surface`, `surface_code` en alias) issu de la table PISTES, **sérialisé comme une chaîne JSON** (le client SimAddon deserialize en `List<Dictionary<string,string>>` : toute valeur non scalaire fait planter le parse), plus les champs legacy `Piste` / `Longueur_de_piste` (ft) / `Type_de_piste` reconstruits depuis PISTES

**Paramètres optionnels :**
- `search`: Filtre par nom/ICAO
- `limit`: Nombre max résultats

#### 6. **api_update_status.php**
**Méthode :** POST  
**Auth :** Token  
**Fonction :** MAJ statut vol en cours (temps réel)

#### 7. **api_live_flights.php**
**Méthode :** GET  
**Auth :** Aucune (public)  
**Fonction :** Récupère vols en cours pour affichage

### Authentification API

**Mécanisme :** Token Bearer dans header ou query string

**Génération token :**
```php
// Dans includes/tokens.php
function generateToken($pilote_id) {
    $token = bin2hex(random_bytes(32)); // 64 caractères hex
    // Insertion dans simaddon_tokens
    // Retourne $token
}
```

**Validation token :**
```php
function validateToken($token) {
    // SELECT pilote_id FROM simaddon_tokens 
    // WHERE token = ? AND (expires_at IS NULL OR expires_at > NOW())
    // Mise à jour last_used_at
    // Retourne pilote_id ou false
}
```

**Utilisation :**
```
POST /api/api_import_vol_direct.php
Header: Authorization: Bearer abc123def456...
OU
POST /api/api_import_vol_direct.php?token=abc123def456...
```

---

## 🔐 Système d'Authentification

### Niveaux d'Accès

```php
// Dans PILOTES.niveau_admin
0 = Pilote standard (accès pages publiques uniquement)
1 = Admin (accès panneau admin, gestion flotte/missions/pilotes)
2 = Super Admin (+ accès variables config, types appareils)
```

### Fichiers de Protection

#### require_login.php
```php
<?php
session_start();
if (!isset($_SESSION['user_id'])) {
    header('Location: /login.php');
    exit;
}
// Récupération infos pilote depuis BDD
$_SESSION['callsign'], $_SESSION['niveau_admin'], etc.
```

#### require_admin.php
```php
<?php
require_once 'require_login.php';
if ($_SESSION['niveau_admin'] < 1) {
    header('Location: /index.php');
    exit;
}
```

### Flux de Connexion

```
login.php (formulaire)
    ↓ POST
    ├─ Rate limiting (5 tentatives/5 min par IP via rate_limits, compteur effacé après une connexion réussie)
    ├─ SELECT * FROM PILOTES WHERE callsign = ?   (actif <> 1 : jamais de session ; bon mot de passe + ligne dans verifications_email → « adresse pas encore confirmée » et lien de renvoi, sinon erreur générale)
    ├─ si actif = 1 : password_verify($input, $hash_bdd)
    ├─ Si OK: Création session
    │   ├─ $_SESSION['user_id'] = $pilote['id']
    │   ├─ $_SESSION['callsign'] = $pilote['callsign']
    │   ├─ $_SESSION['niveau_admin'] = $pilote['niveau_admin']
    │   └─ Redirection index.php
    └─ Si KO: Message erreur + increment rate_limit
```

### Sécurité Mots de Passe

```php
// Création compte (register.php)
$hash = password_hash($password, PASSWORD_BCRYPT, ['cost' => 12]);

// Vérification
if (password_verify($input_password, $stored_hash)) {
    // OK
}
```

### Confirmation de l'adresse mail à l'inscription (G-17, 22/12/2026)

Un pilote qui s'inscrit (`pages/register.php`) est créé avec `PILOTES.actif = 0` : tout ce qui filtre sur `actif = 1` l'ignore (connexion, liste des pilotes `pages/pilotes.php`, saisie manuelle, salaires, rapport de grades). Deux listes de callsigns ne filtrent pas sur `actif` mais excluent les comptes qui ont une ligne dans `verifications_email` : `api/api_getCallsigns.php` et le filtre pilote de `pages/comparer_vols.php` (elles lisent la table : migration 016 jouée avant le code). Aucune session n'est ouverte. Il reçoit un mail (`mailVerificationContenu()`, langue du site à l'inscription) avec un lien `pages/verifier_email.php?token=...` valable 48 h.

- **Table `verifications_email`** (migration 016) : une ligne par compte en attente (`pilote_id` unique, `token_hash` = SHA-256 du jeton, `expires_at` calculé par la base, `ON DELETE CASCADE` vers `PILOTES`). Le jeton n'est jamais stocké en clair. Un compte `actif = 0` **avec** une ligne ici est « en attente de confirmation » ; sans ligne, il est « désactivé par l'admin ».
- **Le lien ouvre une page (GET) qui ne change rien** : c'est le bouton « Confirmer » (POST) qui passe le compte à `actif = 1`, supprime la ligne de jeton, puis envoie le mail à l'admin et le mail de bienvenue (avant : à l'inscription). Un scanner de liens ne confirme donc pas à la place du pilote. Pas de connexion automatique.
- **Connexion** (`login.php`) : un compte en attente qui donne le bon mot de passe reçoit « adresse pas encore confirmée » + lien de renvoi ; toute autre erreur reste « Login ou mot de passe incorrect ».
- **Renvoi** (`pages/renvoyer_verification.php`) : message identique que l'adresse ait un compte en attente ou non ; 3 demandes / 5 min par IP (action `verif_renvoi`), 20 demandes / heure pour tout le site (action `verif_renvoi_global`, comptées que l'adresse ait un compte en attente ou non ; refus : message `mail_error_closed`, 23/12/2026) et 2 minutes entre deux mails pour un même compte ; le nouveau lien remplace l'ancien.
- **Nettoyage** (`verif_nettoyer()`, à chaque inscription et renvoi, sans cron) : suppression des comptes jamais confirmés dont le lien a expiré depuis 5 jours (7 jours en tout), seulement s'ils n'ont ni vol, ni salaire, ni réservation et ne sont pas administrateurs ; un compte à la fois (une clé étrangère qui bloque l'un n'empêche pas les autres). Une adresse dont le lien est **encore valable** n'est jamais reprise (sinon un tiers pourrait supprimer le compte en attente d'un autre) : l'inscription est refusée avec « attend sa confirmation, demandez un nouveau lien ». Avec un lien expiré, la même adresse qui se réinscrit remplace son compte. L'indicatif d'un compte en attente reste retenu jusqu'à la purge à 7 jours.
- **Piège à robots** (formulaire d'inscription) : champ caché `site_web` (rempli : même page qu'un succès, rien n'est créé) et jeton signé `t_form` (HMAC, `includes/verification_email.php`) : formulaire sans jeton, envoyé moins de 3 s après son affichage ou affiché depuis plus de 12 h : refusé. Les refus comptent dans la limite de 5 envois / heure / IP, pas dans le plafond du site.
- **Admin** (`admin_gestion_pilotes.php`) : fiche d'un compte en attente avec « Valider sans mail » et « Renvoyer le lien » ; cocher « Actif » valide aussi le compte (la ligne de jeton est supprimée).
- Mails par inscription : 1 à l'inscription (confirmation), puis 2 à la confirmation (admin, bienvenue). La validation à la main (bouton ou case « Actif ») n'envoie ni mail à l'admin ni mail de bienvenue. Le renvoi par l'admin n'a ni limite d'IP ni délai de 2 minutes ; si l'admin change l'adresse d'un compte en attente, un nouveau lien part vers la nouvelle adresse. Un compte désactivé par l'admin (sans ligne de jeton) n'a pas ces boutons.
- Limites connues : la clé de signature du formulaire d'inscription dérive de `DB_PASS` et `DB_NAME` (sans risque tant que le mot de passe de la base est fort) ; le jeton du formulaire est rejouable pendant 12 h (le piège n'arrête que les robots simples, le frein réel est la limite de 5 envois par heure par IP) ; deux renvois à 2 minutes d'écart par un tiers peuvent invalider le lien que le pilote vient de recevoir (le pilote en demande un autre). Les plafonds de 20 demandes / heure pour tout le site (mot de passe oublié, renvoi du lien) peuvent être atteints par une seule IP (3 demandes / 5 min) : tant qu'ils sont atteints (1 h au plus), personne ne peut demander de mail ; les comptes des pilotes ne sont pas touchés. Accepté pour protéger le quota de mails d'OVH ; en cas de plainte, regarder `rate_limits` (actions `*_global`).
- Logs : `scripts/logs/inscriptions.log` (inscription et confirmation avec IP, refus du piège, mails).

### Reset Mot de Passe

**Table :** `password_resets`

```sql
CREATE TABLE password_resets (
  id INT PRIMARY KEY AUTO_INCREMENT,
  email VARCHAR(255) NOT NULL,
  token VARCHAR(64) UNIQUE NOT NULL,      -- Unique random token
  expires_at DATETIME NOT NULL,           -- Valide 1h
  created_at DATETIME DEFAULT CURRENT_TIMESTAMP
);
```

**Flux :**
1. Pilote demande reset (forgot_password.php). Limites : 3 demandes / 5 min par IP, 20 / heure pour tout le site (action `forgot_global`, comptée à chaque demande, adresse connue ou non ; refus : message `mail_error_closed`, 23/12/2026). La réponse est la même que l'adresse ait un compte ou non (« Si un compte existe pour cette adresse… », 09/12/2026) : la page ne permet plus de savoir qui est inscrit. Seul un échec d'envoi du mail ou un plafond atteint affiche un message d'erreur.
2. Un mail par adresse et par 2 minutes (23/12/2026) : si `password_resets` contient déjà un lien de cette adresse créé il y a moins de 2 minutes (`expires_at` > maintenant + 1 h − 2 min), même message neutre, aucun nouveau lien ni mail. Sinon, génération d'un token unique (expire dans 1h). Un nouveau lien ne remplace pas l'ancien, qui reste valable jusqu'à son expiration (différence avec le renvoi de confirmation).
3. Envoi email (HTML dans la langue du visiteur, `mailMotDePasseContenu()`) avec lien `/pages/reset_password.php?token=...`. Si l'envoi échoue, le lien est supprimé : le visiteur peut réessayer tout de suite, sans attendre les 2 minutes.
4. Validation token + nouveau mot de passe
5. Suppression token de la table

---

## 💰 Moteur de Calcul Financier

### Fonction Principale : calculerRevenuNetVol()

**Fichier :** `includes/calcul_cout.php`

**Signature :**
```php
function calculerRevenuNetVol(
    $payload,              // kg fret
    $temps_vol,            // HH:MM:SS
    $distance,             // NM (nautical miles)
    $majoration_mission,   // Coefficient (1.0 à 2.0)
    $carburant,            // Kg consommés (unité envoyée par SimAddon)
    $note,                 // Note vol (1-10)
    $cout_horaire,         // EUR/heure (depuis FLEET_TYPE)
    $immat                 // Immatriculation avion
): float
```

**Algorithme Complet :**

```php
// 1. Conversion temps vol en heures décimales
[$h, $m, $s] = explode(':', $temps_vol);
$heures = $h + ($m / 60) + ($s / 3600);  // Ex: 01:27:00 = 1.45h

// 2. Coefficient de note (pénalité si mauvais vol)
$coef_note = [
    1 => 3.0,    // Crash catastrophique
    2 => 2.5,
    3 => 2.0,
    4 => 1.5,
    5 => 1.2,
    6 => 1.0,
    7 => 0.9,
    8 => 0.8,
    9 => 0.7,
    10 => 0.5   // Vol parfait
][$note];

// 3. Prix au kg selon catégorie appareil
$type_appareil = getCategorieAppareil($immat); // 'Monomoteur', 'Bimoteur', 'Turboprop', 'Jet'
$prix_kg_fret = [
    'Monomoteur' => 5,    // EUR/kg/1000NM
    'Bimoteur'   => 8,
    'Turboprop'  => 12,
    'Jet'        => 20
][$type_appareil];

// 4. Bonus distance courte (< 50 NM)
$bonus_distance = ($distance < 50) ? 1.5 : 1.0;

// 5. CALCUL REVENU BRUT
$revenu_brut = ($payload * $prix_kg_fret * $distance * $majoration_mission * $bonus_distance) / 1000;
// Exemple: 622kg * 8EUR/kg * 198NM * 1.0 * 1.0 / 1000 = 985.63 EUR

// 6. CALCUL COUTS
$prix_litre_essence = getVariableConfig('prix_litre_essence'); // 0.88 EUR par kg (nom historique)
$cout_carburant = $carburant * $prix_litre_essence;
// Exemple: 271 kg * 0.88 = 238.48 EUR

$cout_appareil = $cout_horaire * $heures * $coef_note;
// Exemple: 1000 EUR/h * 1.45h * 0.7 = 1015 EUR

// 7. REVENU NET
$revenu_net = $revenu_brut - ($cout_carburant + $cout_appareil);
// Exemple: 985.63 - (238.48 + 1015) = -267.85 EUR (PERTE)

return round($revenu_net, 2);
```

**Cas d'Usage :**

| Scénario | Résultat |
|----------|----------|
| Vol court (< 50 NM), payload faible, note 10 | Léger profit |
| Vol long (> 500 NM), payload élevé, note 9-10 | Profit important |
| Vol moyen, payload moyen, note < 7 | Perte (coef_note trop élevé) |
| Crash (note 1-3) | Perte importante |

### Usure des Avions

**Fonction :** `deduireUsure($immat, $note, $logFile)`

**Algorithme :**
```php
// Récupération état actuel
$etat_actuel = // SELECT etat FROM FLOTTE WHERE immat = ?

// Calcul usure basée sur note
$usure = match($note) {
    10 => 1,    // Vol parfait : -1%
    9  => 3,    // Bon vol : -3%
    8  => 5,    // Vol correct : -5%
    7  => 7,
    6  => 10,
    5  => 15,
    4  => 20,
    3  => 30,   // Mauvais vol : -30%
    2  => 40,
    1  => 50    // Crash : -50%
};

$nouvel_etat = max(0, $etat_actuel - $usure);

// UPDATE FLOTTE SET etat = ? WHERE immat = ?
```

**Maintenance :**
- Les avions < 50% d'état deviennent inutilisables (actif=0)
- Maintenance manuelle via panel admin
- Script mensuel `scripts/maintenance.php` peut désactiver auto les avions trop usés

---

## ⚙️ Scripts Automatisés

### Vue d'Ensemble

Scripts de `scripts/` à exécuter via CRON (liste partielle) :

| Script | Fréquence | Fonction | Log |
|--------|-----------|----------|-----|
| `assurance_mensuelle.php` | 1/mois (1er à 1h) | Facture assurance tous avions | `logs/assurance_mensuelle.log` |
| `credit_mensualite.php` | 1/mois (1er à 2h) | Prélève mensualités crédits | `logs/credit_mensualite.log` |
| `paiement_salaires_pilotes.php` | 1/mois (1er à 3h) | Paie salaires pilotes | `logs/paiement_salaires.log` |
| `promotion_grades_pilotes.php` | 1/mois (chez OVH : le 2 à 08:03, vu dans les logs de 12/2026) | Promeut pilotes si heures suffisantes | `logs/promotion_grades.log` |
| `maintenance.php` | 1/mois (1er à 5h) | Désactive avions trop usés | `logs/maintenance.log` |
| `update_fret.php` | 1/semaine (vendredi 4h) | Ajoute 1 à 100 kg de fret par aéroport, minimum 200 000 kg | `logs/update_fret.log` |
| `expire_reservations.php` | 1/jour (2h) | Annule réservations expirées | `logs/expire_reservations.log` |
| `rotate_logs.php` | 1/mois (1er, 04:14 en prod) | Range chaque mois écoulé des logs dans `logs/logs_AAAA-MM.zip`, garde chaque archive environ 30 jours | `logs/rotate_logs.log` |

### Détail des Scripts

#### 1. assurance_mensuelle.php

**Fonction :** Prélève l'assurance mensuelle de tous les avions actifs

**Algorithme :**
```php
// Pour chaque avion actif
$avions = SELECT * FROM FLOTTE WHERE actif = 1;

foreach ($avions as $avion) {
    $montant = $avion['assurance_mensuelle'];
    
    // Insertion dépense
    INSERT INTO finances_depenses (
        type = 'assurance',
        montant = $montant,
        reference_id = $avion['id'],
        commentaire = 'Assurance mensuelle ' . $avion['immat']
    );
    
    // MAJ balance
    mettreAJourBalance(-$montant);
}

// Envoi mail récap admin
```

**CRON :**
```bash
0 1 1 * * php /var/www/scripts/assurance_mensuelle.php
```

#### 2. paiement_salaires_pilotes.php

**Fonction :** Calcule et paie les salaires mensuels des pilotes

**Algorithme :**
```php
// Pour chaque pilote actif
$pilotes = SELECT * FROM PILOTES WHERE actif = 1;

foreach ($pilotes as $pilote) {
    // 1. Calcul heures du mois dernier
    $heures_mois = SELECT SUM(TIME_TO_SEC(temps_vol))/3600 
                   FROM CARNET_DE_VOL_GENERAL 
                   WHERE pilote_id = ? 
                   AND MONTH(date_vol) = MONTH(NOW() - INTERVAL 1 MONTH);
    
    // 2. Récupération salaire horaire du grade
    $salaire_horaire = SELECT salaire_horaire FROM GRADES WHERE id = $pilote['grade_id'];
    
    // 3. Calcul salaire total
    $salaire_total = $heures_mois * $salaire_horaire;
    
    // 4. Enregistrement
    INSERT INTO SALAIRES (pilote_id, montant, mois, annee, heures_vol);
    
    // 5. MAJ cumul pilote
    UPDATE PILOTES SET salaire_cumule = salaire_cumule + $salaire_total WHERE id = ?;
    
    // 6. Enregistrement dépense
    INSERT INTO finances_depenses (type='salaire', montant=$salaire_total);
    
    // 7. Envoi mail au pilote avec détail
    sendMail($pilote['email'], "Salaire mensuel", "Vous avez perçu $salaire_total EUR...");
}

// Mail récap admin avec total
```

#### 3. update_fret.php

**Fonction :** Ajoute fret aléatoire aux aéroports (simulation économie)

**Algorithme :**
```php
$aeroports = SELECT * FROM AEROPORTS;

foreach ($aeroports as $aeroport) {
    // Fret aléatoire entre 1 et 100 kg ; 200 000 kg au minimum après le passage (11/12/2026)
    $fret_ajoute = random_int(1, 100);
    
    UPDATE AEROPORTS 
    SET fret = max(fret + $fret_ajoute, 200000),
        last_update = NOW()
    WHERE ident = $aeroport['ident'];
}

// Log détaillé du nombre d'aéroports mis à jour
```

#### 4. expire_reservations.php

**Fonction :** Supprime les réservations expirées (> 24h)

**Algorithme :**
```php
// Réservations expirées
$expired = SELECT * FROM RESERVATIONS WHERE expires_at < NOW();

foreach ($expired as $reservation) {
    logMsg("Expiration réservation ID " . $reservation['id'] . 
           " pour " . $reservation['callsign']);
    
    DELETE FROM RESERVATIONS WHERE id = $reservation['id'];
    
    // Optionnel: Mail au pilote
    sendMail($email, "Réservation expirée", "Votre réservation de ...");
}
```

### Configuration CRON

**Exemple complet (Linux) :**
```bash
# Éditer crontab
crontab -e

# Ajouter :
# Scripts mensuels (1er du mois)
0 1 1 * * /usr/bin/php /var/www/html/scripts/assurance_mensuelle.php
0 2 1 * * /usr/bin/php /var/www/html/scripts/credit_mensualite.php
0 3 1 * * /usr/bin/php /var/www/html/scripts/paiement_salaires_pilotes.php
0 4 1 * * /usr/bin/php /var/www/html/scripts/promotion_grades_pilotes.php
0 5 1 * * /usr/bin/php /var/www/html/scripts/maintenance.php
14 4 1 * * /usr/bin/php /var/www/html/scripts/rotate_logs.php

# Script hebdomadaire (vendredi 4h)
0 4 * * 5 /usr/bin/php /var/www/html/scripts/update_fret.php

# Script quotidien (2h)
0 2 * * * /usr/bin/php /var/www/html/scripts/expire_reservations.php
```

**Windows Task Scheduler :**
- Créer tâche planifiée
- Programme : `C:\php\php.exe`
- Arguments : `C:\wamp64\www\scripts\assurance_mensuelle.php`
- Déclencheur : Mensuel, 1er du mois, 01:00

---

## 📝 Gestion des Logs

### Fichiers de Logs

**Emplacement :** `scripts/logs/`

| Fichier | Usage |
|---------|-------|
| `importer_vol_direct.log` | Import vols ACARS (API), critique |
| `importer_vol_manual.log` | Import vols manuels (page) |
| `assurance_mensuelle.log` | Script assurance |
| `paiement_salaires.log` | Script salaires |
| `credit_mensualite.log` | Script crédit |
| `promotion_grades.log` | Script promotions |
| `maintenance.log` | Script maintenance |
| `update_fret.log` | Script fret |
| `expire_reservations.log` | Script réservations |
| `login.log` | Connexions et déconnexions |
| `tokens.log` | Contrôle des jetons SimAddon |
| `garde_origine.log` | Formulaires refusés car envoyés depuis un autre site (`includes/garde_origine.php`) : page, schéma et hôte de l'origine, hôte du site, indicatif si connecté ; ni IP, ni chemin, ni paramètres |
| `rotate_logs.log` | Rotation elle-même (jamais archivé) |

Tous les `.log` de `scripts/logs/` sauf `rotate_logs.log` sont découpés chaque mois (voir « Rotation des Logs »). `includes/logs/calcul_cout.log` n'est pas dans ce dossier et n'est pas tourné.

### Fonction logMsg()

**Fichier :** `includes/log_func.php`

```php
function logMsg($message, $logFile = null) {
    if ($logFile === null) {
        $logFile = __DIR__ . '/../scripts/logs/general.log';
    }
    
    $timestamp = date('Y-m-d H:i:s');
    $line = "[$timestamp] $message\n";
    
    file_put_contents($logFile, $line, FILE_APPEND | LOCK_EX);
}
```

**Usage :**
```php
logMsg("[api_import_vol_direct] ✅ Vol traité avec succès (callsign: SKY0014)", $logFile);
```

### Format des Logs

**Standard :**
```
2025-12-21 09:54:05 [module] Message détaillé
2025-12-21 09:54:05 [api_import_vol_direct] ✅ Début traitement vol (callsign: SKY0014)
2025-12-21 09:54:05 [deduireFretDepart] Déduction fret départ : ICAO=LFLL, Demande=622
2025-12-21 09:54:05 [calculerRevenuNetVol] revenu_net = 985.63 - (238.48 + 1015) = -267.85
```

**Retry SMTP (important) :**
```
2025-12-21 09:54:05 RETRY: Tentative 1/5 pour envoi mail...
2025-12-21 09:54:08 RETRY: Tentative 2/5 après délai de 3s...
2025-12-21 09:54:11 RETRY: SUCCESS après 2 tentative(s)
OU
2025-12-21 09:54:30 RETRY: FATAL - Échec définitif après 5 tentatives
```

### Rotation des Logs

**Script :** `scripts/rotate_logs.php` (tâche planifiée OVH, le 1er du mois à 04:14)

- Chaque ligne d'un `.log` de `scripts/logs/` (sauf `rotate_logs.log`) datée d'un mois passé part dans l'archive de son mois, `scripts/logs/logs_AAAA-MM.zip`, sous le nom du fichier. Les lignes du mois en cours restent dans le fichier. Les logs actifs (`importer_vol_direct.log`, `maintenance.log`, `login.log`...) sont donc découpés eux aussi.
- Une ligne sans date (bloc de plusieurs lignes, ligne vide) suit la ligne datée qui la précède. Les lignes qui précèdent la première date suivent cette date ; un fichier sans aucune ligne datée n'est pas modifié.
- Le fichier est verrouillé pendant la découpe (`flock`, le même verrou que `logMsg()`) : une ligne écrite à ce moment par `logMsg()` attend, elle n'est pas perdue (une redirection shell `>> cron.log` ne prend pas ce verrou). Un fichier dont toutes les lignes sont anciennes est vidé, pas supprimé.
- Archive du mois déjà présente : les lignes sont ajoutées à la suite. Relancé, le script ne trouve plus rien à archiver ; si une exécution s'arrête entre l'archive et la découpe, la suivante n'ajoute pas une seconde fois les mêmes lignes. Échec de l'archive : le fichier n'est pas modifié, l'erreur est dans le log et le mail.
- Après une interruption, les mois en retard sont rattrapés (une archive par mois). Ces archives portent la date du rattrapage : elles sont gardées jusqu'à la rotation suivante. Les archives d'avant le 05/12/2026 contiennent des fichiers entiers (ancien fonctionnement), complétés ensuite par les lignes découpées.
- Chaque archive est gardée environ 30 jours : la rotation suivante la supprime (fichier zip de plus de 27 jours, pour que l'archive du 1er février parte bien le 1er mars). Une ligne de log reste donc un à deux mois sur le serveur (`login.log` et `tokens.log` contiennent des adresses IP). Un an avant le 11/12/2026.
- Trace dans `rotate_logs.log`, mail récapitulatif à l'admin. Le script ne sort pas en erreur : OVH suspend une tâche planifiée qui échoue.
- Historique : jusqu'au 05/12/2026, seuls les fichiers non modifiés le mois écoulé étaient archivés, et le script s'arrêtait en erreur au mail (`t()` sans `lang.php`) ; la tâche OVH s'est retrouvée suspendue après le 02/09/2026.
- Tests : `docker-test/run_tests.sh`, section 22.

---

## 🔒 Sécurité

### Protection Injection SQL

**Utilisation exclusive de requêtes préparées (PDO) :**
```php
// ✅ BON
$stmt = $pdo->prepare("SELECT * FROM PILOTES WHERE callsign = ?");
$stmt->execute([$callsign]);

// ❌ MAUVAIS (jamais utilisé dans le code)
$query = "SELECT * FROM PILOTES WHERE callsign = '$callsign'";
```

### Protection XSS

**Échappement systématique en sortie :**
```php
// Dans les vues
<?= htmlspecialchars($pilote['nom'], ENT_QUOTES, 'UTF-8') ?>
```

### Protection CSRF

**Tokens de session (à implémenter si pas déjà fait) :**
```php
// Génération
$_SESSION['csrf_token'] = bin2hex(random_bytes(32));

// Validation
if ($_POST['csrf_token'] !== $_SESSION['csrf_token']) {
    die('CSRF token invalide');
}
```

### Rate Limiting

**Table :** `rate_limits`

```php
// includes/rate_limit.php
function checkRateLimit($pdo, $action, $maxAttempts = 5, $windowSeconds = 300, $cle = null) {
    // Un compteur par (IP, action), ou par (clé, action) si $cle est donnée ('*' : un seul compteur pour tout le site)
    // Fenêtre fixe à partir du premier essai ; durée écoulée calculée par MySQL (TIMESTAMPDIFF avec NOW()),
    // jamais par l'heure de PHP (fuseaux différents possibles)
    // Renvoie ['allowed' => bool, 'remaining' => int, 'reset_at' => string, 'wait_seconds' => int si refusé]
}
```

**Usage :**
- Connexion (`login.php`) : 5 envois / 5 min par IP, compteur effacé après une connexion réussie (`resetRateLimit`)
- Mot de passe oublié (`pages/forgot_password.php`) : 3 demandes / 5 min par IP, puis 20 demandes / heure pour tout le site (clé `'*'`, action `forgot_global`, 23/12/2026) ; en plus, un seul mail par adresse et par 2 minutes (voir « Reset Mot de Passe »)
- Renvoi du lien de confirmation (`pages/renvoyer_verification.php`) : 3 demandes / 5 min par IP (action `verif_renvoi`), puis 20 demandes / heure pour tout le site (action `verif_renvoi_global`), et 2 minutes entre deux mails pour un même compte
- Les trois plafonds du site (`register_global`, `forgot_global`, `verif_renvoi_global`) sont indépendants et protègent le même quota de mails d'OVH (200 par heure) ; refus des deux derniers : message `mail_error_closed`
- Inscription (`pages/register.php`, 09/12/2026) : 5 envois du formulaire / heure par IP (essais ratés compris), puis 10 inscriptions réussies / heure pour tout le site (clé `'*'`, action `register_global`). Chaque inscription envoie 1 mail (confirmation), puis 2 à la confirmation de l'adresse (admin et bienvenue, 22/12/2026), et la boîte OVH plafonne à 200 mails/heure. Refus tracés dans `scripts/logs/inscriptions.log` (« Inscription refusee : ... »).

### Envoi des mails : SMTP puis repli sur `mail()` (`includes/mail_utils.php`, 23/12/2026)
Réglage facultatif de `config.ini`, section `[smtp]`, clé `transport` : `auto` (défaut), `smtp` ou `mail` ; toute autre valeur vaut `auto` (constante `MAIL_TRANSPORT`, `includes/config.php`). Absente de `config.ini`, la clé donne `auto` : aucune modification de la configuration de production n'est nécessaire.
- `auto` : SMTP d'abord. S'il échoue (quota, serveur injoignable, délai dépassé, authentification refusée), `sendSummaryMail()` repart tout de suite par la fonction PHP `mail()`, dans la même tentative : pas d'attente, le compteur de tentatives ne bouge pas. Même expéditeur (`[smtp] from_email`, SPF d'OVH inchangé), même HTML, même version texte, mêmes pièces jointes. PHPMailer n'ajoute pas `-f` (`Sender` vidé), comme dans la documentation d'OVH pour `mail()`.
- Pas de repli quand c'est l'adresse du destinataire qui est refusée (« recipients failed », « Invalid address », code 5.1.x) : `mail()` accepterait le message et l'erreur disparaîtrait. Si `mail()` est désactivé par l'hébergeur (`disable_functions`), le repli échoue proprement (« mail() indisponible »).
- `smtp` : comportement d'avant, sans repli. `mail` : `mail()` seul, le SMTP n'est pas contacté (seul `from_email` est exigé).
- Cause (réponse du support OVH au ticket, 23/12/2026) : le SMTP de l'offre MX Plan (`ssl0.ovh.net`) est limité à 100 destinataires par mail et 200 mails par heure et par compte ; l'IP de l'hébergement mutualisé étant partagée avec d'autres clients, la limite est atteinte sans que le site envoie (`550 5.7.0 Mail quota exceeded` les 4, 6, 11, 12, 13, 16, 18, 19, 21 et 22/12). OVH recommande `mail()`.
- Retour de `sendSummaryMail()` : `true` si le SMTP réussit du premier coup ; un tableau (`success`, `attempts`, `log`, `elapsed`) si plusieurs tentatives ou repli, avec `'transport' => 'mail'` quand le mail est parti par `mail()` après un repli. Si SMTP et `mail()` échouent : `error` = `<erreur SMTP> | mail() : <erreur mail()>`.
- Logs (`error_log` et journal de l'appelant) : `WARN: Repli sur mail() apres echec SMTP (to: ...) : <réponse du serveur>`, puis `SUCCESS: Mail envoye par mail() avec succes apres N tentative(s)`. `python _ia/outils/analyse_logs.py` les compte à part (« SMTP refusé, mail parti par mail() (repli) »).
- Limite : `mail()` ne donne ni réponse SMTP ni suivi de livraison ; « succès » veut dire « accepté par le sendmail de l'hébergement ». OVH suit ces envois dans la console, onglet « Scripts e-mail » de l'hébergement (état, mails envoyés, blocage éventuel).
- Tests : section 21 de `docker-test/run_tests.sh` (MP10 à MP22) et section 47 (inscription, confirmation et mot de passe oublié sur les vraies pages, quota simulé) et section 48 (plafonds du site et délai de 2 minutes : mot de passe oublié, renvoi du lien).

### Permissions Fichiers

```bash
# Recommandations
chmod 755 /var/www/html/                 # Répertoires
chmod 644 /var/www/html/*.php            # Fichiers PHP
chmod 750 /var/www/html/scripts/         # Scripts
chmod 770 /var/www/html/scripts/logs/    # Logs (écriture)
chown www-data:www-data -R /var/www/html/
```

### HTTPS Obligatoire

**Configuration Apache :**
```apache
<VirtualHost *:80>
    ServerName yourva.com
    Redirect permanent / https://yourva.com/
</VirtualHost>

<VirtualHost *:443>
    ServerName yourva.com
    DocumentRoot /var/www/html
    
    SSLEngine on
    SSLCertificateFile /etc/ssl/certs/yourva.crt
    SSLCertificateKeyFile /etc/ssl/private/yourva.key
</VirtualHost>
```

### Variables Sensibles

**Fichiers à protéger (jamais commit Git) :**
- `includes/db_connect.php` (credentials BDD)
- `config.ini` (`[smtp] password`, hors dépôt ; `includes/mail_utils.php` ne contient aucun mot de passe)
- `includes/config.php` (secrets)

**.gitignore :**
```
includes/db_connect.php
includes/config.php
scripts/logs/*.log
```

---

## 🐛 Debugging

### Mode Debug

**Activer dans `includes/config.php` :**
```php
define('DEBUG_MODE', true);  // false en production
define('DISPLAY_ERRORS', DEBUG_MODE);
ini_set('display_errors', DISPLAY_ERRORS);
error_reporting(DEBUG_MODE ? E_ALL : E_ERROR);
```

### Erreurs Courantes

#### 1. "SMTP Error: data not accepted"
**Cause :** Formatage nombre avec espace (`number_format($val, 2, ',', ' ')`)  
**Solution :** Remplacer par `number_format($val, 2, ',', '')`

**Depuis décembre 2026**, `sendSummaryMail()` ajoute la réponse exacte du serveur SMTP au message, par exemple
`SMTP Error: data not accepted. [SMTP 550 5.7.1 : Message rejected as spam]`. Lecture :
- code `4xx` (ex. `421`, `451 4.7.x`) : refus temporaire (débit, quota) ; les réessais sont faits pour ça ;
- code `5xx` avec `5.7.x` : refus définitif, réessayer ne sert à rien. Chez OVH, `550 5.7.0 Mail quota exceeded … 200 messages per hour` est le quota du compte, sans lien avec le contenu : il faut regarder qui envoie avec ce compte. `550 5.7.1` ou un refus « spam » vient du contenu ou de la réputation (filtre anti-spam, SPF/DKIM).
Les lignes « Retry N/N » et « Verrou d'envoi acquis/libéré » ont été retirées des traces (doublon et bruit) ; la ligne « Attente avant retry » donne l'attente réelle.

**Mails HTML mis en page (depuis décembre 2026).** `sendSummaryMail()` envoie en HTML dès que le corps contient une balise. La version texte (pour les messageries sans HTML) est alors calculée en retirant les balises, sur une seule ligne, sauf si l'appelant la fournit avec l'option `altBody` (ignorée si elle est vide) : `sendSummaryMail($objet, $html, null, 10, ['altBody' => $texte])`. Premier mail mis en page : la nouvelle réservation envoyée à l'admin (`pages/reserver_ligne.php`), construit par `mailReservationContenu()` (`includes/mail_utils.php`) : carte d'embarquement, styles en ligne (obligatoires dans un mail), toutes les valeurs échappées, nom de la compagnie pris dans `VA_NAME`, français seul (mail adressé à l'admin). Il donne l'indicatif, le prénom et le nom du pilote (s'ils sont renseignés), la ligne, l'immatriculation, le type d'avion et l'heure de réservation. L'objet devient `[SimWeb] Nouvelle réservation : <immat> (<départ> → <arrivée>)`, avec accent et flèche, au lieu de `Nouvelle reservation … ->` : une règle de tri sur l'ancien objet est à mettre à jour. Lecture d'un échec : voir les codes SMTP plus haut.

**Gabarit commun des mails (lot 2, décembre 2026).** `includes/mail_utils.php` fournit les briques : `mailGabarit($lang, $titre, $bandeau, $lignes, $pied)` (cadre, en-tête au nom de `VA_NAME`, pied), `mailLigneTexte`, `mailLigneTrajet`, `mailLigneColonnes`, `mailEchapper`, et `mailPiedPilote($lang)` (mail automatique ; rappel que ces mails se coupent dans « Mon Compte », sans lien de désabonnement : choix de JF). Les textes des mails aux pilotes sont des clés `mail_*` traduites (FR, EN, ES) lues par `t_mail()` dans la langue du pilote. Le mail de confirmation de réservation au pilote est construit par `mailReservationPiloteContenu($donnees, $lang)` ; son échec n'annule rien et se lit dans `reservations.log` (`Echec envoi mail pilote`, `Mail pilote non envoye (adresse invalide|desabonne)`).

**Langue du pilote.** Elle est enregistrée dans `PILOTES.langue` quand le pilote change de drapeau en étant connecté (`lang.php`, écriture en fin de page avec la connexion de la page), ou à la connexion si une langue a été choisie avant (`login.php`) ; sinon la connexion reprend la langue enregistrée. Sans la colonne (migration 015 pas encore jouée), rien ne casse : seul le mail au pilote manque.

**Mails d'un vol (lot 3, décembre 2026).** À l'import d'un vol (`api/api_import_vol_direct.php`, SimAddon) et à la saisie manuelle (`pages/saisie_manuelle.php`), les mails partent **après** la réponse : `envoyerMailsVolApresReponse()` (`includes/fonctions_importer_vol.php`) appelle `terminerReponse()` (`includes/mail_utils.php` : `fastcgi_finish_request()` sous PHP-FPM ; sinon contenu tamponné renvoyé avec `Content-Length` et `Connection: close`, d'où le `ob_start()` en tête des deux scripts), puis `envoyerMailsVol()`. Avant, le mail « vol rejeté » partait avant le 422, sans délai réglé (300 s chez PHPMailer), alors que SimAddon abandonne à 100 s. Corps et codes HTTP de la réponse à SimAddon inchangés. Mails envoyés : au pilote, dans sa langue, « vol enregistré » (`mailVolEnregistreContenu()` : trajet, appareil, durée, charge, note, recette, barre vers le grade suivant calculée par `progressionGrade()` avec la règle du cron des promotions : grade de niveau immédiatement supérieur au grade actuel, « promotion au prochain passage » si le seuil est atteint, félicitations au plus haut grade) ou « vol refusé » (`mailVolRejetePiloteContenu()`, raison telle quelle, en français) ; aucun mail au pilote si l'un des motifs est un doublon, si la case de « Mon Compte » est décochée, si l'adresse est invalide ou si la migration 015 manque. À l'admin : « vol rejeté » en HTML (`mailVolRejeteAdminContenu()`, objet `[SimWeb] Vol rejeté : <indicatif> <départ> → <arrivée>` au lieu de `Vol rejeté`), et, pour la saisie manuelle seulement, le récapitulatif texte habituel (avec « Saisi par » si un admin saisit le vol d'un autre pilote). 3 essais, 30 s d'attente et 10 s par essai au plus par mail, sans le verrou d'envoi. Au-delà de 5 vols rejetés en une heure pour un même indicatif (`VOLS_REJETES.date_rejet`, constante `MAILS_VOL_REJETS_HEURE`), ses rejets ne déclenchent plus aucun mail (quota OVH de 200 mails par heure) : trace `Mails du vol rejete non envoyes (plus de 5 rejets en une heure)`. `rejeterVolDirect()` n'envoie plus de mail. Traces dans `importer_vol_direct.log` et `importer_vol_manual.log` : `SUCCESS: Mail pilote envoye (vol enregistre|vol rejete)`, `ERREUR: Echec envoi mail pilote`, `Mail pilote non envoye (doublon|desabonne|adresse invalide|pilote inconnu|colonnes langue/mails_actifs absentes)`, `Mail admin vol rejete envoye`, `ERREUR: Echec envoi mail admin vol rejete`.

**Tous les mails dans le gabarit (lot 4, décembre 2026).**

- Mails pour l'admin (crons, flotte, lignes, inscription) : option `habillage` de `sendSummaryMail()` (libellé du bandeau), contenu inchangé. Le corps est traité comme du **texte** (échappé, retours à la ligne gardés, repris comme version texte) ; `corpsHtml => true` seulement pour un corps construit en HTML par le code, valeurs déjà échappées (`admin_flotte.php`, `admin_lignes_regulieres.php`, récapitulatif des promotions). Ne jamais déduire le HTML de la présence d'un « < » : un nom saisi à l'inscription serait injecté.
- Salaire (`mailSalaireContenu()`) et promotion (`mailPromotionContenu()`) : au pilote, dans sa langue (`PILOTES.langue`), toujours envoyés (même avec `mails_actifs = 0`). Fiche de paie et certificat de promotion en PDF joints ; le certificat (`includes/generer_certificat.php`, FPDF, A4 paysage) est écrit dans le dossier temporaire avec l'extension `.pdf` et supprimé après l'envoi.
- Inscription (`pages/register.php`, 22/12/2026) : le mail de confirmation part avant l'affichage de la page (2 essais, 10 s au plus ; s'il échoue, la page le dit et propose le renvoi). Le mail admin et le mail de bienvenue (`mailBienvenueContenu()`, langue du site à l'inscription, enregistrée dans `PILOTES.langue`) partent après la page de confirmation (`pages/verifier_email.php`, `terminerReponse()`), 3 essais et 30 s d'attente au plus chacun, traces dans `scripts/logs/inscriptions.log`. Liens du mail de bienvenue : SimAddon (`VARIABLES_CONFIG.lien_acars`, le même que la page d'accueil, rendu absolu par `VA_BASE_URL` s'il est relatif), connexion, documentation du site, wiki de SimAddon.
- Mot de passe oublié (`pages/forgot_password.php`) : `mailMotDePasseContenu()` dans la langue du visiteur, 2 essais et 10 s d'attente au plus (le visiteur attend) ; un échec affiche un message simple, l'erreur SMTP va dans `scripts/logs/login.log` ; le lien créé est alors effacé (réessai immédiat possible).
- `rejeterVol()` (ancien chemin ACARS, plus appelé) a été supprimée ; les vols rejetés passent par `rejeterVolDirect()` et les mails du lot 3.

**Saisie manuelle : indicatif (décembre 2026).** Un pilote non admin ne voit et ne peut envoyer que son propre indicatif (refus `saisie_manuelle_callsign_own` sinon, rien d'enregistré ni de rejeté) ; un admin (`PILOTES.admin`) garde la liste de tous les pilotes actifs.

**Jeton CSRF de « Mon Compte ».** La case des mails et l'annulation d'une réservation exigent le jeton de session `compte_csrf` (comme `reserver_ligne.php`) ; sans jeton valide : message `account_error_csrf`, rien n'est modifié.

#### 2. "Vol doublon détecté" (faux positif)
**Cause :** Fonction `detecterDoublonVol()` incluait `note_du_vol`  
**Solution :** Retirer note des critères (déjà corrigé)

#### 3. "Call to undefined function calculerRevenuNetVol()"
**Cause :** `includes/calcul_cout.php` non inclus  
**Solution :** Ajouter `require_once __DIR__ . '/../includes/calcul_cout.php';`

#### 4. "Database connection failed"
**Cause :** Credentials incorrects dans `db_connect.php`  
**Solution :** Vérifier host, user, password, database name

### Outils de Debug

**Logs détaillés :**
```php
logMsg("[DEBUG] Variable $x = " . print_r($x, true), $logFile);
```

**Trace SQL :**
```php
$stmt->debugDumpParams();  // Affiche requête préparée
```

**Profiling :**
```php
$start = microtime(true);
// ... code ...
$duration = microtime(true) - $start;
logMsg("[PERF] Opération terminée en " . round($duration, 3) . "s", $logFile);
```

---

## ⚡ Performances

### Optimisations Base de Données

**Index critiques :**
```sql
-- PILOTES
CREATE INDEX idx_callsign ON PILOTES(callsign);
CREATE INDEX idx_email ON PILOTES(email);

-- CARNET_DE_VOL_GENERAL
CREATE INDEX idx_pilote ON CARNET_DE_VOL_GENERAL(pilote_id);
CREATE INDEX idx_date ON CARNET_DE_VOL_GENERAL(date_vol);
CREATE INDEX idx_appareil ON CARNET_DE_VOL_GENERAL(appareil_id);

-- FLOTTE
CREATE INDEX idx_immat ON FLOTTE(immat);
CREATE INDEX idx_localisation ON FLOTTE(localisation);

-- simaddon_tokens
CREATE INDEX idx_token ON simaddon_tokens(token);
```

**Requêtes optimisées :**
```php
// ✅ BON - Sélection colonnes nécessaires uniquement
SELECT id, callsign, email FROM PILOTES WHERE actif = 1;

// ❌ MAUVAIS - SELECT *
SELECT * FROM PILOTES;
```

### Cache PHP (opcache)

**Configuration recommandée (php.ini) :**
```ini
opcache.enable=1
opcache.memory_consumption=128
opcache.interned_strings_buffer=8
opcache.max_accelerated_files=10000
opcache.validate_timestamps=0  # Production uniquement
opcache.revalidate_freq=0
```

### Pagination

**Exemple (pages/flights.php) :**
```php
$page = isset($_GET['page']) ? (int)$_GET['page'] : 1;
$limit = 50;
$offset = ($page - 1) * $limit;

$stmt = $pdo->prepare("
    SELECT * FROM CARNET_DE_VOL_GENERAL 
    ORDER BY date_vol DESC 
    LIMIT ? OFFSET ?
");
$stmt->execute([$limit, $offset]);
```

### Compression GZIP

**Apache (.htaccess) :**
```apache
<IfModule mod_deflate.c>
    AddOutputFilterByType DEFLATE text/html text/css text/javascript application/json
</IfModule>
```

---

## 📞 Support & Contributions

Pour toute question technique :
- **GitHub Issues :** https://github.com/Skall34/simweb/issues
- **Discord :** https://discord.gg/K52UfAnSdk

---

**Document créé le 22 décembre 2025**  
**Maintenu par la communauté**
