-- =====================================================================
--  PMB IUA — schéma PostgreSQL (Neon)
--  Équivalent de schema.sql + schema_update.sql + migration_2026_11.sql (MySQL).
--  Idempotent : peut être rejoué sans risque (npm run db:init).
--  Les dates sont des TIMESTAMP sans fuseau, à l'heure de la bibliothèque
--  (Abidjan = UTC+0), comme dans l'ancienne base MySQL.
-- =====================================================================

SET client_min_messages = warning;

CREATE EXTENSION IF NOT EXISTS unaccent;

-- Recherche insensible à la casse ET aux accents (comme utf8mb4_unicode_ci sous MySQL)
CREATE OR REPLACE FUNCTION f_unaccent(text) RETURNS text
  LANGUAGE sql IMMUTABLE PARALLEL SAFE STRICT
  AS $$ SELECT lower(public.unaccent('public.unaccent'::regdictionary, $1)) $$;

-- Heure de la bibliothèque (fuseau injecté par scripts/db-init.js depuis APP_TIMEZONE).
-- Utilisée à la place de NOW() : fonctionne aussi derrière le pooler Neon (PgBouncer).
CREATE OR REPLACE FUNCTION app_now() RETURNS timestamp(0)
  LANGUAGE sql STABLE
  AS $$ SELECT (now() AT TIME ZONE '__APP_TIMEZONE__')::timestamp(0) $$;

-- ---------------------------------------------------------------- Utilisateurs
CREATE TABLE IF NOT EXISTS users (
  id            SERIAL PRIMARY KEY,
  nom           VARCHAR(255) NOT NULL,
  prenom        VARCHAR(100),
  email         VARCHAR(255) NOT NULL,
  telephone     VARCHAR(50),
  matricule     VARCHAR(50),
  filiere       VARCHAR(100),
  classe        VARCHAR(100),
  photo         VARCHAR(255),
  mot_de_passe  VARCHAR(255) NOT NULL,
  role          VARCHAR(20) NOT NULL DEFAULT 'adherent'
                CHECK (role IN ('admin','bibliothecaire','adherent','visiteur')),
  statut        VARCHAR(20) NOT NULL DEFAULT 'actif'
                CHECK (statut IN ('actif','suspendu','en_attente')),
  date_creation TIMESTAMP(0) NOT NULL DEFAULT app_now(),
  -- Incrémenté à chaque changement de mot de passe, de rôle ou de statut : invalide les sessions ouvertes
  token_version INTEGER NOT NULL DEFAULT 0,
  -- Mot de passe provisoire (comptes importés) : à changer à la première connexion
  mdp_provisoire SMALLINT NOT NULL DEFAULT 0
);
CREATE UNIQUE INDEX IF NOT EXISTS users_email_uq ON users (lower(email));
CREATE INDEX IF NOT EXISTS idx_users_matricule ON users (matricule);
CREATE INDEX IF NOT EXISTS idx_users_role ON users (role);

-- ---------------------------------------------------------------- Journal d'audit
CREATE TABLE IF NOT EXISTS activity_logs (
  id          SERIAL PRIMARY KEY,
  user_id     INTEGER REFERENCES users(id) ON DELETE SET NULL,
  user_name   VARCHAR(255),
  user_role   VARCHAR(50),
  action      VARCHAR(255) NOT NULL,
  cible_type  VARCHAR(100),
  cible_id    INTEGER,
  details     TEXT,
  ip_address  VARCHAR(45),
  date        TIMESTAMP(0) NOT NULL DEFAULT app_now()
);
CREATE INDEX IF NOT EXISTS idx_logs_date ON activity_logs (date);
CREATE INDEX IF NOT EXISTS idx_logs_user ON activity_logs (user_id);

-- ---------------------------------------------------------------- Anti brute-force
CREATE TABLE IF NOT EXISTS login_attempts (
  id          SERIAL PRIMARY KEY,
  ip_address  VARCHAR(45) NOT NULL,
  email       VARCHAR(255) NOT NULL,
  date        TIMESTAMP(0) NOT NULL DEFAULT app_now()
);
CREATE INDEX IF NOT EXISTS idx_login_ip_email_date ON login_attempts (ip_address, email, date);

-- ---------------------------------------------------------------- Référentiels
CREATE TABLE IF NOT EXISTS categories (
  id          SERIAL PRIMARY KEY,
  nom         VARCHAR(100) NOT NULL UNIQUE,
  code        VARCHAR(50),
  description TEXT
);

CREATE TABLE IF NOT EXISTS authors (
  id          SERIAL PRIMARY KEY,
  nom         VARCHAR(255) NOT NULL UNIQUE,
  biographie  TEXT,
  nationalite VARCHAR(100)
);

CREATE TABLE IF NOT EXISTS publishers (
  id    SERIAL PRIMARY KEY,
  nom   VARCHAR(255) NOT NULL UNIQUE,
  ville VARCHAR(100),
  pays  VARCHAR(100) DEFAULT 'Côte d''Ivoire',
  adresse1    VARCHAR(255),
  adresse2    VARCHAR(255),
  code_postal VARCHAR(20),
  site_web    VARCHAR(255),
  wikidata    VARCHAR(20)      -- identifiant Wikidata quand l'éditeur vient de la recherche mondiale
);

CREATE TABLE IF NOT EXISTS locations (
  id       SERIAL PRIMARY KEY,
  nom      VARCHAR(150) NOT NULL UNIQUE,
  batiment VARCHAR(100),
  salle    VARCHAR(100),
  rayon    VARCHAR(50),
  etagere  VARCHAR(50)
);

-- ---------------------------------------------------------------- Notices
CREATE TABLE IF NOT EXISTS documents (
  id                SERIAL PRIMARY KEY,
  titre             VARCHAR(255) NOT NULL,
  sous_titre        VARCHAR(255),
  titre_parallele   VARCHAR(255),   -- titre dans une autre langue
  isbn              VARCHAR(50),
  auteur            VARCHAR(255) NOT NULL,
  editeur           VARCHAR(255),
  annee             INTEGER,
  langue            VARCHAR(50) NOT NULL DEFAULT 'Français',
  categorie         VARCHAR(100) NOT NULL,
  cote              VARCHAR(50),
  indice_dewey      VARCHAR(20),    -- classement par sujet (Dewey) : 658.8 marketing, 004 informatique…
  localisation      VARCHAR(100),
  resume            TEXT,
  mots_cles         VARCHAR(255),
  disponible        SMALLINT NOT NULL DEFAULT 1,
  couleur           VARCHAR(50) DEFAULT '#101B33',
  couverture_url    VARCHAR(255),
  type_document     VARCHAR(20) NOT NULL DEFAULT 'livre'
                    CHECK (type_document IN ('livre','memoire','these','revue','cours')),
  nb_pages          INTEGER,        -- collation : nombre de pages
  format            VARCHAR(30),    -- hauteur du livre, ex. « 24 cm »
  illustrations     VARCHAR(30),    -- « ill. » (noir et blanc), « ill. en coul. » ou vide
  source_resume     VARCHAR(50),    -- d'où vient le résumé (Google Books, Open Library…)
  fichier_numerique VARCHAR(255),
  date_ajout        TIMESTAMP(0) NOT NULL DEFAULT app_now()
);
CREATE INDEX IF NOT EXISTS idx_documents_categorie ON documents (categorie);
CREATE INDEX IF NOT EXISTS idx_documents_date_ajout ON documents (date_ajout DESC);

-- ---------------------------------------------------------------- Exemplaires
CREATE TABLE IF NOT EXISTS document_copies (
  id                SERIAL PRIMARY KEY,
  document_id       INTEGER NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  code_barre        VARCHAR(100) NOT NULL UNIQUE,
  numero_exemplaire INTEGER NOT NULL DEFAULT 1,
  etat              VARCHAR(10) NOT NULL DEFAULT 'bon'
                    CHECK (etat IN ('neuf','bon','moyen','abime')),
  statut            VARCHAR(15) NOT NULL DEFAULT 'disponible'
                    CHECK (statut IN ('disponible','emprunte','reserve','maintenance','perdu')),
  date_acquisition  TIMESTAMP(0) NOT NULL DEFAULT app_now()
);
CREATE INDEX IF NOT EXISTS idx_copies_document ON document_copies (document_id);

-- ---------------------------------------------------------------- Prêts
CREATE TABLE IF NOT EXISTS loans (
  id                    SERIAL PRIMARY KEY,
  document_id           INTEGER NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  copy_id               INTEGER REFERENCES document_copies(id) ON DELETE SET NULL,
  user_id               INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  date_emprunt          TIMESTAMP(0) NOT NULL DEFAULT app_now(),
  date_retour_prevue    TIMESTAMP(0) NOT NULL,
  date_retour_reelle    TIMESTAMP(0),
  statut                VARCHAR(15) NOT NULL DEFAULT 'en_cours'
                        CHECK (statut IN ('en_cours','en_retard','retourne')),
  renouvellements_count INTEGER NOT NULL DEFAULT 0,
  notes                 VARCHAR(255),
  -- Le lecteur signale depuis son téléphone qu'il a déposé le livre ; le personnel confirme ensuite
  retour_declare        TIMESTAMP(0),
  remis_par             INTEGER,   -- membre du personnel qui a remis le livre
  recu_par              INTEGER    -- membre du personnel qui a confirmé le retour
);
CREATE INDEX IF NOT EXISTS idx_loans_document ON loans (document_id);
CREATE INDEX IF NOT EXISTS idx_loans_user ON loans (user_id);
CREATE INDEX IF NOT EXISTS idx_loans_statut_retour ON loans (statut, date_retour_prevue);

-- ---------------------------------------------------------------- Demandes d'emprunt
CREATE TABLE IF NOT EXISTS borrow_requests (
  id                SERIAL PRIMARY KEY,
  document_id       INTEGER NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  user_id           INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  date_demande      TIMESTAMP(0) NOT NULL DEFAULT app_now(),
  statut            VARCHAR(15) NOT NULL DEFAULT 'en_attente'
                    CHECK (statut IN ('en_attente','validee','refusee')),
  motif_refus       VARCHAR(255),
  date_traitement   TIMESTAMP(0),
  bibliothecaire_id INTEGER
);
CREATE INDEX IF NOT EXISTS idx_requests_user ON borrow_requests (user_id);
CREATE INDEX IF NOT EXISTS idx_requests_statut ON borrow_requests (statut);

-- ---------------------------------------------------------------- Réservations
CREATE TABLE IF NOT EXISTS reservations (
  id               SERIAL PRIMARY KEY,
  document_id      INTEGER NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  user_id          INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  date_reservation TIMESTAMP(0) NOT NULL DEFAULT app_now(),
  date_expiration  TIMESTAMP(0),
  rang_file        INTEGER NOT NULL DEFAULT 1,
  statut           VARCHAR(15) NOT NULL DEFAULT 'en_attente'
                   CHECK (statut IN ('en_attente','disponible','annulee','honoree'))
);
CREATE INDEX IF NOT EXISTS idx_reservations_doc ON reservations (document_id, statut);
CREATE INDEX IF NOT EXISTS idx_reservations_user ON reservations (user_id);

-- ---------------------------------------------------------------- Mémoires & thèses
CREATE TABLE IF NOT EXISTS digital_resources (
  id                  SERIAL PRIMARY KEY,
  document_id         INTEGER,
  titre               VARCHAR(255) NOT NULL,
  auteur              VARCHAR(255) NOT NULL,
  directeur_recherche VARCHAR(255),
  filiere             VARCHAR(150) NOT NULL,
  cycle               VARCHAR(20) NOT NULL DEFAULT 'Master'
                      CHECK (cycle IN ('Licence','Master','Doctorat','Recherche')),
  annee_academique    VARCHAR(20) NOT NULL DEFAULT '2023-2024',
  session_soutenance  VARCHAR(50) DEFAULT 'Session de Juillet',
  note_mention        VARCHAR(50) DEFAULT 'Très Bien',
  resume              TEXT,
  mots_cles           VARCHAR(255),
  fichier_path        VARCHAR(255),
  contenu_texte       TEXT,
  telechargeable      SMALLINT NOT NULL DEFAULT 1,
  nb_vues             INTEGER NOT NULL DEFAULT 0,
  nb_telechargements  INTEGER NOT NULL DEFAULT 0,
  date_publication    TIMESTAMP(0) NOT NULL DEFAULT app_now()
);

-- ---------------------------------------------------------------- Favoris
CREATE TABLE IF NOT EXISTS favorites (
  id          SERIAL PRIMARY KEY,
  user_id     INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  document_id INTEGER NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  date_ajout  TIMESTAMP(0) NOT NULL DEFAULT app_now(),
  UNIQUE (user_id, document_id)
);

-- ---------------------------------------------------------------- Notifications
CREATE TABLE IF NOT EXISTS notifications (
  id            SERIAL PRIMARY KEY,
  user_id       INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  titre         VARCHAR(255) NOT NULL,
  message       TEXT NOT NULL,
  type          VARCHAR(15) NOT NULL DEFAULT 'systeme'
                CHECK (type IN ('rappel','retard','reservation','emprunt','systeme','info')),
  lu            SMALLINT NOT NULL DEFAULT 0,
  date_creation TIMESTAMP(0) NOT NULL DEFAULT app_now()
);
CREATE INDEX IF NOT EXISTS idx_notifications_user ON notifications (user_id, lu);

-- ---------------------------------------------------------------- Paramètres
CREATE TABLE IF NOT EXISTS settings (
  id          SERIAL PRIMARY KEY,
  cle         VARCHAR(50) NOT NULL UNIQUE,
  valeur      VARCHAR(255) NOT NULL,
  description VARCHAR(255)
);

-- ---------------------------------------------------------------- Reprise des données de l'ancien PMB
-- Correspondance identifiant PMB → identifiant dans cette base : rend l'import relançable sans doublons.
CREATE TABLE IF NOT EXISTS pmb_import_map (
  entite     VARCHAR(30) NOT NULL,   -- notice, bulletin, exemplaire, lecteur, pret, pret_archive, resa, explnum
  base       VARCHAR(64) NOT NULL,   -- nom de la base PMB d'origine (biblio, bibli…)
  pmb_id     INTEGER NOT NULL,
  new_id     INTEGER NOT NULL,
  date_import TIMESTAMP(0) NOT NULL DEFAULT app_now(),
  PRIMARY KEY (entite, base, pmb_id)
);

-- =====================================================================
--  Mise à niveau d'une base existante (bloc généré par scripts/generer-maj-schema.py)
--  Une base créée par un ancien script ou par un autre outil peut avoir des tables
--  incomplètes : « CREATE TABLE IF NOT EXISTS » ne les modifie pas. On ajoute donc
--  les colonnes manquantes, on remet les valeurs par défaut et on retire les
--  contraintes NOT NULL que l'application n'attend pas. Sans effet sur une base à jour.
-- =====================================================================
-- users
ALTER TABLE users ADD COLUMN IF NOT EXISTS nom VARCHAR(255);
ALTER TABLE users ALTER COLUMN nom DROP DEFAULT;
ALTER TABLE users ADD COLUMN IF NOT EXISTS prenom VARCHAR(100);
ALTER TABLE users ALTER COLUMN prenom DROP DEFAULT;
ALTER TABLE users ALTER COLUMN prenom DROP NOT NULL;
ALTER TABLE users ADD COLUMN IF NOT EXISTS email VARCHAR(255);
ALTER TABLE users ALTER COLUMN email DROP DEFAULT;
ALTER TABLE users ADD COLUMN IF NOT EXISTS telephone VARCHAR(50);
ALTER TABLE users ALTER COLUMN telephone DROP DEFAULT;
ALTER TABLE users ALTER COLUMN telephone DROP NOT NULL;
ALTER TABLE users ADD COLUMN IF NOT EXISTS matricule VARCHAR(50);
ALTER TABLE users ALTER COLUMN matricule DROP DEFAULT;
ALTER TABLE users ALTER COLUMN matricule DROP NOT NULL;
ALTER TABLE users ADD COLUMN IF NOT EXISTS filiere VARCHAR(100);
ALTER TABLE users ALTER COLUMN filiere DROP DEFAULT;
ALTER TABLE users ALTER COLUMN filiere DROP NOT NULL;
ALTER TABLE users ADD COLUMN IF NOT EXISTS classe VARCHAR(100);
ALTER TABLE users ALTER COLUMN classe DROP DEFAULT;
ALTER TABLE users ALTER COLUMN classe DROP NOT NULL;
ALTER TABLE users ADD COLUMN IF NOT EXISTS photo VARCHAR(255);
ALTER TABLE users ALTER COLUMN photo DROP DEFAULT;
ALTER TABLE users ALTER COLUMN photo DROP NOT NULL;
ALTER TABLE users ADD COLUMN IF NOT EXISTS mot_de_passe VARCHAR(255);
ALTER TABLE users ALTER COLUMN mot_de_passe DROP DEFAULT;
ALTER TABLE users ADD COLUMN IF NOT EXISTS role VARCHAR(20) DEFAULT 'adherent';
ALTER TABLE users ALTER COLUMN role SET DEFAULT 'adherent';
ALTER TABLE users ADD COLUMN IF NOT EXISTS statut VARCHAR(20) DEFAULT 'actif';
ALTER TABLE users ALTER COLUMN statut SET DEFAULT 'actif';
ALTER TABLE users ADD COLUMN IF NOT EXISTS date_creation TIMESTAMP(0) DEFAULT app_now();
ALTER TABLE users ALTER COLUMN date_creation SET DEFAULT app_now();
ALTER TABLE users ADD COLUMN IF NOT EXISTS token_version INTEGER DEFAULT 0;
ALTER TABLE users ALTER COLUMN token_version SET DEFAULT 0;
ALTER TABLE users ADD COLUMN IF NOT EXISTS mdp_provisoire SMALLINT DEFAULT 0;
ALTER TABLE users ALTER COLUMN mdp_provisoire SET DEFAULT 0;
-- activity_logs
ALTER TABLE activity_logs ADD COLUMN IF NOT EXISTS user_id INTEGER;
ALTER TABLE activity_logs ALTER COLUMN user_id DROP DEFAULT;
ALTER TABLE activity_logs ALTER COLUMN user_id DROP NOT NULL;
ALTER TABLE activity_logs ADD COLUMN IF NOT EXISTS user_name VARCHAR(255);
ALTER TABLE activity_logs ALTER COLUMN user_name DROP DEFAULT;
ALTER TABLE activity_logs ALTER COLUMN user_name DROP NOT NULL;
ALTER TABLE activity_logs ADD COLUMN IF NOT EXISTS user_role VARCHAR(50);
ALTER TABLE activity_logs ALTER COLUMN user_role DROP DEFAULT;
ALTER TABLE activity_logs ALTER COLUMN user_role DROP NOT NULL;
ALTER TABLE activity_logs ADD COLUMN IF NOT EXISTS action VARCHAR(255);
ALTER TABLE activity_logs ALTER COLUMN action DROP DEFAULT;
ALTER TABLE activity_logs ADD COLUMN IF NOT EXISTS cible_type VARCHAR(100);
ALTER TABLE activity_logs ALTER COLUMN cible_type DROP DEFAULT;
ALTER TABLE activity_logs ALTER COLUMN cible_type DROP NOT NULL;
ALTER TABLE activity_logs ADD COLUMN IF NOT EXISTS cible_id INTEGER;
ALTER TABLE activity_logs ALTER COLUMN cible_id DROP DEFAULT;
ALTER TABLE activity_logs ALTER COLUMN cible_id DROP NOT NULL;
ALTER TABLE activity_logs ADD COLUMN IF NOT EXISTS details TEXT;
ALTER TABLE activity_logs ALTER COLUMN details DROP DEFAULT;
ALTER TABLE activity_logs ALTER COLUMN details DROP NOT NULL;
ALTER TABLE activity_logs ADD COLUMN IF NOT EXISTS ip_address VARCHAR(45);
ALTER TABLE activity_logs ALTER COLUMN ip_address DROP DEFAULT;
ALTER TABLE activity_logs ALTER COLUMN ip_address DROP NOT NULL;
ALTER TABLE activity_logs ADD COLUMN IF NOT EXISTS date TIMESTAMP(0) DEFAULT app_now();
ALTER TABLE activity_logs ALTER COLUMN date SET DEFAULT app_now();
-- login_attempts
ALTER TABLE login_attempts ADD COLUMN IF NOT EXISTS ip_address VARCHAR(45);
ALTER TABLE login_attempts ALTER COLUMN ip_address DROP DEFAULT;
ALTER TABLE login_attempts ADD COLUMN IF NOT EXISTS email VARCHAR(255);
ALTER TABLE login_attempts ALTER COLUMN email DROP DEFAULT;
ALTER TABLE login_attempts ADD COLUMN IF NOT EXISTS date TIMESTAMP(0) DEFAULT app_now();
ALTER TABLE login_attempts ALTER COLUMN date SET DEFAULT app_now();
-- categories
ALTER TABLE categories ADD COLUMN IF NOT EXISTS nom VARCHAR(100);
ALTER TABLE categories ALTER COLUMN nom DROP DEFAULT;
ALTER TABLE categories ADD COLUMN IF NOT EXISTS code VARCHAR(50);
ALTER TABLE categories ALTER COLUMN code DROP DEFAULT;
ALTER TABLE categories ALTER COLUMN code DROP NOT NULL;
ALTER TABLE categories ADD COLUMN IF NOT EXISTS description TEXT;
ALTER TABLE categories ALTER COLUMN description DROP DEFAULT;
ALTER TABLE categories ALTER COLUMN description DROP NOT NULL;
-- authors
ALTER TABLE authors ADD COLUMN IF NOT EXISTS nom VARCHAR(255);
ALTER TABLE authors ALTER COLUMN nom DROP DEFAULT;
ALTER TABLE authors ADD COLUMN IF NOT EXISTS biographie TEXT;
ALTER TABLE authors ALTER COLUMN biographie DROP DEFAULT;
ALTER TABLE authors ALTER COLUMN biographie DROP NOT NULL;
ALTER TABLE authors ADD COLUMN IF NOT EXISTS nationalite VARCHAR(100);
ALTER TABLE authors ALTER COLUMN nationalite DROP DEFAULT;
ALTER TABLE authors ALTER COLUMN nationalite DROP NOT NULL;
-- publishers
ALTER TABLE publishers ADD COLUMN IF NOT EXISTS nom VARCHAR(255);
ALTER TABLE publishers ALTER COLUMN nom DROP DEFAULT;
ALTER TABLE publishers ADD COLUMN IF NOT EXISTS ville VARCHAR(100);
ALTER TABLE publishers ALTER COLUMN ville DROP DEFAULT;
ALTER TABLE publishers ALTER COLUMN ville DROP NOT NULL;
ALTER TABLE publishers ADD COLUMN IF NOT EXISTS pays VARCHAR(100) DEFAULT 'Côte d''Ivoire';
ALTER TABLE publishers ALTER COLUMN pays SET DEFAULT 'Côte d''Ivoire';
ALTER TABLE publishers ALTER COLUMN pays DROP NOT NULL;
ALTER TABLE publishers ADD COLUMN IF NOT EXISTS adresse1 VARCHAR(255);
ALTER TABLE publishers ALTER COLUMN adresse1 DROP DEFAULT;
ALTER TABLE publishers ALTER COLUMN adresse1 DROP NOT NULL;
ALTER TABLE publishers ADD COLUMN IF NOT EXISTS adresse2 VARCHAR(255);
ALTER TABLE publishers ALTER COLUMN adresse2 DROP DEFAULT;
ALTER TABLE publishers ALTER COLUMN adresse2 DROP NOT NULL;
ALTER TABLE publishers ADD COLUMN IF NOT EXISTS code_postal VARCHAR(20);
ALTER TABLE publishers ALTER COLUMN code_postal DROP DEFAULT;
ALTER TABLE publishers ALTER COLUMN code_postal DROP NOT NULL;
ALTER TABLE publishers ADD COLUMN IF NOT EXISTS site_web VARCHAR(255);
ALTER TABLE publishers ALTER COLUMN site_web DROP DEFAULT;
ALTER TABLE publishers ALTER COLUMN site_web DROP NOT NULL;
ALTER TABLE publishers ADD COLUMN IF NOT EXISTS wikidata VARCHAR(20);
ALTER TABLE publishers ALTER COLUMN wikidata DROP DEFAULT;
ALTER TABLE publishers ALTER COLUMN wikidata DROP NOT NULL;
-- locations
ALTER TABLE locations ADD COLUMN IF NOT EXISTS nom VARCHAR(150);
ALTER TABLE locations ALTER COLUMN nom DROP DEFAULT;
ALTER TABLE locations ADD COLUMN IF NOT EXISTS batiment VARCHAR(100);
ALTER TABLE locations ALTER COLUMN batiment DROP DEFAULT;
ALTER TABLE locations ALTER COLUMN batiment DROP NOT NULL;
ALTER TABLE locations ADD COLUMN IF NOT EXISTS salle VARCHAR(100);
ALTER TABLE locations ALTER COLUMN salle DROP DEFAULT;
ALTER TABLE locations ALTER COLUMN salle DROP NOT NULL;
ALTER TABLE locations ADD COLUMN IF NOT EXISTS rayon VARCHAR(50);
ALTER TABLE locations ALTER COLUMN rayon DROP DEFAULT;
ALTER TABLE locations ALTER COLUMN rayon DROP NOT NULL;
ALTER TABLE locations ADD COLUMN IF NOT EXISTS etagere VARCHAR(50);
ALTER TABLE locations ALTER COLUMN etagere DROP DEFAULT;
ALTER TABLE locations ALTER COLUMN etagere DROP NOT NULL;
-- documents
ALTER TABLE documents ADD COLUMN IF NOT EXISTS titre VARCHAR(255);
ALTER TABLE documents ALTER COLUMN titre DROP DEFAULT;
ALTER TABLE documents ADD COLUMN IF NOT EXISTS sous_titre VARCHAR(255);
ALTER TABLE documents ALTER COLUMN sous_titre DROP DEFAULT;
ALTER TABLE documents ALTER COLUMN sous_titre DROP NOT NULL;
ALTER TABLE documents ADD COLUMN IF NOT EXISTS titre_parallele VARCHAR(255);
ALTER TABLE documents ALTER COLUMN titre_parallele DROP DEFAULT;
ALTER TABLE documents ALTER COLUMN titre_parallele DROP NOT NULL;
ALTER TABLE documents ADD COLUMN IF NOT EXISTS isbn VARCHAR(50);
ALTER TABLE documents ALTER COLUMN isbn DROP DEFAULT;
ALTER TABLE documents ALTER COLUMN isbn DROP NOT NULL;
ALTER TABLE documents ADD COLUMN IF NOT EXISTS auteur VARCHAR(255);
ALTER TABLE documents ALTER COLUMN auteur DROP DEFAULT;
ALTER TABLE documents ADD COLUMN IF NOT EXISTS editeur VARCHAR(255);
ALTER TABLE documents ALTER COLUMN editeur DROP DEFAULT;
ALTER TABLE documents ALTER COLUMN editeur DROP NOT NULL;
ALTER TABLE documents ADD COLUMN IF NOT EXISTS annee INTEGER;
ALTER TABLE documents ALTER COLUMN annee DROP DEFAULT;
ALTER TABLE documents ALTER COLUMN annee DROP NOT NULL;
ALTER TABLE documents ADD COLUMN IF NOT EXISTS langue VARCHAR(50) DEFAULT 'Français';
ALTER TABLE documents ALTER COLUMN langue SET DEFAULT 'Français';
ALTER TABLE documents ADD COLUMN IF NOT EXISTS categorie VARCHAR(100);
ALTER TABLE documents ALTER COLUMN categorie DROP DEFAULT;
ALTER TABLE documents ADD COLUMN IF NOT EXISTS cote VARCHAR(50);
ALTER TABLE documents ALTER COLUMN cote DROP DEFAULT;
ALTER TABLE documents ALTER COLUMN cote DROP NOT NULL;
ALTER TABLE documents ADD COLUMN IF NOT EXISTS indice_dewey VARCHAR(20);
ALTER TABLE documents ALTER COLUMN indice_dewey DROP DEFAULT;
ALTER TABLE documents ALTER COLUMN indice_dewey DROP NOT NULL;
ALTER TABLE documents ADD COLUMN IF NOT EXISTS localisation VARCHAR(100);
ALTER TABLE documents ALTER COLUMN localisation DROP DEFAULT;
ALTER TABLE documents ALTER COLUMN localisation DROP NOT NULL;
ALTER TABLE documents ADD COLUMN IF NOT EXISTS resume TEXT;
ALTER TABLE documents ALTER COLUMN resume DROP DEFAULT;
ALTER TABLE documents ALTER COLUMN resume DROP NOT NULL;
ALTER TABLE documents ADD COLUMN IF NOT EXISTS mots_cles VARCHAR(255);
ALTER TABLE documents ALTER COLUMN mots_cles DROP DEFAULT;
ALTER TABLE documents ALTER COLUMN mots_cles DROP NOT NULL;
ALTER TABLE documents ADD COLUMN IF NOT EXISTS disponible SMALLINT DEFAULT 1;
ALTER TABLE documents ALTER COLUMN disponible SET DEFAULT 1;
ALTER TABLE documents ADD COLUMN IF NOT EXISTS couleur VARCHAR(50) DEFAULT '#101B33';
ALTER TABLE documents ALTER COLUMN couleur SET DEFAULT '#101B33';
ALTER TABLE documents ALTER COLUMN couleur DROP NOT NULL;
ALTER TABLE documents ADD COLUMN IF NOT EXISTS couverture_url VARCHAR(255);
ALTER TABLE documents ALTER COLUMN couverture_url DROP DEFAULT;
ALTER TABLE documents ALTER COLUMN couverture_url DROP NOT NULL;
ALTER TABLE documents ADD COLUMN IF NOT EXISTS type_document VARCHAR(20) DEFAULT 'livre';
ALTER TABLE documents ALTER COLUMN type_document SET DEFAULT 'livre';
ALTER TABLE documents ADD COLUMN IF NOT EXISTS nb_pages INTEGER;
ALTER TABLE documents ALTER COLUMN nb_pages DROP DEFAULT;
ALTER TABLE documents ALTER COLUMN nb_pages DROP NOT NULL;
ALTER TABLE documents ADD COLUMN IF NOT EXISTS format VARCHAR(30);
ALTER TABLE documents ALTER COLUMN format DROP DEFAULT;
ALTER TABLE documents ALTER COLUMN format DROP NOT NULL;
ALTER TABLE documents ADD COLUMN IF NOT EXISTS illustrations VARCHAR(30);
ALTER TABLE documents ALTER COLUMN illustrations DROP DEFAULT;
ALTER TABLE documents ALTER COLUMN illustrations DROP NOT NULL;
ALTER TABLE documents ADD COLUMN IF NOT EXISTS source_resume VARCHAR(50);
ALTER TABLE documents ALTER COLUMN source_resume DROP DEFAULT;
ALTER TABLE documents ALTER COLUMN source_resume DROP NOT NULL;
ALTER TABLE documents ADD COLUMN IF NOT EXISTS fichier_numerique VARCHAR(255);
ALTER TABLE documents ALTER COLUMN fichier_numerique DROP DEFAULT;
ALTER TABLE documents ALTER COLUMN fichier_numerique DROP NOT NULL;
ALTER TABLE documents ADD COLUMN IF NOT EXISTS date_ajout TIMESTAMP(0) DEFAULT app_now();
ALTER TABLE documents ALTER COLUMN date_ajout SET DEFAULT app_now();
-- document_copies
ALTER TABLE document_copies ADD COLUMN IF NOT EXISTS document_id INTEGER;
ALTER TABLE document_copies ALTER COLUMN document_id DROP DEFAULT;
ALTER TABLE document_copies ADD COLUMN IF NOT EXISTS code_barre VARCHAR(100);
ALTER TABLE document_copies ALTER COLUMN code_barre DROP DEFAULT;
ALTER TABLE document_copies ADD COLUMN IF NOT EXISTS numero_exemplaire INTEGER DEFAULT 1;
ALTER TABLE document_copies ALTER COLUMN numero_exemplaire SET DEFAULT 1;
ALTER TABLE document_copies ADD COLUMN IF NOT EXISTS etat VARCHAR(10) DEFAULT 'bon';
ALTER TABLE document_copies ALTER COLUMN etat SET DEFAULT 'bon';
ALTER TABLE document_copies ADD COLUMN IF NOT EXISTS statut VARCHAR(15) DEFAULT 'disponible';
ALTER TABLE document_copies ALTER COLUMN statut SET DEFAULT 'disponible';
ALTER TABLE document_copies ADD COLUMN IF NOT EXISTS date_acquisition TIMESTAMP(0) DEFAULT app_now();
ALTER TABLE document_copies ALTER COLUMN date_acquisition SET DEFAULT app_now();
-- loans
ALTER TABLE loans ADD COLUMN IF NOT EXISTS document_id INTEGER;
ALTER TABLE loans ALTER COLUMN document_id DROP DEFAULT;
ALTER TABLE loans ADD COLUMN IF NOT EXISTS copy_id INTEGER;
ALTER TABLE loans ALTER COLUMN copy_id DROP DEFAULT;
ALTER TABLE loans ALTER COLUMN copy_id DROP NOT NULL;
ALTER TABLE loans ADD COLUMN IF NOT EXISTS user_id INTEGER;
ALTER TABLE loans ALTER COLUMN user_id DROP DEFAULT;
ALTER TABLE loans ADD COLUMN IF NOT EXISTS date_emprunt TIMESTAMP(0) DEFAULT app_now();
ALTER TABLE loans ALTER COLUMN date_emprunt SET DEFAULT app_now();
ALTER TABLE loans ADD COLUMN IF NOT EXISTS date_retour_prevue TIMESTAMP(0);
ALTER TABLE loans ALTER COLUMN date_retour_prevue DROP DEFAULT;
ALTER TABLE loans ADD COLUMN IF NOT EXISTS date_retour_reelle TIMESTAMP(0);
ALTER TABLE loans ALTER COLUMN date_retour_reelle DROP DEFAULT;
ALTER TABLE loans ALTER COLUMN date_retour_reelle DROP NOT NULL;
ALTER TABLE loans ADD COLUMN IF NOT EXISTS statut VARCHAR(15) DEFAULT 'en_cours';
ALTER TABLE loans ALTER COLUMN statut SET DEFAULT 'en_cours';
ALTER TABLE loans ADD COLUMN IF NOT EXISTS renouvellements_count INTEGER DEFAULT 0;
ALTER TABLE loans ALTER COLUMN renouvellements_count SET DEFAULT 0;
ALTER TABLE loans ADD COLUMN IF NOT EXISTS notes VARCHAR(255);
ALTER TABLE loans ALTER COLUMN notes DROP DEFAULT;
ALTER TABLE loans ALTER COLUMN notes DROP NOT NULL;
ALTER TABLE loans ADD COLUMN IF NOT EXISTS retour_declare TIMESTAMP(0);
ALTER TABLE loans ALTER COLUMN retour_declare DROP DEFAULT;
ALTER TABLE loans ALTER COLUMN retour_declare DROP NOT NULL;
ALTER TABLE loans ADD COLUMN IF NOT EXISTS remis_par INTEGER;
ALTER TABLE loans ALTER COLUMN remis_par DROP DEFAULT;
ALTER TABLE loans ALTER COLUMN remis_par DROP NOT NULL;
ALTER TABLE loans ADD COLUMN IF NOT EXISTS recu_par INTEGER;
ALTER TABLE loans ALTER COLUMN recu_par DROP DEFAULT;
ALTER TABLE loans ALTER COLUMN recu_par DROP NOT NULL;
-- borrow_requests
ALTER TABLE borrow_requests ADD COLUMN IF NOT EXISTS document_id INTEGER;
ALTER TABLE borrow_requests ALTER COLUMN document_id DROP DEFAULT;
ALTER TABLE borrow_requests ADD COLUMN IF NOT EXISTS user_id INTEGER;
ALTER TABLE borrow_requests ALTER COLUMN user_id DROP DEFAULT;
ALTER TABLE borrow_requests ADD COLUMN IF NOT EXISTS date_demande TIMESTAMP(0) DEFAULT app_now();
ALTER TABLE borrow_requests ALTER COLUMN date_demande SET DEFAULT app_now();
ALTER TABLE borrow_requests ADD COLUMN IF NOT EXISTS statut VARCHAR(15) DEFAULT 'en_attente';
ALTER TABLE borrow_requests ALTER COLUMN statut SET DEFAULT 'en_attente';
ALTER TABLE borrow_requests ADD COLUMN IF NOT EXISTS motif_refus VARCHAR(255);
ALTER TABLE borrow_requests ALTER COLUMN motif_refus DROP DEFAULT;
ALTER TABLE borrow_requests ALTER COLUMN motif_refus DROP NOT NULL;
ALTER TABLE borrow_requests ADD COLUMN IF NOT EXISTS date_traitement TIMESTAMP(0);
ALTER TABLE borrow_requests ALTER COLUMN date_traitement DROP DEFAULT;
ALTER TABLE borrow_requests ALTER COLUMN date_traitement DROP NOT NULL;
ALTER TABLE borrow_requests ADD COLUMN IF NOT EXISTS bibliothecaire_id INTEGER;
ALTER TABLE borrow_requests ALTER COLUMN bibliothecaire_id DROP DEFAULT;
ALTER TABLE borrow_requests ALTER COLUMN bibliothecaire_id DROP NOT NULL;
-- reservations
ALTER TABLE reservations ADD COLUMN IF NOT EXISTS document_id INTEGER;
ALTER TABLE reservations ALTER COLUMN document_id DROP DEFAULT;
ALTER TABLE reservations ADD COLUMN IF NOT EXISTS user_id INTEGER;
ALTER TABLE reservations ALTER COLUMN user_id DROP DEFAULT;
ALTER TABLE reservations ADD COLUMN IF NOT EXISTS date_reservation TIMESTAMP(0) DEFAULT app_now();
ALTER TABLE reservations ALTER COLUMN date_reservation SET DEFAULT app_now();
ALTER TABLE reservations ADD COLUMN IF NOT EXISTS date_expiration TIMESTAMP(0);
ALTER TABLE reservations ALTER COLUMN date_expiration DROP DEFAULT;
ALTER TABLE reservations ALTER COLUMN date_expiration DROP NOT NULL;
ALTER TABLE reservations ADD COLUMN IF NOT EXISTS rang_file INTEGER DEFAULT 1;
ALTER TABLE reservations ALTER COLUMN rang_file SET DEFAULT 1;
ALTER TABLE reservations ADD COLUMN IF NOT EXISTS statut VARCHAR(15) DEFAULT 'en_attente';
ALTER TABLE reservations ALTER COLUMN statut SET DEFAULT 'en_attente';
-- digital_resources
ALTER TABLE digital_resources ADD COLUMN IF NOT EXISTS document_id INTEGER;
ALTER TABLE digital_resources ALTER COLUMN document_id DROP DEFAULT;
ALTER TABLE digital_resources ALTER COLUMN document_id DROP NOT NULL;
ALTER TABLE digital_resources ADD COLUMN IF NOT EXISTS titre VARCHAR(255);
ALTER TABLE digital_resources ALTER COLUMN titre DROP DEFAULT;
ALTER TABLE digital_resources ADD COLUMN IF NOT EXISTS auteur VARCHAR(255);
ALTER TABLE digital_resources ALTER COLUMN auteur DROP DEFAULT;
ALTER TABLE digital_resources ADD COLUMN IF NOT EXISTS directeur_recherche VARCHAR(255);
ALTER TABLE digital_resources ALTER COLUMN directeur_recherche DROP DEFAULT;
ALTER TABLE digital_resources ALTER COLUMN directeur_recherche DROP NOT NULL;
ALTER TABLE digital_resources ADD COLUMN IF NOT EXISTS filiere VARCHAR(150);
ALTER TABLE digital_resources ALTER COLUMN filiere DROP DEFAULT;
ALTER TABLE digital_resources ADD COLUMN IF NOT EXISTS cycle VARCHAR(20) DEFAULT 'Master';
ALTER TABLE digital_resources ALTER COLUMN cycle SET DEFAULT 'Master';
ALTER TABLE digital_resources ADD COLUMN IF NOT EXISTS annee_academique VARCHAR(20) DEFAULT '2023-2024';
ALTER TABLE digital_resources ALTER COLUMN annee_academique SET DEFAULT '2023-2024';
ALTER TABLE digital_resources ADD COLUMN IF NOT EXISTS session_soutenance VARCHAR(50) DEFAULT 'Session de Juillet';
ALTER TABLE digital_resources ALTER COLUMN session_soutenance SET DEFAULT 'Session de Juillet';
ALTER TABLE digital_resources ALTER COLUMN session_soutenance DROP NOT NULL;
ALTER TABLE digital_resources ADD COLUMN IF NOT EXISTS note_mention VARCHAR(50) DEFAULT 'Très Bien';
ALTER TABLE digital_resources ALTER COLUMN note_mention SET DEFAULT 'Très Bien';
ALTER TABLE digital_resources ALTER COLUMN note_mention DROP NOT NULL;
ALTER TABLE digital_resources ADD COLUMN IF NOT EXISTS resume TEXT;
ALTER TABLE digital_resources ALTER COLUMN resume DROP DEFAULT;
ALTER TABLE digital_resources ALTER COLUMN resume DROP NOT NULL;
ALTER TABLE digital_resources ADD COLUMN IF NOT EXISTS mots_cles VARCHAR(255);
ALTER TABLE digital_resources ALTER COLUMN mots_cles DROP DEFAULT;
ALTER TABLE digital_resources ALTER COLUMN mots_cles DROP NOT NULL;
ALTER TABLE digital_resources ADD COLUMN IF NOT EXISTS fichier_path VARCHAR(255);
ALTER TABLE digital_resources ALTER COLUMN fichier_path DROP DEFAULT;
ALTER TABLE digital_resources ALTER COLUMN fichier_path DROP NOT NULL;
ALTER TABLE digital_resources ADD COLUMN IF NOT EXISTS contenu_texte TEXT;
ALTER TABLE digital_resources ALTER COLUMN contenu_texte DROP DEFAULT;
ALTER TABLE digital_resources ALTER COLUMN contenu_texte DROP NOT NULL;
ALTER TABLE digital_resources ADD COLUMN IF NOT EXISTS telechargeable SMALLINT DEFAULT 1;
ALTER TABLE digital_resources ALTER COLUMN telechargeable SET DEFAULT 1;
ALTER TABLE digital_resources ADD COLUMN IF NOT EXISTS nb_vues INTEGER DEFAULT 0;
ALTER TABLE digital_resources ALTER COLUMN nb_vues SET DEFAULT 0;
ALTER TABLE digital_resources ADD COLUMN IF NOT EXISTS nb_telechargements INTEGER DEFAULT 0;
ALTER TABLE digital_resources ALTER COLUMN nb_telechargements SET DEFAULT 0;
ALTER TABLE digital_resources ADD COLUMN IF NOT EXISTS date_publication TIMESTAMP(0) DEFAULT app_now();
ALTER TABLE digital_resources ALTER COLUMN date_publication SET DEFAULT app_now();
-- favorites
ALTER TABLE favorites ADD COLUMN IF NOT EXISTS user_id INTEGER;
ALTER TABLE favorites ALTER COLUMN user_id DROP DEFAULT;
ALTER TABLE favorites ADD COLUMN IF NOT EXISTS document_id INTEGER;
ALTER TABLE favorites ALTER COLUMN document_id DROP DEFAULT;
ALTER TABLE favorites ADD COLUMN IF NOT EXISTS date_ajout TIMESTAMP(0) DEFAULT app_now();
ALTER TABLE favorites ALTER COLUMN date_ajout SET DEFAULT app_now();
-- notifications
ALTER TABLE notifications ADD COLUMN IF NOT EXISTS user_id INTEGER;
ALTER TABLE notifications ALTER COLUMN user_id DROP DEFAULT;
ALTER TABLE notifications ADD COLUMN IF NOT EXISTS titre VARCHAR(255);
ALTER TABLE notifications ALTER COLUMN titre DROP DEFAULT;
ALTER TABLE notifications ADD COLUMN IF NOT EXISTS message TEXT;
ALTER TABLE notifications ALTER COLUMN message DROP DEFAULT;
ALTER TABLE notifications ADD COLUMN IF NOT EXISTS type VARCHAR(15) DEFAULT 'systeme';
ALTER TABLE notifications ALTER COLUMN type SET DEFAULT 'systeme';
ALTER TABLE notifications ADD COLUMN IF NOT EXISTS lu SMALLINT DEFAULT 0;
ALTER TABLE notifications ALTER COLUMN lu SET DEFAULT 0;
ALTER TABLE notifications ADD COLUMN IF NOT EXISTS date_creation TIMESTAMP(0) DEFAULT app_now();
ALTER TABLE notifications ALTER COLUMN date_creation SET DEFAULT app_now();
-- settings
ALTER TABLE settings ADD COLUMN IF NOT EXISTS cle VARCHAR(50);
ALTER TABLE settings ALTER COLUMN cle DROP DEFAULT;
ALTER TABLE settings ADD COLUMN IF NOT EXISTS valeur VARCHAR(255);
ALTER TABLE settings ALTER COLUMN valeur DROP DEFAULT;
ALTER TABLE settings ADD COLUMN IF NOT EXISTS description VARCHAR(255);
ALTER TABLE settings ALTER COLUMN description DROP DEFAULT;
ALTER TABLE settings ALTER COLUMN description DROP NOT NULL;
-- pmb_import_map
ALTER TABLE pmb_import_map ADD COLUMN IF NOT EXISTS entite VARCHAR(30);
ALTER TABLE pmb_import_map ALTER COLUMN entite DROP DEFAULT;
ALTER TABLE pmb_import_map ADD COLUMN IF NOT EXISTS base VARCHAR(64);
ALTER TABLE pmb_import_map ALTER COLUMN base DROP DEFAULT;
ALTER TABLE pmb_import_map ADD COLUMN IF NOT EXISTS pmb_id INTEGER;
ALTER TABLE pmb_import_map ALTER COLUMN pmb_id DROP DEFAULT;
ALTER TABLE pmb_import_map ADD COLUMN IF NOT EXISTS new_id INTEGER;
ALTER TABLE pmb_import_map ALTER COLUMN new_id DROP DEFAULT;
ALTER TABLE pmb_import_map ADD COLUMN IF NOT EXISTS date_import TIMESTAMP(0) DEFAULT app_now();
ALTER TABLE pmb_import_map ALTER COLUMN date_import SET DEFAULT app_now();
