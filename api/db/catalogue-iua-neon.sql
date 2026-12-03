-- =====================================================================
--  PMB IUA : catalogue de la bibliothèque (export Excel de PMB, base « biblio »)
--  741 notices, 703 exemplaires.
--  À coller en entier dans le SQL Editor de console.neon.tech, puis « Run ».
--  Peut être relancé sans créer de doublons.
--  Généré le 2026-12-02.
-- =====================================================================

-- ---------------------------------------------------------------- Tables (sans effet si elles existent déjà)
-- =====================================================================
--  PMB IUA — schéma PostgreSQL (Neon)
--  Équivalent de schema.sql + schema_update.sql + migration_2026_11.sql (MySQL).
--  Idempotent : peut être rejoué sans risque (npm run db:init).
--  Les dates sont des TIMESTAMP sans fuseau, à l'heure de la bibliothèque
--  (Abidjan = UTC+0), comme dans l'ancienne base MySQL.
-- =====================================================================

CREATE EXTENSION IF NOT EXISTS unaccent;

-- Recherche insensible à la casse ET aux accents (comme utf8mb4_unicode_ci sous MySQL)
CREATE OR REPLACE FUNCTION f_unaccent(text) RETURNS text
  LANGUAGE sql IMMUTABLE PARALLEL SAFE STRICT
  AS $$ SELECT lower(public.unaccent('public.unaccent'::regdictionary, $1)) $$;

-- Heure de la bibliothèque (fuseau injecté par scripts/db-init.js depuis APP_TIMEZONE).
-- Utilisée à la place de NOW() : fonctionne aussi derrière le pooler Neon (PgBouncer).
CREATE OR REPLACE FUNCTION app_now() RETURNS timestamp(0)
  LANGUAGE sql STABLE
  AS $$ SELECT (now() AT TIME ZONE 'Africa/Abidjan')::timestamp(0) $$;

-- ---------------------------------------------------------------- Utilisateurs
CREATE TABLE IF NOT EXISTS users (
  id            SERIAL PRIMARY KEY,
  nom           VARCHAR(255) NOT NULL,
  prenom        VARCHAR(100),
  email         VARCHAR(255) NOT NULL,
  telephone     VARCHAR(50),
  matricule     VARCHAR(50),
  filiere       VARCHAR(100),
  photo         VARCHAR(255),
  mot_de_passe  VARCHAR(255) NOT NULL,
  role          VARCHAR(20) NOT NULL DEFAULT 'adherent'
                CHECK (role IN ('admin','bibliothecaire','adherent','visiteur')),
  statut        VARCHAR(20) NOT NULL DEFAULT 'actif'
                CHECK (statut IN ('actif','suspendu','en_attente')),
  date_creation TIMESTAMP(0) NOT NULL DEFAULT app_now()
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
  pays  VARCHAR(100) DEFAULT 'Côte d''Ivoire'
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
  isbn              VARCHAR(50),
  auteur            VARCHAR(255) NOT NULL,
  editeur           VARCHAR(255),
  annee             INTEGER DEFAULT 2024,
  langue            VARCHAR(50) NOT NULL DEFAULT 'Français',
  categorie         VARCHAR(100) NOT NULL,
  cote              VARCHAR(50),
  localisation      VARCHAR(100) DEFAULT 'Rayon B — Étagère 4',
  resume            TEXT,
  mots_cles         VARCHAR(255),
  disponible        SMALLINT NOT NULL DEFAULT 1,
  couleur           VARCHAR(50) DEFAULT '#101B33',
  couverture_url    VARCHAR(255),
  type_document     VARCHAR(20) NOT NULL DEFAULT 'livre'
                    CHECK (type_document IN ('livre','memoire','these','revue','cours')),
  nb_pages          INTEGER DEFAULT 320,
  fichier_numerique VARCHAR(255),
  date_ajout        TIMESTAMP(0) NOT NULL DEFAULT app_now()
);
CREATE INDEX IF NOT EXISTS idx_documents_categorie ON documents (categorie);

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
  notes                 VARCHAR(255)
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


-- Données de référence (idempotent). Les comptes par défaut sont créés par scripts/db-init.js.

INSERT INTO settings (cle, valeur, description) VALUES
('duree_pret_jours', '14', 'Durée standard d''un emprunt en jours'),
('max_emprunts_simultanes', '3', 'Nombre maximum de documents empruntés simultanément'),
('max_renouvellements', '2', 'Nombre maximum de prolongations par emprunt'),
('jours_prolongation', '7', 'Nombre de jours ajoutés lors d''un renouvellement'),
('delai_recuperation_reservation_heures', '48', 'Délai pour récupérer un document réservé'),
('jours_retard_suspension', '10', 'Jours de retard au-delà desquels le compte est suspendu automatiquement'),
('nom_bibliotheque', 'Bibliothèque — Institut Universitaire d''Abidjan', 'Nom affiché de la bibliothèque'),
('email_contact', 'bibliotheque@iua.ci', 'Adresse de contact de la bibliothèque'),
('alerte_retard_active', '1', 'Notifications automatiques de retard (1 = oui, 0 = non)')
ON CONFLICT (cle) DO NOTHING;

INSERT INTO categories (nom, code, description) VALUES
('Informatique & Génie Logiciel', 'INFO-GL', 'Développement web/mobile, architecture logicielle, bases de données'),
('Réseaux & Cybersécurité', 'INFO-SEC', 'Administration systèmes, cloud computing, sécurité informatique'),
('Droit Privé & Droit des Affaires', 'DROIT-PRV', 'Droit des sociétés, contrats commerciaux, droit social OHADA'),
('Droit Public & Relations Internationales', 'DROIT-PUB', 'Droit constitutionnel, finances publiques, diplomatie'),
('Sciences Économiques & Gestion', 'ECO-GEST', 'Microéconomie, macroéconomie, management stratégique'),
('Finance, Banque & Assurance', 'FIN-BNQ', 'Marchés financiers, analyse financière, fintech, microfinance'),
('Marketing, Commerce & Communication', 'MKT-COM', 'Marketing digital, stratégie de marque, relation client'),
('Sciences Générales & Mathématiques', 'SCI-MATH', 'Algèbre, analyse, statistiques, physique'),
('Littérature, Culture & Histoire', 'LIT-HIS', 'Romans classiques, histoire de l''Afrique et générale')
ON CONFLICT (nom) DO NOTHING;

INSERT INTO locations (nom, batiment, salle, rayon, etagere) VALUES
('Rayon A — Étagère 1', 'Bibliothèque centrale', 'Salle de lecture', 'A', '1'),
('Rayon A — Étagère 2', 'Bibliothèque centrale', 'Salle de lecture', 'A', '2'),
('Rayon B — Étagère 4', 'Bibliothèque centrale', 'Salle de lecture', 'B', '4'),
('Rayon C — Étagère 3', 'Bibliothèque centrale', 'Salle de lecture', 'C', '3'),
('Rayon C — Étagère 4', 'Bibliothèque centrale', 'Salle de lecture', 'C', '4')
ON CONFLICT (nom) DO NOTHING;

INSERT INTO digital_resources (titre, auteur, directeur_recherche, filiere, cycle, annee_academique, session_soutenance, note_mention, resume, mots_cles, fichier_path, telechargeable)
SELECT v.* FROM (VALUES
(
  'Conception et sécurisation d''une plateforme de vote électronique universitaire basée sur la cryptographie asymétrique',
  'KONE Abdoulaye', 'Dr. KOUAME Konan (Maître de Conférences)', 'Informatique & Génie Logiciel', 'Master', '2023-2024',
  'Session de Septembre 2024', 'Mention Très Bien (17.5/20)',
  'Ce mémoire propose une architecture complète et résiliente pour organiser les élections étudiantes et délibérations académiques de l''IUA avec intégrité cryptographique, anonymat des votes et auditabilité sans tiers de confiance.',
  'vote électronique, cryptographie, sécurité des systèmes, react, api rest, audit', NULL::varchar, 1::smallint
),
(
  'Mise en place d''un SOC (Security Operations Center) et détection d''intrusions par Machine Learning au sein d''un réseau universitaire',
  'TOURE Fatoumata', 'Pr. DIABATE Sékou', 'Réseaux & Cybersécurité', 'Master', '2023-2024',
  'Session de Juillet 2024', 'Mention Très Bien avec Félicitations (18.5/20)',
  'Étude approfondie de la cartographie des vulnérabilités de l''infrastructure informatique d''une université, déploiement d''un SIEM Wazuh couplé à un classifieur de trafic anormal pour neutraliser les attaques DDoS et exfiltrations.',
  'cybersécurité, SOC, SIEM, machine learning, IDS/IPS, réseau campus', NULL, 1
),
(
  'Le cadre juridique de la protection des données personnelles à l''ère de l''IA dans l''espace OHADA et en Côte d''Ivoire',
  'BAMBA Mariam', 'Dr. N''GUESSAN Yao (Agrégé des Facultés de Droit)', 'Droit Privé & Droit des Affaires', 'Master', '2022-2023',
  'Session de Décembre 2023', 'Mention Très Bien (17/20)',
  'Analyse comparative de la loi ivoirienne n° 2013-450 et des directives internationales face aux défis soulevés par les algorithmes prédictifs et les modèles de langage dans les entreprises et services bancaires.',
  'protection des données, droit ohada, rgpd, conformité juridique, intelligence artificielle', NULL, 1
),
(
  'Transformation digitale et résilience financière des banques de détail face à la concurrence des FinTechs dans l''UEMOA',
  'YAO Kouamé Jean-Christophe', 'Pr. CISSE Mamadou', 'Finance, Banque & Assurance', 'Master', '2023-2024',
  'Session de Septembre 2024', 'Mention Bien (15.5/20)',
  'Évaluation économétrique de l''adoption des services de mobile banking et des néobanques sur la rentabilité (ROA/ROE) et le taux de bancarisation des populations actives en Afrique de l''Ouest.',
  'fintech, mobile banking, inclusion financière, uemoa, rentabilité bancaire, bceao', NULL, 1
),
(
  'Optimisation de l''expérience utilisateur (UX/UI) et son impact sur la fidélisation des utilisateurs d''applications EdTech',
  'DIALLO Amadou', 'Mme KOFFI Patricia', 'Marketing, Commerce & Communication', 'Licence', '2023-2024',
  'Session de Juin 2024', 'Mention Très Bien (16.5/20)',
  'Enquête empirique auprès de 500 étudiants de l''IUA analysant les leviers d''ergonomie cognitive, le responsive design et la gamification pour accroître l''assiduité sur les plateformes de e-learning.',
  'UX/UI, e-learning, ergonomie cognitive, fidélisation, marketing digital', NULL, 1
)
) AS v(titre, auteur, directeur_recherche, filiere, cycle, annee_academique, session_soutenance, note_mention, resume, mots_cles, fichier_path, telechargeable)
WHERE NOT EXISTS (SELECT 1 FROM digital_resources d WHERE d.titre = v.titre);


BEGIN;

-- ---------------------------------------------------------------- Tables de transit
DROP TABLE IF EXISTS _xl_notices;
DROP TABLE IF EXISTS _xl_copies;
CREATE TABLE _xl_notices (
  pmb_id INTEGER PRIMARY KEY, titre VARCHAR(255), isbn VARCHAR(50), auteur VARCHAR(255), editeur VARCHAR(255),
  annee INTEGER, langue VARCHAR(50), categorie VARCHAR(100), cote VARCHAR(50), localisation VARCHAR(100),
  resume TEXT, mots_cles VARCHAR(255), couleur VARCHAR(50), type_document VARCHAR(20), nb_pages INTEGER,
  date_ajout TIMESTAMP(0), filiere VARCHAR(150), cycle VARCHAR(20), new_id INTEGER
);
CREATE TABLE _xl_copies (
  pmb_id INTEGER, code_barre VARCHAR(100), notice INTEGER, numero INTEGER, date TIMESTAMP(0)
);
INSERT INTO _xl_notices (pmb_id, titre, isbn, auteur, editeur, annee, langue, categorie, cote, localisation, resume, mots_cles, couleur, type_document, nb_pages, date_ajout, filiere, cycle) VALUES
(8, 'Introduction aux méthodes de recherche en communication', '978-2-89105-948-0', 'Luc BONNEVILLE, Sylvie GROSJEAN, Martine LAGACE', 'Gaëtan morin', 2007, 'Français', 'Sciences sociales', '302.2 BON', 'Bibliothèque principale — communication', 'Rédigé dans une langue simple et vivante,introduction aux méthodes de recherche en communication initie efficacement l''étudiant à la recherche en communication.Il lui offre notamment la possibilité de réfléchir et de développer,à l''aide d''instruments spécifiques de collectes de données,des outils qui lui permettront de mener à bien une recherche qualitative,quantitative ou mixte.

Gloss.Bibliogr.', 'communication recherche methodologie', '#101B33', 'livre', 237, '2015-07-28 10:15:42', NULL, NULL),
(9, 'Introductory econometrics', '978-1-11-153104-1', 'Jeffrey M. WOOLDRIGE', 'South western', 2013, 'Anglais', 'Sciences sociales', '330.6 WOO', 'Bibliothèque principale — Economie', 'ECONOMETRIE introductive est organisée autour du type de données en cours d''analyse avec une approche systématique, où les hypothèses sont introduites que comme ils sont nécessaires pour obtenir un certain résultat. Cette approche simplifie l''exposition et fait la matière du texte plus facile pour les étudiants à comprendre. Emballé avec des applications pertinentes en temps opportun le texte met l''accent sur des exemples qui ont des implications pour la politique ou fournissent des preuves pour ou contre les théories économiques. Plus de 100 ensembles de données intrigantes sont maintenant disponibles en six formats pour votre flexibilité de l''enseignement. Une richesse de ressources nouvelles et révisées d''instructeur, écrit par l''auteur, est fourni sans coût pour l''instructeur. Le manuel de l''instructeur avec Solutions contient des réponses à tous les problèmes et exercices, l''enseignement de conseils sur la façon de présenter la matière dans chaque chapitre et aussi des sources pour chacun des fichiers de données, avec de nombreuses suggestions sur la façon de les utiliser sur des ensembles de problèmes, les examens, et la durée papiers. Diapositives PowerPoint® et diapositives Word® scientifique sont également de nouveau à cette édition. La mise à jour des données Manuel Set est également disponible pour aider les instructeurs présentent les derniers développements émergents dans le domaine. Donnez à vos élèves une compréhension complète de la façon dont l''économétrie est véritablement utile pour répondre aux questions dans les affaires, l''évaluation des politiques et des environnements de prévision avec ECONOMETRIE INTRODUCTION: une approche moderne, 5E.

Append.Ref.Gloss.Index', 'econometrie approche moderne diapositive powerpoint diapositive word scientifique', '#1F4E79', 'livre', 881, '2015-07-28 11:40:41', NULL, NULL),
(10, 'An introduction to statistics', '978-0-19-544125-3', 'Michael HAAN', 'Oxford university press', 2013, 'Anglais', 'Sciences sociales', '310 HAA', 'Bibliothèque principale — Statistique', 'Une introduction aux statistiques pour les sciences sociales canadiennes, Second Édition Aide les élèves pour la première fois d''établir une base solide dans les méthodes de recherche quantitative, ce texte canadienne rez-up utilise un ton de conversation, une foule de problèmes et d''exercices pratiques, et des exemples clairs pour enseigner la langue universelle des statistiques.

Append.Index', 'statistiques methodes sciences sociales', '#7A2E2E', 'livre', 263, '2015-07-28 12:07:14', NULL, NULL),
(11, 'Economie sociale et innovation sociale', '978-2-7605-1508-6', 'CIRIEC (centre intedisciplinaire de recherche et d''information sur les entreprises collectives, Guy BELLEMARE, Jacques L. BOUCHER', 'Presses de l''université du Québec', 2007, 'Français', 'Sciences sociales', '330 CIR', 'Bibliothèque principale — Economie', 'Bibliogr.', 'economie innovation sociale association', '#2E5E4E', 'livre', 252, '2015-07-28 12:51:09', NULL, NULL),
(12, 'La gestion des opérations et de la production', '978-2-89105-196-5', 'Jean NOLLET, Joseph KELADA, Mattio O. DIORIO', 'Gaëtan morin', 1986, 'Français', 'Sciences appliquées', '658.5 NOL', 'Bibliothèque principale — Gestion de l''entreprise', 'Le présent ouvrage traite de la gestion des opérations et de la production tant dans les secteurs primaire,secondaire que tertiaire.Les auteurs y présentent les principaux concepts?approches et techniques de même que certains problèmes directement reliés à la production des biens et des services.

Annexes.Index', 'gestion production gestion operations qualite ordonnancement approvisionnement stock', '#5B3A7A', 'livre', 896, '2015-07-28 13:48:42', NULL, NULL),
(13, 'Une francophonie en quête de sens', '978-2-7637-2334-1', 'Jean-François SIMARD, Abdoul Echraf OUEDRAOGO', 'Les presses de l''université Laval', 2014, 'Français', 'Sciences sociales', '301 SIM', 'Bibliothèque principale — Sociologie', 'Ce livre retrace les moments forts du premier forum mondial de la langue française qui s''est tenu à Québec à l''été 2012.Les plus grands penseurs et les plus ardents militants de la francophonie expriment cet ouvrage leur vision de l''avenir de la langue française et le rôle que devra jouer la société civile pour en assurer la perpétuité.

Préf.JEAN Michaël.Collab.DOUCET Michel,Lemoine Gérard.Bibliogr.', 'sociologie francophonie forum mondial langue francaise', '#8A5A00', 'livre', 429, '2015-07-28 14:18:06', NULL, NULL),
(14, 'De la possibilité de surperformer l''indice BRVM 10', NULL, 'Sylvia Marianne BROBI', NULL, 2013, 'Français', 'Mémoire', '658 BRO', 'Bibliothèque principale — Mémoires', NULL, 'finance brvm indice brvm 10', '#3D4F5C', 'memoire', 71, '2015-07-31 11:16:51', 'Administration des affaires-finance', 'Master'),
(15, 'Asymetrie informationnelle dans la relation banque-PME en Côte d''Ivoire', NULL, 'Franck Hermann Koman', NULL, 2013, 'Français', 'Mémoire', '658 KOM', 'Bibliothèque principale — Mémoires', NULL, 'finance banque pme cote ivoire', '#6B2D5C', 'memoire', 83, '2015-07-31 11:34:01', 'Finance', 'Master'),
(16, 'Impact du déficit budgétaire sur l''inflation en Côte d''Ivoire', NULL, 'Larissa Francine YAO', NULL, 2014, 'Français', 'Mémoire', '330 YAO', 'Bibliothèque principale — Mémoires', NULL, 'economie financiere deficit budgetaire inflation cote ivoire', '#101B33', 'memoire', 58, '2015-07-31 11:49:44', 'Économie financière', 'Master'),
(17, 'Le recouvrement des créances bancaires', NULL, 'A.Rasak HASSOUMI', NULL, 2014, 'Français', 'Mémoire', '340 HAS', 'Bibliothèque principale — Mémoires', NULL, 'droit recouvrement creances bancaires sgbci', '#1F4E79', 'memoire', 83, '2015-07-31 12:13:17', 'Droit des affaires', 'Master'),
(18, 'La qualification du contrat en droit civil', NULL, 'Affoué Aurelia Vanessa EKRA', NULL, 2014, 'Français', 'Mémoire', '340 EKR', 'Bibliothèque principale — Mémoires', NULL, 'droit contrat droit civil', '#7A2E2E', 'memoire', 95, '2015-07-31 12:30:15', 'Droit des affaires', 'Master'),
(19, 'La gestion des risques fiscaux lies à la taxe sur la valeur ajoutée', NULL, 'Bedesse Aymard KOKOLA', NULL, 2015, 'Français', 'Mémoire', '340 KOK', 'Bibliothèque principale — Mémoires', NULL, 'droit risques fiscaux taxe sur valeur ajoutee entreprises ivoiriennes', '#2E5E4E', 'memoire', 72, '2015-07-31 12:43:13', 'Fiscalité des entreprises', 'Master'),
(20, 'Les déterminants de l''épargne intérieure en Côte d''Ivoire', NULL, 'Tcheple Awa COULIBALY', NULL, 2014, 'Français', 'Mémoire', '330 COU', 'Bibliothèque principale — Mémoires', NULL, 'economie epargne interieure croissance economique stationnarite', '#5B3A7A', 'memoire', 83, '2015-07-31 13:02:23', 'Sciences économiques', 'Master'),
(21, 'Code général des impôts', NULL, 'Anonyme', 'PWC', 2015, 'Français', 'Sciences sociales', '343.04 COD', 'Bibliothèque principale — Droit fiscal', 'Convention fiscale.Annexes.Index', 'droit fiscal code impot procedures fiscales textes fiscaux cote ivoire', '#8A5A00', 'livre', 486, '2015-07-31 13:54:09', NULL, NULL),
(22, 'L''agence universitaire de la francophonie en 2014', '000B1697', 'AGENCE UNIVERSITAIRE DE LA FRANCOPHONIE', 'Agence universitaire de la francophonie', 2014, 'Français', 'Sciences sociales', '371 AGE', 'Bibliothèque principale — Généralité', 'www.auf.org.', 'agence universitaire francophone rapport activite', '#3D4F5C', 'livre', 47, '2015-07-31 14:38:18', NULL, NULL),
(23, 'Ancienneté,relations interpersonnelles et performance du personnel du ministère de la fonction publique et de la reforme administrative', NULL, 'Maryse Andrée TCHABOUA', NULL, 2015, 'Français', 'Mémoire', '658 TCH', 'Bibliothèque principale — Gestion des ressources humaines', NULL, 'gestion ressources humaines anciennete performance personnel relations interpersonnelles fonction publique', '#6B2D5C', 'memoire', 73, '2015-08-18 09:20:58', 'Gestion des ressources humaines', 'Master'),
(24, 'Impact de la dette extérieure sur la croissance économique du tchad', NULL, 'Chérif Saleh MAHAMAT', NULL, 2015, 'Français', 'Mémoire', '330 MAH', 'Bibliothèque principale — Economie', NULL, 'economie dette exterieure croissance economique tchad', '#101B33', 'memoire', 71, '2015-08-18 09:43:37', 'Sciences économie', 'Master'),
(26, 'cours(le) de physique de Feyman : Electromagnétisme 2', '978-2-10-059000-1', 'Richard FEYNMAN, Robert LEIGHTON, Matthew SANDS', 'Dunod', 2013, 'Français', 'Non classé', '530 FEY', 'Bibliothèque principale — Physique', 'Ce cours en cinq volumes s''adresse aux étudiants de tous niveaux qui y trouveront selon leurs besoins ,aussi bien les notions de base débarrassées de tout appareil mathématique inutile,que les avancées les plus modernes de cette science passionnantequ''est la physique.

Index', 'electromagnetisme physique', '#7A2E2E', 'livre', 460, '2015-10-16 13:32:10', NULL, NULL),
(27, 'Analyse complexe pour la licence 3', '978-2-10-050074-1', 'Patrice TAUVEL', 'Dunod', 2006, 'Français', 'Mathématique', '515 TAU', 'Bibliothèque principale — Mathématiques', 'Les fonctions holomorphes d''une ou plusieurs variables complexes interviennent dans plusieurs branches des mathématiques et aussi dans d''autres disciplines scientifiques,en particulier en physique.L''étude de ces fonctions est relativementancienne et constitue toujours un domaine de recherche actif.Elles mettent en valeur la position privilégiée de l''analyse complexe,située entre la géométrie différentielle,la topologie,l''analyse fonctionnelle et l''analyse harmonique.Cet ouvrage présente l''ensemble des notions d''analyse complexe habituellement abordées en licence.

Bibliogr.Index', 'analyse complexe series numeriques suites series fonction series entieres fonctions analytiques fonctions holomorphes fonctions meromorphes fonctions harmoniques', '#2E5E4E', 'livre', 201, '2015-10-16 14:09:18', NULL, NULL),
(28, 'Guide de mécanique', '978-2-09-160711-5', 'Jean-Louis FANCHON', 'Nathan', 2008, 'Français', 'Non classé', '531.1 FAN', 'Bibliothèque principale — Mécanique', 'La mécanique et ses principes fondamentaux sont développés en tant que science industrielle.L''ouvrage,conçu,comme des connaissances nécessaires aux applications usuelles de la mécanique.

Annexes,index', 'dynamique statique mecanique fluides cinematique', '#5B3A7A', 'livre', 576, '2015-10-16 14:58:48', NULL, NULL),
(29, 'Chimie générale-tout le cours en fiches', '978-2-10-057020-1', 'Alain SEVIN, Françoise BROCHARD-WYART, Dezarnaud Christine DANDINE, Sophie GRIVEAU, Richard PORTIER, François VOLATRON', 'Dunod', 2012, 'Français', 'Non classé', '541.36 SEV', 'Bibliothèque principale — Chimie', 'Cet ouvrage fait la synthèse en 187 fiches des nombreux domaines abordés par la chimie générale(thermodynamique,atomistique,cinétique des réactions ,liaaisons chimique.

Annexes index', 'thermodynamique chimie generale molecules atome', '#8A5A00', 'livre', 510, '2015-10-16 16:04:10', NULL, NULL),
(30, 'Mathématiques pour les sciences de l''ingénieur-tout le cours en fiches', '978-2-10-057061-4', 'Frédéric BERNARD, Myriam MAUMY-Bernard, Sandie FERRIGNO, Aurélie MULLER-GUEDIN', 'Dunod', 2013, 'Français', 'Mathématique', '378.51 BER', 'Bibliothèque principale — Mathématiques', 'Cet ouvrage présente en 120 fiches les outils mathématiques utiles en sciences de l''ingénieur:algèbre,analyse,probabilités et statistique

Fiches de cours exercices d''application exercices d''entrainement

Index', 'mathematiques algebre analyse probabilite statistique sciences ingenieur', '#3D4F5C', 'livre', 564, '2015-10-16 16:33:16', NULL, NULL),
(31, 'Mini manuel d''électromagnétisme : Electrostatique-magnétostatique', '978-2-10-059124-4', 'Michel HENRY, Abdelhadi KASSIBA', 'Dunod', 2013, 'Français', 'Non classé', '537.2 HEN', 'Bibliothèque principale — Physique', 'Conçu pour faciliter aussi bien l''apprentissage que la révision,les mini manuels proposent un cours concis et richement illustré pour vous accompagner jusqu''à l''examen.Des exemples sous forme d''encarts,des mises en garde,des méthodes et des exercices corrigés complètent le cours.

Cours exercice corrigé

Index', 'electrostatique magnetostatique electromagnetisme', '#6B2D5C', 'livre', 213, '2015-10-19 09:10:06', NULL, NULL),
(32, 'Toute l''analyse de la licence', '978-2-10-058917-3', 'Jean-Pierre ESCOFIER', 'Dunod', 2014, 'Français', 'Mathématique', '515 ESC', 'Bibliothèque principale — Physique', 'L''ouvrage présente les éléments principaux d''analyse enseignés en licence en prenant comme point de départ la construction des nombres réels.Le cours est complété par de nombreux exercices corrigés de difficulté croissante.

Exercices corrigés

Bibliogr.Index', 'analyse fonction suite serie entiere serie numerique', '#101B33', 'livre', 598, '2015-10-19 09:41:58', NULL, NULL),
(33, 'Calcul vectoriel', '978-2-10-058264-8', 'Claire DAVID', 'Dunod', 2012, 'Français', 'Mathématique', '512.5 DAV', 'Bibliothèque principale — Mathématiques', 'Cet ouvrage destiné aux étudiants en première année de licence scientifique,ou aux élèves des classes préparatoires aux grandes écoles,est une introduction au calcul vectoriel;et donc à l''algèbre linéaire.

Exercices corrigés

Bibliogr.Index', 'algebre lineaire calcul vectoriel nombre complexe matrice', '#1F4E79', 'livre', 210, '2015-10-20 09:09:48', NULL, NULL),
(34, 'Maths', '978-2-311-01095-4', 'Pierre BURG', 'Vuibert', 2013, 'Français', 'Mathématique', '378.51 BUR', 'Bibliothèque principale — Mathématiques', 'Strictement conforme aux cursus de première année des licences scientifiques,cet ouvrage permet aux étudiants de renforcer leurs compétences et leur autonomie en mathématiques

Index', 'nombres complexes geometrie fonction exponentielle arithmetique polynomes derivation', '#7A2E2E', 'livre', 250, '2015-10-20 09:32:59', NULL, NULL),
(35, 'Electricité générale : Analyse et synthèse des circuits', '978-2-10-052000-8', 'Tahar NEFFATI', 'Dunod', 2008, 'Français', 'Non classé', '537 NEF', 'Bibliothèque principale — Physique', 'Ce cours complet d''électricité est destiné aux étudiants en IUT et en licences.Sont exposées les notions importantes sur les circuits électriques et sur leurs méthodes d''analyse en régime statique et en régime sinusoïdal.Sont ensuite traitées la modélisation et la caractérisation des quadripôles,qui est une introduction à l''électronique.

Exercices corrigés

Index', 'electricite circuit analyse harmonique', '#2E5E4E', 'livre', 310, '2015-10-20 09:46:43', NULL, NULL),
(36, 'Electricité en 19 fiches : Régimes sinusoïdal et non-sinusoïdal', '978-2-10-059994-3', 'Guy CHATEIGNER, Michel BOËS, Jean-Paul CHOPIN, Daniel VERKINDERE', 'Dunod', 2008, 'Français', 'Non classé', '537 CHA', 'Bibliothèque principale — Physique', 'Conçu pour faciliter aussi bien l''apprentissage que les révisions,la collection express vous propose une présentation simple et concise de l''électricité en 19 fiches pédagogiques.', 'electricite regimes sinusoidal regimes non sinusoidal', '#5B3A7A', 'livre', 159, '2015-10-20 10:05:48', NULL, NULL),
(37, 'Mathématiques L1', '978-2-7298-7750-7', 'Abdelaziz EL KAABOUCHI', 'Ellipses', 2013, 'Français', 'Mathématique', '378.51 ELK', 'Bibliothèque principale — Mathématiques', 'Cet ouvrage est un outil d''entraînement,d''approfondissement et de révision des principales notions de mathématiques du programme de première nnée de licence scientifique

Fiches-méthodes exercices corrigés formulaire', 'mathematiques nombres complexes ensembles espaces vectoriels analyse equations differentielles', '#8A5A00', 'livre', 418, '2015-10-20 10:22:39', NULL, NULL),
(38, 'Chimie tout-en-un', '978-2-10-060074-8', 'Bruno FOSSET, Jean-Bernard BAUDIN, Frédéric LAHITETE', 'Dunod', 2015, 'Français', 'Non classé', '540 FOS', 'Bibliothèque principale — Physique', 'Les"tout-en-un" j''intègre vous proposent le cours de référence en classes préparatoires scientifiques,ainsi que de nombreux exercices et problèmes intégralement résolus.

Index', 'chimie cinetique chimique spectroscopies', '#3D4F5C', 'livre', 1160, '2015-10-20 10:40:52', NULL, NULL),
(39, 'Comprendre la thermodymique', '978-2-7298-2363-4', 'Georges GONCZI', 'Ellipses', 2005, 'Français', 'Non classé', '536.7 GON', 'Bibliothèque principale — Physique', 'La thermodynamique a souvent mauvaise réputation chez les étudiants en physique et chimie.Elle leur apparaît comme une matière confuse,d''intérêt purement technologique;la nature de l''entropie est souvent mal saisie,quant à l''irréversibilité...le but de ce cours est,en particulier,de montrer que ces notions fondamentales sont en fait très concrètes.

Exercices

Appendice Index', 'thermodynamique energie temperature', '#6B2D5C', 'livre', 260, '2015-10-20 10:54:31', NULL, NULL),
(40, 'Mémotech génie civil', '978-2-7135-3373-0', 'J-M DESTRAC, D. LEFAIVRE, Y. MALDENT, S. VILA', 'Casteilla', NULL, 'Français', 'Non classé', '542 DES', 'Bibliothèque principale — Génie civil', 'Redigé avec méthode et clarté,abondamment illustré,cet ouvrage contient les extraits de normes,de règlements techniques et de sécurité,les solutions constructives les plus courantes,les caractéristiques techniques et les formules indispensables dans les domaines du bâtiment(gros oeuvre et second oeuvre) et des travaux publics,le tout judicieusement classé.

Index', 'tchniques normes genie civil', '#101B33', 'livre', 489, '2015-10-20 11:23:20', NULL, NULL),
(41, 'Nouveau (le) code du travail annoté', '978-2-7579-0319-3', 'Bernadette LARDY-PELISSIER, Jean PELISSIER, Agnès ROSET, Lysiane THOLY', 'Groupe Revue Fiduciaire', NULL, 'Français', 'Sciences sociales', '344.01 LAR', 'Bibliothèque principale — Droit', NULL, 'travail code', '#1F4E79', 'livre', 2613, '2015-10-20 11:56:54', NULL, NULL),
(42, 'Transition vers l''économie verte et croissance économique en Côte d''Ivoire:Rôle des énergies renouvelables', NULL, 'Yao Yves Hermann KOUAKOU', NULL, 2015, 'Français', 'Mémoire', '330 KOU', 'Bibliothèque principale — Economie', 'Cette étude analyse le lien des energies renouvellables et la croissance économique en Côte d''Ivoire dans le cadre d''une transition vers l''économie verte.', 'economie economie verte croissance economique energies renouvellables pib', '#7A2E2E', 'memoire', 59, '2015-10-20 12:23:55', 'Economie', 'Master'),
(43, 'Remunérations indirectes,genre et satisfaction au travail des agents du ministère de l''agriculture de Côte d''Ivoire', NULL, 'Monothy ZAHO', NULL, 2015, 'Français', 'Mémoire', '658 ZAH', 'Bibliothèque principale — Gestion des ressources humaines', 'La présente étude a pour objet l''évaluation de l''impact des remunérations indirectes et du genre sur la satisfaction des fonctionnaires ivoiriens en particuliers ceux du MINAGRI', 'gestion remunerations travail agents', '#2E5E4E', 'memoire', 49, '2015-10-20 12:45:24', 'Gestion des ressources humaines', 'Master'),
(44, 'Electrodynamique', '978-2-88074-878-4', 'François A. REUSE', 'Presses polytechniques et universitaires romandes', 2012, 'Français', 'Non classé', '537.6 REU', 'Bibliothèque principale — Physique', 'Dans cet ouvrage sont présentées les bases de l''électrodynamique classique ainsi qu''un exposé introductif à la théorie de la relativité.Les concepts ainsi que les démarches qui procèdent à leur utilisation,sont illustrés d''exemples se référant à des applications courantes des sciences de l''ingénieur,sans pour autant négliger les aspects fondamentaux.

Exercices avec solutions

Bibliogr.Index', 'electrodynamique electrostatique magnetostatique electromagnetisme', '#5B3A7A', 'livre', 615, '2015-10-27 12:31:04', NULL, NULL),
(45, 'Chimie,biochimie et biologie moléculaire', '978-2-916097-27-5', 'Bernard Sablonnière', 'omniscience', 2010, 'Français', 'Non classé', '540 SAB', 'Bibliothèque principale — Chimie', 'Cet ouvrage est le fruit de l''expérience pédagogique de plus d''une cinquantaine d''enseignants de première année des études de santé.En 34 chapitres,il pose les bases essentielles de la chimie,de la biochimie,et de la biologie moléculaire en s''appuyant sur un texte concis,sur plus de 500 illustrations en couleur et sur de nombreux encadrés applicatifs qui proposent un lien direct avec la réalité du futur praticien.

Index Préf.CHAP. Hugues. Guéant jean-Louis. LE GALL Jean-Yves', 'chimie biochimie biologie moleculaire', '#8A5A00', 'livre', 701, '2015-10-27 12:49:14', NULL, NULL),
(46, 'Word,excel,access,powerpoint 2007 pour les nuls', '978-2-7540-0410-7', 'Dan GOOKIN, Greg HARVEY, Doug LOWE, Laurie ULRICH, Ken COOK, John KAUFELD', 'First-Gründ', 2007, 'Français', 'Informatique', '005 GOO', 'Bibliothèque principale — Informatique', 'un nouveau matériel ou un nouveau logiciel vient de débarquer dans votre vie et vous n''avez pas de temps à perdre pour en apprendre l''utilisation.Deux solutions s''offrent à vous attendre un miracle,solution peu probable, ou faire confiance à votre Mégapoche qui vous donnera toutes les informations essentielles pour démarrer un apprentissage efficace dans la joie et la bonne humeur.

Index', 'programmation word excel access powerpoint', '#3D4F5C', 'livre', 934, '2015-11-02 10:55:34', NULL, NULL),
(47, 'Gestion (la) pour les nuls', '978-2-7540-3243-8', 'Dorothée ANSERMINO, Yves VIRTON', 'First', 2012, 'Français', 'Sciences appliquées', '650 ANS', 'Bibliothèque principale — Gestion de l''entreprise', 'La gestion pour les nuls vous présente de façon aussi simple que rigoureuse les différentes techniques de gestion indispensables à la bonne santé,à la pérennité et au développement de votre organisation.Grâce àde nombreux exemples,vous apprendrez à analyser la rentabilité de votre activité,à établir un budget,à maîtriser votre trésorerie ou encore à élaborer un projet d''investissement gagnant.Le plus sûr moyen de prendre les bonnes décisions qui feront prospérer votre entreprise

Index', 'gestion entreprise tresorerie budget', '#6B2D5C', 'livre', 536, '2015-11-02 11:29:36', NULL, NULL),
(48, 'Comptabilité (la) pour les nuls', '978-2-7540-5899-5', 'Laurence THIBAULT', 'First', 2014, 'Français', 'Sciences appliquées', '657 THI', 'Bibliothèque principale — Comptabilité', 'La comptabilité est un outil de gestion indispensable à la bonne marche d''une entreprise.En s''appuyant sur de nombreux exemples,ce livre vous guidera dans la tenue de votre comptabilité.Grâce à lui,le contenu des comptes annuels n''aura plus de secrets pour vous.Vous serez incollable sur les notions d''immobilisations,de charges,de produits.

Annexes.Index', 'comptabilite tva paie', '#101B33', 'livre', 414, '2015-11-02 11:43:41', NULL, NULL),
(66, 'Business plan pour les nuls', '978-2-87691-712-5', 'Paul TIFFANY, Steven D. PETERSON', 'First', 2002, 'Français', 'Sciences appliquées', '658.14 TIF', 'Bibliothèque principale — Management', 'Riche de nombreux exemples,pratique et didactique,ce livre s''adresse aux entrepreneurs,managers,gestionnaires de projets soucieux de visualiser l''avenir de leur activité,mais aussi aux enseignants ainsi qu''aux étudiants des écoles de commerce.

Annexes.Index alphabétique', 'management business plan', '#7A2E2E', 'livre', 389, '2015-11-02 12:08:11', NULL, NULL),
(67, 'PowerPoint 2013 pour les nuls', '978-2-7540-5084-5', 'Doug LOWE', 'First-Gründ', 2013, 'Français', 'Informatique', '005 LOW', 'Bibliothèque principale — Informatique', 'PowerPoint 2013 offre une présentation texte simple,en passant par l''incorporation de graphiques,jusqu''à l''intégration de sons,de vidéos et d''objets animés.

Index', 'logiciel powerpoint informatique', '#2E5E4E', 'livre', 329, '2015-11-02 12:45:16', NULL, NULL),
(68, 'Créer sa boîte pour les nuls', '978-2-7540-1986-6', 'DE PERCIN', 'First', 2011, 'Français', 'Sciences appliquées', '658.11 DEP', 'Bibliothèque principale — Gestion de l''entreprise', 'Entièrement mis à jour avec les dernières dispositions juridiques et fiscales et notamment augmenté d''un chapitre sur les auto-entrepreneurs,ce livre explique par le menu les différentes étapes d''un projet gagnant,depuis le germe de l''idée jusqu''aux premières années d''activité.Il comporte un guide des marchés porteurs,un répertoire des aides et des subventions publiques et privées par secteurs d''activité,ainsi qu''un carnet d''adresses pour s''orienter dans les méandres des administrations,des organismes et des réseaux de soutien aux entreprises.

Index', 'entreprise business', '#5B3A7A', 'livre', 481, '2015-11-02 13:03:03', NULL, NULL),
(69, 'Stratégie', '978-2-311-01357-3', 'Dominique JOLLY', 'Vuibert', 2014, 'Français', 'Sciences appliquées', '658.14 JOL', 'Bibliothèque principale — Management', 'Stratégie,un ouvrage indispensable pour acquérir les bases d''une discipline,se mettre à niveau,réviser et s''entraîner pour les examens.

Synth.Bibliogr', 'strategie management strategique strategie corporate', '#8A5A00', 'livre', 239, '2015-11-03 09:23:22', NULL, NULL),
(70, 'Entreprise et enjeux de la mondialisation', '978-2-7298-3053-3', 'Mokhtar LAKEHAL', 'Ellipses', NULL, 'Français', 'Sciences appliquées', '658 LAK', 'Bibliothèque principale — Gestion de l''entreprise', 'Cet ouvrage présente une analyse à la fois novatrice,pluridisciplinaire,anthropologique et tridimensionnelle(théorie,histoire,actualité).Il répond aux besoins de plusieurs catégories de publics que l''auteur a fréquenté.

Bibliogr.Index', 'gestion entreprise entreprise mondialisation', '#3D4F5C', 'livre', 188, '2015-11-03 09:59:36', NULL, NULL),
(71, 'Alerte à la ferme : réussir le changement par l''innovation', '978-2-357-45197-1', 'Vijay GOVINDARAJAN, Chris TRIMBLE', 'Nouveaux Horizons', 2013, 'Français', 'Sciences appliquées', '658.14 GOV', 'Bibliothèque principale — Management', 'Comment travailler en équipe,réussir le changement et innover en période de crise? A travers huit principes faciles à mettre en oeuvre,cette fable illustre comment,face à des nombreux obstacles,il est néanmoins possible de conduire avec efficacité le changement.', 'management changement innovation', '#6B2D5C', 'livre', 158, '2015-11-03 10:25:06', NULL, NULL),
(72, '100 $ pour lancer son business', '978-2-357-45237-4', 'Chris GUILLEBEAU', 'Nouveaux Horizons', 2014, 'Français', 'Sciences appliquées', '658.14 GUI', 'Bibliothèque principale — Management', 'Construit comme un véritable feuille de route personnalisable,le livre propose des conseils et points clés pour démarrer,développer et réussir son projet ainsi que des questionnaires d''auto-évaluation et des témoignages d''entrepreneurs.

Index', 'management business', '#101B33', 'livre', 293, '2015-11-03 10:46:31', NULL, NULL),
(73, 'Toutes les clés d''un business plan réussi', '978-2-7101-2583-9', 'Henry RANCHON, Delphine BARRAIS', 'ESF éditeur', 2006, 'Français', 'Sciences appliquées', '658.14 RAN', 'Bibliothèque principale — Management', 'Vous souhaitez défendre et négocier vos projets?convaincre votre manager ou vos investisseurs de l''intérêt de vos propositions?Réunir toutes les informations nécessaires pour vous lancer et innover?Une solution:le BUSINESS PLAN! Grâce à cet ouvrage synthétique et facile d''accès,découvrez les enjeux d''un business plan.

Index', 'management business plan', '#1F4E79', 'livre', 126, '2015-11-03 11:11:00', NULL, NULL),
(74, 'Lean management : Outils,méthodes,retours d''expériences!', '978-2-212-55381-9', 'Christian HOHMANN', 'Eyrolles', 2012, 'Français', 'Sciences appliquées', '658.14 HOH', 'Bibliothèque principale — Management', 'Cet ouvrage revisite les fondamentaux du Lean pour faire du top management les initiateurs et les contributeurs de la transformation Lean dans l''entreprise.Les méthodes et les outils à maîtriser sont passés en revue et assortis de retours d''expérience.

Annexes.Index', 'management lean', '#7A2E2E', 'livre', 423, '2015-11-03 12:41:12', NULL, NULL),
(75, 'Management de projet : Fondamentaux,méthodes,outils', '978-2-212-55425-0', 'Jean-Claude CORBEL', 'Eyrolles', 2012, 'Français', 'Sciences appliquées', '658.4 COR', 'Bibliothèque principale — Management', 'Le management de projet consiste à rechercher en équipe pluridisciplinaire les meilleures solutions pour résoudre des problèmes plus ou moins complexes et souvent mal posés.Ce livre très complet explique simplement les fondamentaux du management de projet,y compris pour les projets complexes ou innovants.

Bibliogr.', 'gestion management projet', '#2E5E4E', 'livre', 244, '2015-11-03 12:58:18', NULL, NULL),
(76, 'Former mentorer tutorer : Stimuler les savoirs et les hommes', '978-2-7101-2477-1', 'Gérard RODACH, Dominique SZULKA', 'ESF éditeur', 2013, 'Français', 'Sciences appliquées', '658 ROD', 'Bibliothèque principale — Gestion de l''entreprise', 'Au travers d''exemples concrets,cet ouvrage unique va vous aider à cerne les connaissances à transmettre.

Bibliogr.', 'gestion entreprise', '#5B3A7A', 'livre', 263, '2015-11-03 13:10:40', NULL, NULL),
(77, 'Gouvernance des biens communs : Pour une nouvelle approche des ressources naturelles', '978-2-357-45062-2', 'Elinor OSTROM, Laurent BAECHLER', 'De boeck', 2010, 'Français', 'Sciences sociales', '333.7 OST', 'Bibliothèque principale — Economie', 'Gouvernance des biens communs apporte une contribution majeure à la littérature analytique et à notre conception de la coopération humaine.Elinor Ostrom incarne le meilleur du dialogue interdisciplinaire: autour d''enjeux cruciaux pour notre avenir, avec la conviction que la démarche scientifique la plus pertinente relève surtout de l''artisanat, elle enrichit de façon magistrale l''analyse économique en interrogeant sans cesse les autres sciences humaines et sociales.

Réf.Bibliogr.Index', 'ressources naturelles gouvernance biens communs', '#8A5A00', 'livre', 301, '2015-11-03 14:33:58', NULL, NULL),
(78, 'Améliorer la qualité des services : Avec la gestion des problèmes ITIL', '978-2-212-54220-2', 'Hamilton NANA, Jean-Marc BELLET, Marc LAMY', 'Eyrolles', 2009, 'Français', 'Sciences appliquées', '658.11 NAN', 'Bibliothèque principale — Gestion de l''entreprise', 'Les systèmes d''information sont directement visibles chez les clients finaux.C''est pourquoi il est crucial de maîtriser la résolution des problèmes sur la qualité des services pour toutes les DSI;

Annexes.Gloss.', 'entreprise systeme information itil', '#3D4F5C', 'livre', 249, '2015-11-03 14:52:48', NULL, NULL),
(79, '151 idées efficaces pour gérer les personnalités difficiles', '978-2-919408-04-7', 'Carrie MASON-DRAFFEN', 'Paris : Le Figaro Management', 2007, 'Français', 'Sciences appliquées', '658.14 MAS', 'Bibliothèque principale — Management', 'Véritable manuel et efficace,ce livre vous permet de désamorcer les tensions en suivant quelques conseils simples.151 idées efficaces pour gérer les personnalités difficiles est l''ouvrage qu''il vous faut survivre face aux pires collègues.

Index', 'normes pouvoirs conflits interpersonnel relations humaines', '#6B2D5C', 'livre', 319, '2015-11-04 11:22:30', NULL, NULL),
(80, 'Jeux et outils pour conduire le changement : Optimisez votre démarche avec la marelle du changement', '978-2-7101-2141-1', 'Laurent DUFOURT, Richard BOURRELLY, Michel SALOFF-COSTE', 'ESF éditeur', 2010, 'Français', 'Sciences appliquées', '658.14 DUF', 'Bibliothèque principale — Management', 'Qu''il s''agisse ,de la mise en place d''une nouvelle stratégie,qu''une fusion-acquisition;d''une valeur...les jeux permettent de faciliter et d''accéler la mise en oeure du changement

Index', 'management changement strategie', '#101B33', 'livre', 182, '2015-11-04 13:03:11', NULL, NULL),
(81, 'Auto-entreprise :le guide complet et pratique 2011', '978-2-919408-02-3', 'Françoise REY', 'Paris : Le Figaro Management', 2010, 'Français', 'Sciences appliquées', '658.11 REY', 'Bibliothèque principale — Gestion de l''entreprise', 'Ce guide vous donne toutes les clefs du succès/astuces,conseils,pièges à éviter et bien sûr de nombreux témoignages d''auto-entrepreneurs.', 'auto entreprise fiscalite', '#1F4E79', 'livre', 158, '2015-11-04 14:13:01', NULL, NULL),
(82, '501 tests', '978-2-919408-00-9', 'Mike BRYON', 'Paris : Le Figaro Management', 2010, 'Français', 'Non classé', '160 BRY', 'Bibliothèque principale — Logique', 'Mike Bryon vous propose ici des conseils pour vous forger un mental de vainqueur et réussir vos tests le jour J. Ce livre regorge de trucs et d''astuces utiles, de centaines d''exemples de questions concrètes, de tests d''entraînement pour vous améliorer au fur et à mesure, de réponses et d''explications détaillées. Vous pourrez ainsi facilement toujours savoir où vous en êtes dans votre préparation. Ce guide complet vous aide également à revoir les méthodes numériques de base et les règles qui sous-tendent les tests psychotechniques de compétence. Comme pour les vrais tests, chaque chapitre s''ouvre avec des questions faciles qui se compliquent peu à peu. De nombreuses explications ont été enfin ajoutées aux réponses. Ce guide est le compagnon idéal pour vous préparer efficacement à l''une des épreuves de recrutement les plus appréhendées par les candidats de tous âges.', 'logique tests psychotechniques raisonnement', '#7A2E2E', 'livre', 254, '2015-11-04 14:50:22', NULL, NULL),
(83, 'Dictionnaire d''économie et de sciences sociales', '978-2-218-97134-1', 'Jean-Yves CAPUL, Olivier GARNIER', 'Paris:Hatier', 2013, 'Français', 'Dictionnaire', '330.03 CAP', 'Bibliothèque principale — Economie', 'Le dictionnaire d''économie et de sciences sociales est un dictionnaire très complet...Il vous permet de retrouver la définition d''un mot ou d''une expression:plus de 1600 termes sont recensés dans l''index.

Index.www.editions-hatier.fr', 'dictionnaire economie dictionnaire sciences sociales', '#2E5E4E', 'livre', 611, '2015-11-05 09:50:52', NULL, NULL),
(84, 'Introduction à la finance : Fondements et modes de fonctionnement', '11940', 'Alhassane DIABY', 'Edition AFAQ', 2015, 'Français', 'Sciences appliquées', '658.15 DIA', 'Bibliothèque principale — Finance', 'Introduction à la finance islamique est un ouvrage qui a pour objet de traiter les fondements de la finance islamique et de présenter ses modes de fonctionnement.

Bibliogr.', 'gestion financiere finance islamique charia', '#5B3A7A', 'livre', 134, '2015-11-05 10:23:28', NULL, NULL),
(85, 'Guide pratique des médicaments dorosz 2014', '978-2-224-03343-9', 'Vital Denis DURAND, Claire LE JEUNNE', 'Paris:Maloine', 2014, 'Français', 'Sciences appliquées', '615.1 DUR', 'Bibliothèque principale — Medecine', 'Le guide des médicaments est devenu au fil des éditions une référence pour tous les étudiants et professionnels qui participent à la prescription et à la distribution des médicaments,ainsi qu''à la surveillance des malades.Son format poche le rend facile à compulser, en consultation, à l''officine ou à l''hôpital, et son contenu entièrement actualisé respecte les principes qui doivent guider la prescription et le bon usage des médicaments. Des schémas thérapeutiques sont présentés au début de chaque chapitre avec quelques conduites à tenir en situation d''urgence.

Index', 'medicaments medecine', '#8A5A00', 'livre', 1908, '2015-11-05 12:08:58', NULL, NULL),
(86, 'macroéconomie (la) par le bas', '978-2-8111-0603-4', 'Béatrice HIBOU, Boris SAMUEL', 'Paris:KARTHALA', 2011, 'Français', 'Sciences sociales', '339 HIB', 'Bibliothèque principale — Economie', 'L''objectif de ce dossier est d''apporter un éclairage sur ces interrogations en adoptant une analyse sociologique par le bas qui entourent les objets et les politiques macroéconomiques.', 'macroecomie', '#3D4F5C', 'livre', 210, '2015-11-05 12:52:01', NULL, NULL),
(87, 'Raisons et déraisons de la dette', '978-2-7475-3266-2', 'COMITE POUR L''ANNULATION DE LA DETTE DU TIERS MONDE (CADTM)', 'Editions L''Harmattan', NULL, 'Français', 'Sciences sociales', '336.3 COM', 'Bibliothèque principale — Economie', 'Plus que jamais la dette du Tiers Monde s''impose comme un des facteurs clés de l''inégalité des rapports Nord-Sud. L''analyse de son origine, de ses causes, de ses mécanismes. des solutions préconisées et de ses effets en révèle, tant sur le plan moral que juridique, le caractère injuste et illégitime, voire "odieux" lorsqu''elle fut contractée par des gouvernements autoritaires en guerre contre leur propre peuple. Son maintien, véritable mécanisme de coercition, cantonne les pays du Sud dans une relation de subordination aux injonctions des instances financières internationales. Déjà remboursée plusieurs fois mais toujours en hausse, cette dette pèse sur les populations qui n''en ont pas bénéficié. La mobilisation pour son annulation passe aussi par une mise en évidence de la dette historique du Nord vis-à-vis du Sud - esclavage, pillage, colonisation, dette écologique... - et la formulation de mécanismes de compensation.

Abstract.Index', 'dette emprunts tiers monde', '#6B2D5C', 'livre', 266, '2015-11-05 13:54:54', NULL, NULL),
(88, 'Dette extérieure (la),le développement et la coopération internationale', '978-2-7384-0197-7', 'CONFÉRENCE DES ORGANISATIONS NON GOUVERNEMENTALES', 'Paris:L''harmattan', 1988, 'Français', 'Sciences sociales', '336.3 CON', 'Bibliothèque principale — Economie', 'Aujourd''hui,la dette extérieure des pays du tiers monde,qui pèse lourdement sur les épaules des plus pauvres et hypothèque tant d''actions de développement,est sortie du cercle des experts internationaux pour devenir un thème de mobilisation pour les peuples et leurs organisations représentatives.En effet ce sont les femmes,les enfants et les pauvres qui sont les premières victimes des mesures prises pour venir à bout de cette grave crise financière.

Annexes.', 'fonds dette exterieure developpement cooperation internationale tiers monde', '#101B33', 'livre', 252, '2015-11-05 14:26:21', NULL, NULL),
(89, 'Tiers-monde et la crise d''endettement des années 80 : Fléchissement des flux financiers en direction des pays en développement', '978-2-7384-0223-3', 'Léon NAKA, Giscard Valéry D''ESTAING', 'Paris:L''harmattan', 1989, 'Français', 'Sciences sociales', '336.3 NAK', 'Bibliothèque principale — Economie', 'Les pays en développement,après avoir été inondés de capitaux,vivent un autre épisode de leur vie,marqué par un tarissement des flux financiers en leur faveur.', 'crise endettement tiers monde', '#1F4E79', 'livre', 168, '2015-11-05 14:47:16', NULL, NULL),
(90, 'Méthode d''étude et de recherche en sciences économiques et sociales : Avec applications au contexte de l''Afrique noire', '978-2-7475-8153-0', 'Joseph YAO', 'Paris:L''harmattan', 2005, 'Français', 'Sciences sociales', '300.4 YAO', 'Bibliothèque principale — Généralité', 'Cet ouvrage est très utile aux étudiants de fin de second et de troisième cycle de l''enseignement supérieur dans toutes les disciplines des sciences sociales ou des autres sciences dites exactes,mais également à tout professionnel qui souhaiterait présenter un projet de recherche ou de développement à un bailleur de fonds.

Bibliogr.Annexes', 'methode etudes recherche sciences economique recherche sciences sociales', '#7A2E2E', 'livre', 286, '2015-11-05 15:12:58', NULL, NULL),
(91, 'Titrisation : Maillon clé du financement de l''économie', '978-2-86325-608-4', 'Jean-Michel BEACCO, Benoît HUBAUD, André LEVY-LANG', 'Paris:RB Edition', 2013, 'Français', 'Sciences appliquées', '658.15 BEA', 'Bibliothèque principale — Finance', 'la titrisation est une technique financière qui transforme un financement classique en titres de marché placés auprès d''investisseurs.Elle permet aux banques de se refinancer et aux entreprises d''améliorer leur liquidité', 'titrisation finance economie investissement', '#2E5E4E', 'livre', 134, '2015-11-05 15:49:45', NULL, NULL),
(92, 'Banque Finance et Bourse : Lexique des Termes Usuels', '978-2-296-54814-5', 'Bi Tra DOUBI, Marcel J JABERT', 'Paris:L''harmattan', 2011, 'Français', 'Sciences sociales', '332.1 DOU', 'Bibliothèque principale — Economie', 'L''univers de la banque et de la finance a toujours été considéré comme obscur : les textes fondamentaux font l''objet de changements constants, les instruments utilisés sont toujours plus nombreux et en perpétuelle innovation ; de nouvelles techniques de financement apparaissent sans cesse, et les praticiens eux-mêmes, encore moins les non acteurs n''ont pas toujours la maîtrise des différents termes usités. L''ouvrage Banque, Finance et Bourse : lexique des termes usuels se propose d''apporter une solution. Il est d''abord un dictionnaire des principaux termes bancaires et financiers indispensable à qui veut comprendre le monde économique et financier actuel. C''est aussi une source d''enrichissement inépuisable pour tous ceux qui, professionnels ou non, cherchent à s''approprier un vocabulaire d''un monde des affaires en pleine mutation. A ce titre, il reprend les termes dont la connaissance renforce nécessairement la culture, donc la compétence des lecteurs. Rédigé avec beaucoup de clarté et précision, l''ouvrage Banque, Finance et Bourse : lexique des termes usuels est donc destiné par son objectif même, à être non seulement un simple lexique, mais également un véritable livre de cours de techniques bancaires et financières. Il s''adresse aux élèves et étudiants des filières économiques et commerciales, aux professionnels de la banque et de la finance, aux hommes d''affaires et dirigeants d''entreprises, aux enseignants et chercheurs ainsi qu''à toute personne désireuse de s''initier au milieu bancaire et financier.

Bibliogr.', 'banque finance bourse', '#5B3A7A', 'livre', 370, '2015-11-05 16:18:40', NULL, NULL),
(93, 'Mondes insulaires tropicaux : Géopolitique,économie et développement durable', '978-2-7298-3684-9', 'Olivier DEHOORNE, Pascal SAFFACHE', 'Paris:ellipses', 2008, 'Français', 'Sciences sociales', '333.7 DEH', 'Bibliothèque principale — Economie', 'Les îles constituent des laboratoires privilégiés pour étudier les enjeux contemporains de contrôle de ressources.Ces territoires,si loin des grandes problématiques qui préoccupent la scène internationale,sont le théâtre de conflits de faible acuité,qui n''occupent guère le devant de la scne;pourtant ces conflits silencieux n''en sont pas moins fondamentaux pour l''avenir.

Index', 'ressources naturelles geopolitique economie developpement durable', '#8A5A00', 'livre', 251, '2015-11-05 16:39:13', NULL, NULL),
(94, 'Bible (La) du tage mage : Inclus:12 tests blancsl', '978-2-7590-2602-9', 'Franck ATTELAN', 'STUDYRAMA', 2015, 'Français', 'Sciences appliquées', '658 ATT', 'Bibliothèque principale — Gestion de l''entreprise', 'La Bible du Tage Mage® est l ouvrage de référence qui vous accompagnera tout au long de votre préparation au Tage Mage®. Sa vocation est ambitieuse : ne rien laisser au hasard en vous offrant une préparation qui doit vous permettre d obtenir les meilleurs scores. La Bible du Tage Mage® vous donne accès à : Toutes les notions de cours, les stratégies de réponse, les méthodes, les savoir-faire et les astuces qui permettent de gagner du temps et de répondre juste à un maximum de questions... Et ce, pour chacune des 6épreuves du Tage Mage®. 12 tests blancs complets. Au total : plus de 1 500 questions et applications-clés... De quoi progresser rapidement dans chacune des 6 épreuves du Tage Mage® et espérer ainsi terminer parmi les premiers !

www.aurlom.com', 'gestion tage mage logique expression langue francaise methodologie', '#3D4F5C', 'livre', 1306, '2015-11-07 09:15:54', NULL, NULL),
(99, 'Dictionnaire de culture générale : A l''usage des candidats aux concours administratifs', '978-2-8176-0010-9', 'Pierre GEVART, Gilbert ELKAÏM, Xavier MAUMEJEAN, Bruno MODICO', 'Paris:L''Etudiant', 2010, 'Français', 'Dictionnaire', '001 GEV', 'Bibliothèque principale — Généralité', 'Même si la tendance est à remettre en question la culture générale, dans tous les concours, l''épreuve de connaissance de l''environnement ou du monde contemporain reste souvent la plus importante et la plus déstabilisante. Ce dictionnaire est fait pour vous donner quelques armes : vous y trouverez aussi bien un article sur la Crise ou la Chine, que sur l''euthanasie ou la mondialisation... A travers 165 articles, toutes les grandes thématiques du monde contemporain sont abordées. Chaque article est agrémenté d''encadrés, autant de zooms indispensables sur chaque question. Des illustrations qui peuvent constituer de bons exemples dans un face-à-face avec le jury.

Bibliogr. List.art.', 'savoir culture generale fonction publique concours administratifs', '#2E5E4E', 'livre', 388, '2015-11-07 09:59:28', NULL, NULL),
(100, 'Dictionnaire universel', '978-2-1531-0102-9', 'Bernard CERQUIGLINI, Frédéric BERNARD, Jean-Michel OLLE', 'Paris:Hachette Livre international Edicef', 2008, 'Français', 'Dictionnaire', '403 CER', 'Bibliothèque principale — Dictionnaires', 'Le dictionnaire universel tient tout particulièrement compte des réalités du monde africain.Un outil quotidien:il s''adresse à toute la famille,à l''élève,à l''étudiant et à l''adulte soucieux d''informations rapides et complètes', 'dictionnaire universel noms communs noms propres dossiers encyclopediques grammaire conjugaison', '#5B3A7A', 'livre', 155, '2015-11-07 13:14:59', NULL, NULL),
(101, 'Petit (le) Larousse de la medecine : L''indispensable pour toute la famille en 5000 articles', '978-2-03-584948-9', 'LAROUSSE', 'Paris:Larousse', 2010, 'Français', 'Non classé', '610 LAR', 'Bibliothèque principale — Medecine', 'L''essentiel des connaissances médicales, présenté dans un style simple et précis, pour dialoguer avec son médecin et comprendre le langage des spécialistes en toutes circonstances. 5000 articles classés de A à Z : les termes médicaux et les actes chirurgicaux ; la prévention, l''évolution et le traitement des maladies ; des notions d''anatomie et de physiologie ; le rôle et l''action des médicaments. Les textes, entièrement mis à jour, sont extraits du Larousse médical rédigé par plus de 150 éminents spécialistes. 80 pages d''informations pratiques. Un dossier sur les professions de santé en France : un " qui fait quoi ? " très pratique pour les usagers du parcours santé ; un dossier sur les examens médicaux, leurs principes, leurs indications et leur déroulement ; des planches illustrées : un atlas du corps humain, le cycle féminin et la fécondation, l''accouchement, les courbes de croissance, un cahier pratique en couleurs pour localiser les douleurs (angine de poitrine, appendicite) et connaître les gestes qui sauvent (bouche-à-bouche, massage cardiaque), les numéros d''urgence en France et en Belgique.

Annexes', 'sciences medicales medecine sante famille', '#8A5A00', 'livre', 1151, '2015-11-07 13:44:40', NULL, NULL),
(102, 'Dictionnaires des expressions et locutions traditionnelles', '978-2-03-590373-0', 'Maurice RAT', 'Paris:Larousse', 2007, 'Français', 'Dictionnaire', '413 RAT', 'Bibliothèque principale — Dictionnaires', 'Un ouvrage qui plonge le lecteur dans le patrimoine expressif de la langue française et lui permet de découvrir l''origine des expressions et locutions encore courantes aujourd''hui. Classement par mots vedettes des expressions ou des locutions Explication de sens Origine assortie, le cas échéant, de citations extraites d’œuvres .En annexe, une table des auteurs cités et un index des mots employés dans plusieurs expressions et des locutions encore courantes aujourd''hui.

Index', 'langue francaise expressions locutions traditionnelles', '#3D4F5C', 'livre', 446, '2015-11-09 09:02:02', NULL, NULL),
(103, 'Dictionnaire des citations françaises', '978-2-03-590377-8', 'Robert CARLIER, Jean-Louis LALANNE, Pierre JOSSERAND, Samuel S. DE SACY', 'Paris:Larousse', 2007, 'Français', 'Dictionnaire', '440 CAR', 'Bibliothèque principale — Dictionnaires', 'Pratique et complet,véritable mine de connaissances ,ce dictionnaire est l''instrument idéal pour illustrer son propos et enrichir sa pensée.Le Dictionnaire des citations rassemble 7 000 citations empruntées aux œuvres de plus de 700 auteurs du Moyen Âge à nos jours. Pour chaque citation, la source (le texte d’origine) est donnée. Les citations sont classées selon l’ordre alphabétique de leurs auteurs. Grâce à un index de 4 000 mots clés, on peut retrouver des citations à partir d’une idée ou d’un thème.

Index', 'langue francaise dictionnaire citations francaises', '#6B2D5C', 'livre', 660, '2015-11-09 10:30:58', NULL, NULL),
(104, 'Harrap''s shorter : Dictionnaire bilingue (Anglais/français - Français/anglais)', '978-2-8187-0220-8', 'HARRAP', 'Paris:Larousse', 2013, 'Français', 'Dictionnaire', '413.2 HAR', 'Bibliothèque principale — Dictionnaires', 'Toute la richesse de l''anglais actuel.Tout le vocabulaire actuel et courant des deux langues:les termes les plus récents de l''actualité.Une couverture complète du vocabulaire technique et des affaires.', 'dictionnaire anglais francais dictionnaire francais anglais', '#101B33', 'livre', 2326, '2015-11-09 11:17:55', NULL, NULL),
(105, 'Dictionnaire illustré des termes de médecine', '978-2-224-03257-9', 'Marcel GARNIER, Valery DELAMARE, jean DELAMARE, Thérèse DELAMARE', 'Paris:Maloine', 2012, 'Français', 'Dictionnaire', '610 GAR', 'Bibliothèque principale — Medecine', '«Le» Garnier-Delamare est la référence de qualité, incontournable et indispensable, pour comprendre le langage médical actuel. Cette 31 e édition, entièrement et soigneusement mise à jour, a bénéficié d''une révision rigoureuse et propose: Plus de 30000 entrées: chaque article comprend, le genre grammatical et (selon le cas) la DCI, la TA et l''abréviation, la provenance (étymologie, auteur, date), une courte notice biographique pour les éponymes, Id traduction anglaise, les synonymes, la définition, des exemples, des développements encyclopédiques et des renvois à d''autres articles complémentaires. Un nombre important d''articles ont été modifiés et/ou ajoutés. Plus de 500 illustrations : photos, schémas et planches d''anatomie en couleurs. Pour toutes ces illustrations, un réseau de renvois a été créé, permettant ainsi au lecteur d''approfondir et d''élargir le champ de ses connaissances. Un lexique pharmaceutique: dénominations communes internationales, marques déposées et classes pharmaceutiques, toutes actualisées en tenant compte des retraits et des nouveautés (génériques compris). Un lexique étymologique: pour comprendre comment sont formés les mots de la médecine. Un lexique anglais-français. Une table des constantes biologiques. Un tableau des unités internationales. Le tableau des maladies professionnelles. Le calendrier des vaccinations.

Préf.PEQUIGNOT Henri', 'siences medicales medecine dictionnaire', '#1F4E79', 'livre', 1054, '2015-11-09 12:34:55', NULL, NULL),
(106, 'Quels acteurs pour quel développement?', '978-2-84586-679-9', 'Géraldine FROGER, Claire MAINGUY, Jean BROT, Hubert GERARDIN', 'Paris:Karthala', 2005, 'Français', 'Sciences sociales', '361 FRO', 'Bibliothèque principale — Etude de développement', 'Dans leurs stratégies et pratiques de développement, les acteurs, traditionnels ou nouveaux, s''affirment et s''engagent sur divers champs (filières industrielles, gestion de l''eau, domaine de la santé ...). De quelles capacités d''action disposent-ils ? Quelles stratégies de développement prônent-ils ? Dans quelle mesure la pluralité et la diversité des expériences locales, nationales ou régionales peuvent-elles contribuer au renouvellement des modèles de développement? Trois entrées thématiques structurent l''ouvrage : la montée en puissance de la société civile, le rôle des acteurs dans le développement et leurs implications dans la gouvernance des biens publics mondiaux. Un ouvrage sous

Bibliogr.', 'problemes sociaux developpement societe civile gouvernance', '#7A2E2E', 'livre', 288, '2015-11-09 14:34:19', NULL, NULL),
(107, 'Afrique (l'') et le défi du développement : Des indépendances à la mondialisation', '978-2-343-02646-6', 'Simon-Pierre EKANZA', 'Paris:L''harmattan', 2014, 'Français', 'Sciences sociales', '361 EKA', 'Bibliothèque principale — Etude de développement', 'Dans une mondialisation qu elle subit plus qu elle n en bénéficie, l Afrique donne néanmoins des signes perceptibles de dynamisme créateur : elle peut ouvrir sa propre voie de développement, fondée sur une véritable citoyenneté et une économie populaire dans un contexte de décentralisation et de reconnaissance de sa diversité culturelle.

Indic.Bibliogr.', 'problemes sociaux developpement afrique independance mondialisation', '#2E5E4E', 'livre', 130, '2015-11-09 15:21:41', NULL, NULL),
(108, 'Développement (le) en Afrique : Un devoir pour les africains', '978-2-296-05708-1', 'Ignace GNAN', 'Paris:L''harmattan', 2010, 'Français', 'Sciences sociales', '361 GNA', 'Bibliothèque principale — Etude de développement', 'L''Afrique a l''impérieux devoir de commencer une reconversion totale des mentalités de ses enfants dans tous les domaines et à tous les niveaux. D''abord chez les responsables politiques, ensuite chez les responsables religieux et enfin dans toutes les autres couches sociales. Les tristes réalités africaines quotidiennes exigent que tous les fléaux qui sévissent sur le continent (le tribalisme, le népotisme, l''analphabétisme, les violations de la loi dans l''impunité totale et la discrimination des femmes) soient à jamais bannis. Le développement de l''Afrique impose des devoirs à l''Etat, et les ignorer serait une forfaiture. Parmi ces derniers : l''hygiène et la santé, la formation politique et la politique du développement selon une voie authentiquement africaine. Elle doit inclure la politique agricole, monétaire et salariale, celle de l''emploi, de l''épargne et de l''entreprise nationales, etc. La politique sociale est une nécessité vitale pour le continent noir dont l''écrasante majorité de la population vit en dessous du seuil de pauvreté. Que les Africains se réveillent une fois pour toutes !

Bibliogr.', 'problemes sociaux developpement afrique', '#5B3A7A', 'livre', 305, '2015-11-09 16:16:30', NULL, NULL),
(109, 'Et si l''Afrique refusait le développement?', '978-2-7384-0893-8', 'Axelle KABOU', 'Paris:L''harmattan', 1991, 'Français', 'Sciences sociales', '361 KAB', 'Bibliothèque principale — Etude de développement', 'L''auteur du présent ouvrage, en retournant à la société et aux mentalités africaines, risque deux hypothèses : - et si le refus du développement était encore l''idéologie la mieux partagée en Afrique noire ? - et si le développement était perçu, à tous les échelons, comme reposant sur des diktats post-coloniaux que supporteraient mal des sociétés déjà fagilisées par l''histoire ? Cet ouvrage se propose de contribuer au renforcement de tout mouvement de pensée visant à rechercher les causes des malheurs de l''Afrique en son sein, et s''assigne trois objectifs : - montrer pourquoi le refus du développement n''est pas reconnu, - en démonter les mécanismes idéologiques, - mettre en évidence les points d''eau où les consciences africaines post-indépendantistes s''abreuvent.', 'problemes sociaux developpement tiers monde afrique', '#8A5A00', 'livre', 207, '2015-11-09 16:31:57', NULL, NULL),
(110, 'Pauvreté des ménages et accès aux soins de santé en Afrique de l''ouest : Burkina Faso,Côte d''Ivoire,Ghana,Mali et togo', '978-2-84586-969-1', 'Bernard KOUASSI', 'Paris:Karthala', 2008, 'Français', 'Sciences sociales', '361.1 KOU', 'Bibliothèque principale — Etude de développement', 'L''argument développé dans cet ouvrage se focalise sur le fait que les réformes macro-économiques menées parles Etats dans le cadre des différents programmes d''ajustement structurel ne favorisent pas,malgré leurs résultats positifs sur la croissance,une meilleure redistribution des richesses.Ces réformes déresponsabilisent l''Etat sur ses missions essentielles comme par exemple,la nécessite d''assure de meilleurs services publics aux populations.

http://www.karthala.com', 'problemes sociaux pauvrete menages soins sante afrique ouest', '#3D4F5C', 'livre', 285, '2015-11-10 12:38:24', NULL, NULL),
(111, 'Elections du président de la république en Côte d''Ivoire 1993-2010 : Espoirs,dérives,droit et antidroit', '979-1-09-315202-8', 'Faustin KOUAME', 'Abidjan:Editions OMCI', 2014, 'Français', 'Sciences sociales', '324.6 KOU', 'Bibliothèque principale — Sciences Politiques', 'Cet ouvrage,élections du président de la république en Côte d''Ivoire (1993-2010),espoirs,dérives,droit et antidroit,parle de la vie politique ivoirienne de fin 193,année du décès du premier président de la république de Côte d''Ivoire,Félix Houphouet Boigny.', 'elections president republique cote ivoire droit antidroit', '#6B2D5C', 'livre', NULL, '2015-11-10 13:06:57', NULL, NULL),
(112, 'Conflits (des) locaux à la guerre régionale en Afrique Centrale : Le Congo-Kinshasa 1996-2007', '978-2-296-04158-5', 'Alphonse Maindo Monga NGONGA', 'Paris:L''harmattan', 2007, 'Français', 'Sciences sociales', '303.6 NGO', 'Bibliothèque principale — Sociologie', 'La décennie 1996-2007 au Congo-Kinshasa est caractérisée par des violences récurrentes. Entre conflits locaux et guerre régionale, les populations y ont été fort malmenées, les femmes principalement, mais aussi les jeunes embrigadés dans les milices des seigneurs de guerre. Malgré tout, la vie reprend. Les élections de 2006 ont marqué un début de "normalisation" politique. Des chercheurs livrent une analyse pluridisciplinaire à partir de leurs enquêtes de terrain.

Annexes.', 'conflits guerre regionale afrique centrale congo kinshasa oriental', '#101B33', 'livre', 310, '2015-11-10 14:10:16', NULL, NULL),
(113, 'Budgétisation par programme en Afrique subsaharienne : Entre balbutiements et résistances', '978-2-84770-278-1', 'Ondoua Viviane BIWOLE', 'Yaoundé:Editions Clé', 2015, 'Français', 'Sciences sociales', '352.48 BIW', 'Bibliothèque principale — Etude de développement', 'La seule évocation des vertus d''un instrument de bonne gouvernance dans le contexte africain semblait suffire pour espérer en récolter les bénéfices. Mme Ondoua Biwolé dissipe cette illusion en procédant à des études de cas. La lecture critique du budget de programme à laquelle elle se livre ouvre une perspective originale sur la manière de conduire efficacement l''implant des nombreux outils de gestion prescrits aux pays africains par les institutions internationales et divers partenaires au développement. Au moment où de nombreux autres pays africains s''apprêtent à recourir à ce dispositif comme à une panacée, l''auteure tire la sonnette d''alarme et propose des aménagements managériaux sans lesquels le budget de programme demeurera un cautère sur une jambe de bois

Bibliogr.', 'budget par programme afrique subsaharienne outils gestion', '#1F4E79', 'livre', 530, '2015-11-10 14:32:08', NULL, NULL),
(114, 'Coopération (la) décentralisée : Les collectivités locales dans la coopération Nord-Sud', '978-2-7384-3914-7', 'Franck PETITEVILLE', 'Paris:L''harmattan', 1995, 'Français', 'Sciences sociales', '352.283 PET', 'Bibliothèque principale — Etude de développement', 'Ce phénomène dit de coopération décentralisée pour le développement traduit l''émergence d''une nouvelle forme de coopération Nord-Sud dont il convenait de prendre toute la mesure.Cet ouvrage en livre une analyse pionnière et exhaustive.

Bibliogr.', 'decentralisation cooperation nord sud collectivites locales', '#7A2E2E', 'livre', 278, '2015-11-10 15:22:16', NULL, NULL),
(115, 'Développement (le) soutenable : Evaluation simplifiée dans un contexte Nord-Sud', '978-2-296-04629-0', 'Michel LEROND, Georges LANMAFANKPOTIN', 'Paris:L''harmattan', 2007, 'Français', 'Sciences sociales', '361 LER', 'Bibliothèque principale — Etude de développement', 'Cet ouvrage est destiné à un large public constitué des donneurs d''ordre privés et publics,des bureaux d''études et de consultants,des enseignants et étudiants des pays francophones.Il propose des orientations méthodologiques et définit les outils pour la réalisation d''évaluations en continu de plans,programmes et aménagements des Etats,collectivités ou entreprises,à travers une démarche qui agrège les spécificités des pays du Nord et ceux du sud.', 'developpement soutenable evaluation plans programmes', '#2E5E4E', 'livre', 2007, '2015-11-11 09:25:40', NULL, NULL),
(117, 'Sortir du sous-développement:quelles nouvelles pistes pour l''Afrique de l''ouest : Aspects historiques,institutions et intégration régionale tome1', '978-2-296-56887-7', 'N''galadjo Lambert BAMBA, John O IGUE, Kalilou SYLLA', 'Paris:L''harmattan', 2011, 'Français', 'Sciences sociales', '361 BAM', 'Bibliothèque principale — Etude de développement', 'Dans l''explication des causes du sous-développement de l’Afrique en général et de l''Afrique de l''ouest en particulier,les dynamiques historiques occupent une place de choix,notamment celles qui ont réduit le continent à une position de dominé.L''histoire du développement de l''Afrique est irrémédiablement liée à la colonisation dont les conséquences les plus évidentes sont:la fragmentation du continent,le bouleversement des dynamiques socioculturelles,causes d nombreux conflits,et la faiblesse des institutions mises en place au lendemain des indépendances.', 'problemes sociaux sous developpement integration regionale institutions', '#8A5A00', 'livre', 320, '2015-11-11 12:20:48', NULL, NULL),
(118, 'Manuel de gestion pratique : Des associations de développement rural du tiers monde tome I', '978-2-85802-887-0', 'Fernand VINCENT', 'Paris:L''harmattan', 1987, 'Français', 'Sciences sociales', '366 VIN', 'Bibliothèque principale — Etude de développement', 'Diriger,gérer et animer une organisation ou un groupe d''hommes présente souvent de lourdes et multiples difficultés.C''est à celles-ci que se sont fréquemment heurtés les gestionnaires et responsables d''associations de développement du tiers Monde qui sont généralement des organisations non gouvernementales.Pour leur venir en aide Fernand Vincent a réalisé ce manuel de gestion en deux tomes,dont la simplicité et la présentation en font un ouvrage accessible à tous.

Annexes.', 'associations developpement rural tiers monde gestion epargne credit budget', '#3D4F5C', 'livre', 125, '2015-11-11 12:56:07', NULL, NULL),
(119, 'Mathématiques financières', '978-2-09-16293-7', 'Olivier LE DANTEC, Olivier LENORMAND', 'Paris:Nathan', 2013, 'Français', 'Mathématique', '378.51 LED', 'Bibliothèque principale — Mathématiques', 'Étudiants et professionnels trouveront dans cet aide mémoire une présentation claire et concise des principaux outils des mathématiques financières. Chaque chapitre propose l''étude d un calcul financier en trois temps : - une présentation de la formule et l''explication de son utilité en analyse financière ; - une série d''applications pour s''assurer de sa maîtrise ; - un mode d''emploi pour effectuer les calculs avec un tableur. Les fichiers associés sont disponibles sur le site www.nathan.fr/mathematiques -financieres En préambule, un formulaire mathématique rappelle les notions indispensables à l''étude des mathématiques financières. L''ouvrage se divise ensuite en trois parties: I- LES TAUX D''EVOLUTION II- LA VALEUR ET LE TEMPS Intérêts simples et composés Emprunts et amortissements Rentabilité des investissements III- LA VALEUR ET LE RISQUE Variables aléatoires discrètes (espérance, écart-type,etc...) Variables aléatoires continues (loi normale)

Cours exemples;applications corrigées', 'taux interet interets simples interets composes emprunts amortissement investissements variables aleatoires discretes variables aleatoires continues', '#6B2D5C', 'livre', 80, '2015-11-11 13:39:03', NULL, NULL),
(120, 'Système bancaire en Afrique de l''Ouest : Efficacité et rôle dans le dévelopement', '978-2-336-00681-9', 'Sandrine KABLAN', 'Paris:L''harmattan', 2012, 'Français', 'Sciences sociales', '332.15 KAB', 'Bibliothèque principale — Economie', 'Cet ouvrage se propose de faire le point sur l''évolution du système bancaire en Afrique de l''Ouest, et plus précisément dans l''Union économique et monétaire oues-africaine. Il présente les différentes réformes qui ont été entreprises et analyse leur pertinence dans le cadre du développement financier.

Annexes.Bibliogr.', 'banques internationales systeme bancaire developpement financier uemoa afrique ouest', '#101B33', 'livre', 237, '2015-11-11 13:56:33', NULL, NULL),
(121, 'Economie (l'') circulaire:l''urgence écologique? : Monde en transe,Chine en transit', '978-2-85978-448-5', 'Jean-Claude LEVY, Fan XIAOHONG', 'Presses de l''école nationale des ponts et chaussées', 2009, 'Français', 'Sciences sociales', '333.7 LEV', 'Bibliothèque principale — Economie', 'L''enjeu du présent ouvrage est de montrer comment, dans le développement de nos sociétés, l''économie circulaire " à la chinoise " s''inscrit au coeur d''une tentative de renouvellement de l''économie monde afin de donner au facteur écologique, indispensable à la préservation des écosystèmes, une place centrale dans le cycle de production industrielle de richesses. L''économie circulaire met nécessairement en jeu une grande diversité d''acteurs : responsables d''entreprises, techniciens, scientifiques, aménageurs, personnes des administrations publiques et privées, élus, en un mot, tous ceux qui ont à voir de près ou de loin avec la gouvernante des territoires. Et si le XXe siècle fut encore celui de l''hygiène - la dernière loi sur l''hygiène a été votée en France après la Seconde Guerre mondiale - le siècle qui commence devrait être celui de l''écologie et des pouvoirs locaux, en raison des dégâts que la société de consommation inflige à la planète sous forme de déchets mortifères.

PostFac. JOLY Antoine .Annexes', 'economie circulaire ecologie energie environnement developpement durable', '#1F4E79', 'livre', 179, '2015-11-11 14:34:11', NULL, NULL),
(122, 'Logistique et transport international de marchandises : Guide pratique', '978-2-343-00453-2', 'Moïse Donald DAILLY', 'Paris:L''harmattan', 2013, 'Français', 'Sciences appliquées', '658.7 DAI', 'Bibliothèque principale — Logistique', 'Plusieurs activités sont complémentaires aux activités de traction proprement dites, à savoir les manutentions, l''emballage des produits, l''étiquetage des colis, la palettisation des marchandises, etc. Elles constituent le coût logistique. La mauvaise gestion des risques liés à la chaîne logistique à l''international peut majorer le coût des marchandises. L''entreprise primo-exportatrice doit maîtriser l''ensemble des activités logistiques à l''international, compte tenu des évolutions récentes introduites par les nouvelles technologies de l''information et de la communication.

Index', 'logistique transport international marchandise', '#7A2E2E', 'livre', 600, '2015-11-11 15:29:22', NULL, NULL),
(123, 'Transports,espace et logistique', '978-2-296-96448-8', 'Oumarou MEFIRO, Touna MAMA', 'Paris:L''harmattan', 2012, 'Français', 'Sciences appliquées', '658.7 MEF', 'Bibliothèque principale — Logistique', 'L''acquisition excessive de matériels de transport ne constitue pas nécessairement une des clefs du développement. Il est à noter que, sans une réelle organisation des transports, il est difficile pour un pays en développement (PED) de mener à bien son programme économique, dans la mesure où c''est la flexibilité des échanges entre régions qui justifie la bonne gestion d''une économie. Le secteur des transports des pays en développement en général, et camerounais en particulier, souffre de problèmes de gestion. En dépit de la crise économique généralisée, l''Etat fait des efforts louables pour la mise en place d''infrastructures de transport, mais ne s''intéresse plus à l''organisation et à la gestion de l''ensemble des activités attendues de ces investissements. A cet effet, l''Etat du Cameroun devrait être non seulement le pourvoyeur de ces infrastructures, mais aussi le garant de la gestion optimale des activités des transports, tant au niveau macroéconomique que microéconomique, à travers un droit de regard sur l''influence des stratégies mésoéconomiques des transports du pays. L''auteur veut partager le fruit de son expérience avec les professionnels de la chaîne des transports, les étudiants, et tous ceux qui s''intéressent à l''économie des transports.

Réf.Bibliogr.', 'transports espace logistique', '#2E5E4E', 'livre', 247, '2015-11-11 15:53:02', NULL, NULL),
(124, 'Remède (le) invisible : L''Afrique,l''occident et la lutte contre le sida', '978-2-357-45011-0', 'Helen EPSTEIN', 'Paris:Nouveaux Horizons', 2009, 'Français', 'Sciences appliquées', '616.979 EPS', 'Bibliothèque principale — Medecine', 'Cet ouvrage a été reconnu par la critique comme un livre majeur sur le sida,un livre qui peut même sauver des vies.Quand on lui demande s''il existera un jour un remède contre le sida,Helen Epstein répond qu''il en existe déjà un:il réside dans la force et le courage des femmes,des familles et des collectivités qui se soutiennent les unes les autres et luttent ensemble pour briser le silence autour du sida et maîtriser leur vie sexuelle.

Trad.BERRY Monique', 'sida afrique occident', '#5B3A7A', 'livre', 341, '2015-11-13 08:49:40', NULL, NULL),
(125, 'sida : Ce que les jeunes doivent savoir', '978-2-915236-10-1', 'Barbara CHRISTIE-DEVER', 'Paris:Nouveaux Horizons', 2002, 'Français', 'Sciences appliquées', '616.979 CHR', 'Bibliothèque principale — Medecine', 'Les jeunes de 15 à 24 ans forment la catégorie la plus touchée par la maladie mortelle du sida.L''objectif de ce livre est de leur donner une information concrète et fiable sur le VIH(le virus du sida)pour leur permettre de s''en protéger.

Gloss.Trad. LATOUR Benoît/Lambert Antoinette', 'sida vih depistage jeunes', '#8A5A00', 'livre', 155, '2015-11-13 09:30:56', NULL, NULL),
(126, 'Statistique probabilités : Estimation ponctuelle', '2-254-91709-X', 'Claude BOUZITAT, Pierre BOUZITAT, Gilles PAGES', 'Paris:EDITIONS CUJAS', 1990, 'Français', 'Mathématique', '519.5 BOU', 'Bibliothèque principale — Mathématiques', 'Ce manuel de statistique est destiné aux étudiants des premiers cycles universitaires d''économie,de gestion,de sciences humaines.L''ouvrage introduit la statistique mathématique en s''attardant plus longuement sur l''estimation ponctuelle.

Index', 'statistique probabilites estimation ponctuelle', '#3D4F5C', 'livre', 224, '2015-11-13 10:03:54', NULL, NULL),
(127, 'Annales corrigées de statistique : Annales corrigées de statistique', '978-2-915352-21-4', 'Ekou NUAMA', 'Abidjan:Les Editions du CERAP', NULL, 'Français', 'Mathématique', '378.51 NUA', 'Bibliothèque principale — Mathématiques', 'Ce manuel est un recueil de sujets d''examen et de travaux dirigés donnés aux étudiants de première année à l''unité de formation et de recherche de sciences économiques et de gestion de l''Université Félix Houphouët-Boigny de 2000 à 2012.Il se présente comme un guide utile destiné aux étudiants,aux élèves de grandes écoles de statistique,à tous ceux et celles qui préparent des concours ainsi qu''aux enseignants et praticiens de la statistique.

Index thématique;rep.Bibliogr.', 'statistique', '#6B2D5C', 'livre', 282, '2015-11-13 10:29:18', NULL, NULL),
(128, 'Probabilités et statistique mathématique', NULL, 'Tierno Oumar SOW', 'Abidjan :FUPA éditions', NULL, 'Français', 'Mathématique', '519.2 SOW', 'Bibliothèque principale — Mathématiques', 'L''ouvrage de M.SOW fournit,justement,des informations sur les probabilités et l''inférence mathématique,d''une part,et sur l''estimation statistique,d''autre part.

Bibliogr.', 'probabilites statistique mathematique', '#101B33', 'livre', 135, '2015-11-13 10:55:07', NULL, NULL),
(129, 'Politique de la comptabilité publique', '978-2-343-02068-6', 'Philippe SAUNIER', 'Paris:L''harmattan', 2013, 'Français', 'Sciences appliquées', '657.61 SAU', 'Bibliothèque principale — Comptabilité', 'Dans un univers financier fuyant,la comptabilité publique est sommée de fournir des comptes exacts quand tout indique que l''état des finances se dégrade.C''est pourquoi Necker et Audiffret demeurent aujourd''hui encore des références de premier ordre.

Index.Bibliogr.', 'comptabilite publique finance', '#1F4E79', 'livre', 232, '2015-11-13 12:28:50', NULL, NULL),
(130, 'financement de la santé en Afrique : Le choix de l''assurance-maladie obligatoire (AMO)', '978-2-7547-1269-9', 'Donatien ROBE', 'Paris:Les Editions du panthéon', 2012, 'Français', 'Sciences sociales', '368.3 ROB', 'Bibliothèque principale — Assurance', 'Cet essai passe en revue toutes les politiques de financement de la santé en Afrique depuis 1960.Ce tour d''horizon permet de conclure que seule l''assurance maladie(A.M.O)est capable de pérenniser l''accès des Africains aux soins.

Réf. Lexiq.', 'assurance maladie sante finance afrique', '#7A2E2E', 'livre', 70, '2015-11-13 12:41:22', NULL, NULL);
INSERT INTO _xl_notices (pmb_id, titre, isbn, auteur, editeur, annee, langue, categorie, cote, localisation, resume, mots_cles, couleur, type_document, nb_pages, date_ajout, filiere, cycle) VALUES
(131, 'Guide d''élaboration d''un projet de recherche en sciences sociales', '978-2-8041-6043-2', 'Gordon MACE, François PETRY', 'Bruxelle:De boeck', 2000, 'Français', 'Sciences sociales', '300.4 MAC', 'Bibliothèque principale — Sociologie', 'Cet ouvrage est avant tout un condensé des différentes étapes du processus de recherche,où sont exposés et commentés avec rigueur les rudiments essentiels d''une démarche méthodologique.

Bibliogr.', 'methodes recherche projet recherche sciences sociales', '#2E5E4E', 'livre', 134, '2015-11-13 14:08:53', NULL, NULL),
(132, 'Bourse (la) des valeurs : Comment s''initier?', '978-2-84487-054-4', 'B. Emmanuel ZAMBLE-BI', 'Abidjan:NEI', 2000, 'Français', 'Sciences sociales', '332.64 ZAM', 'Bibliothèque principale — Economie', 'Cet ouvrage qui se présente en trois grandes parties,définit et présente la bourse des valeurs ainsi que les produits financiers couramment négociés sur les marchés boursiers notamment les actions et les obligations.

Bibliogr.', 'bourse valeurs marche actions obligations', '#5B3A7A', 'livre', 118, '2015-11-13 14:24:18', NULL, NULL),
(133, 'Nouvelles guerres : L''état du monde 2015', '978-2-7071-8269-2', 'Bertrand BADIE, Dominique VIDAL', 'Paris:La Découverte', 2014, 'Français', 'Sciences sociales', '303.66 BAD', 'Bibliothèque principale — Sociologie', 'Congo, Somalie, Nigéria, Mali, Centrafrique, Syrie, Irak, Israël-Palestine, Ukraine... La fin de la guerre froide n''a pas laissé la place à un monde de paix. Deux décennies plus tard, plusieurs dizaines de conflits armés ensanglantent la planète. Si elles ressurgissent dans certaines parties de l''Europe, la plupart des guerres se déroulent aujourd''hui dans les pays du Sud. Et leur nature a profondément changé. Seule une minorité d''entre elles peuvent être décrites comme des conflits interétatiques. Les autres mettent aux prises un État, souvent déliquescent, et une ou plusieurs rébellions, avec pour enjeu le contrôle du pouvoir, du territoire ou des ressources naturelles. Les divisions ethniques et religieuses alimentent ces nouveaux conflits. Mais ils s''enracinent surtout dans les conséquences de la mondialisation, qui enrichit les plus riches et appauvrit les plus pauvres. Dans la plupart des cas, les guerres du XXI e siècle procèdent de la décomposition institutionnelle et sociale, tout en s''inscrivant dans le cadre des rivalités entre les grandes puissances, anciennes ou nouvelles. Véritable " roman de l''actualité internationale ", L''État du monde révèle, au-delà de l''immédiateté de l''événement, les grandes tendances des changements à l''œuvre sur la planète.

Annexes', 'guerre etat monde', '#8A5A00', 'livre', 258, '2015-11-13 14:51:19', NULL, NULL),
(134, 'Banque (la) la politique et moi', '978-2-8098-0634-2', 'Bruno AMOUSSOU', 'Paris:Archipel', 2011, 'Français', 'Sciences sociales', '332.1 AMO', 'Bibliothèque principale — Economie', 'Le 26 octobre 1972, un coup d''État conduit à l''instauration d''un régime de parti unique à Cotonou. Trois ans plus tard, le Dahomey devient la République populaire du Bénin, sous la houlette du Parti de la Révolution populaire (PRP). Bruno Amoussou, alors en poste à la Banque commerciale du Bénin, se souvient de cette période cruciale, achevée en 1990 avec le départ du président Mathieu Kérékou. « Associés à des intellectuels de gauche, les militaires au pouvoir avaient une approche naïve du développement et des rapports de force internationaux. Notre pays fut le théâtre de l''expérience la plus radicale. En novembre 1974, le président Kérékou proclame que ''''le socialisme scientifique est notre voie de développement, le marxisme-léninisme est notre guide philosophique''''. Quinze années plus tard, une grave crise politique, économique et sociale découla de cette audace, autant qu''elle fut la conséquence d''une gestion aventureuse des affaires publiques, notamment du secteur économique. » Pour Bruno Amoussou, le sous-développement n''est alors qu''un retard à combler. Mais la stratégie choisie par le PRP n''a pas permis de rompre avec le système capitaliste... Le laxisme, le clientélisme et la corruption ont dévoyé son projet. L''expérience mérite pourtant d''être revisitée, en cette période de triomphe de la mondialisation libérale. Le rôle que les pays développés ont joué dans la gestion de la crise financière en 2008 y invite - et c''est l''autre sujet de ce livre.

Epilogue', 'banque politique credit bancaire banque commerciale etat redressement economique', '#3D4F5C', 'livre', 220, '2015-11-13 16:04:09', NULL, NULL),
(135, 'Grammaire anglaise de l''étudiant', '978-2-7080-1408-4', 'Serge BERLAND-DELEPINE', 'paris:Edition Ophrys', 2014, 'Français', 'Non classé', '425 BER', 'Bibliothèque principale — Littérature', 'Cette grammaire est destiné aux étudiants des universités et des grandes écoles depuis le début de leurs études supérieures jusqu''aux examens et concours de tous niveaux.Il s''agit avant tout d''aider les étudiants à assimiler et à utiliser les schémas de l''anglais d''aujourd''hui,tel qu''il est est parlé et écrit par les anglophones(britanniques et américains) instruits ou moyennement instruits.

Index alphabétique .www.ophrys.fr', 'grammaire anglais alphabet phonetique', '#6B2D5C', 'livre', 640, '2015-11-16 15:54:14', NULL, NULL),
(136, 'Modèle (le) dioula : Quels enseignements pour la création de richesse', '979-1-09-305201-4', 'Maurice D. KOUE', 'Abidjan:Edition CCDE', 2014, 'Français', 'Sciences sociales', '371.3 KOU', 'Bibliothèque principale — Enseignement', 'Ce livre présente l''expression de l''esprit d''entreprise en Côte d''Ivoire,depuis la colonisation jusqu''à nos jours.Un accent particulier a été mis sur la culture,les stratégies et les méthodes d''intervention des opérateurs étrangers ainsi que celles des adeptes du modèle dioula.', 'methodes enseignement methodes etude modele dioula', '#101B33', 'livre', 282, '2015-11-16 16:09:47', NULL, NULL),
(137, 'Faire travailler les élèves à l''école : Sept clés pour enseigner autrement', '978-2-7101-2543-3', 'Sylvain GRANDSERRE, Laurent LESCOUARCH', 'ESF éditeur', 2009, 'Français', 'Sciences sociales', '371.3 GRA', 'Bibliothèque principale — Enseignement', 'Ce livre est un livre de sagesse pédagogique:il conjugue,avec un rare talent,équilibre et exigence. Équilibre entre les informations théoriques et les préconisations concrètes.', 'methodes enseignement apprentissage pedagogie eleve', '#1F4E79', 'livre', 212, '2015-11-16 16:35:10', NULL, NULL),
(138, '7 profils (les) d''apprentissage : Pour former,enseigner;et apprendre', '978-2-212-55640-7', 'Jean-François MICHEL', 'Paris:Eyrolles', 2013, 'Français', 'Sciences sociales', '371.3 MIC', 'Bibliothèque principale — Enseignement', 'Nous apprenons tous de façon différente et aucune méthode pédagogique ne suffit à rendre compte de cette diversité.C''est pourquoi ce livre propose un outil qui permettra à l''enseignant et au formateur de distinguer ces différentes façons d''apprendre et d''adapter leur pédagogie à leur public.

Bibliogr.Index.Préf.CHALVIN Marie-Joseph.Postfac.GINGRAS Isabelle', 'methodes enseignement apprentissage', '#7A2E2E', 'livre', 187, '2015-11-16 16:53:40', NULL, NULL),
(139, 'Apprendre à penser,parler,lire,écrire : Acquisition du langage oral et écrit', '978-2-7101-2000-1', 'Laurence LENTIN', 'ESF éditeur', 2009, 'Français', 'Sciences sociales', '371.3 LEN', 'Bibliothèque principale — Enseignement', 'Tout le monde invoque aujourd''hui les apprentissages fondamentaux et chacun s''accorde à reconnaître leur importance.Mais on va parfois trop vite et l''on se fixe abusivement sur des exercices formels en oubliant dans quelle dynamique ils s''inscrivent.Laurence Lentin a montré,dans tous ses travaux,que lire et écrire correctement supposait d''apprendre à penser et à parler et surtout,que c''est en s''inscrivant dans l''intelligence de cette continuité qu''on pouvait le mieux aider l''enfant et favoriser sa réussite.

Annexes.', 'methodes enseignement apprentissage langage oral langage ecrit', '#2E5E4E', 'livre', 178, '2015-11-16 17:13:30', NULL, NULL),
(140, 'Méthodologie pour un compte rendu critique', '978-2-296-08168-0', 'Hugues MOUCKAGA', 'Paris:L''harmattan', 2009, 'Français', 'Non classé', '300.4 MOU', 'Bibliothèque principale — Sociologie', 'S''appuyant sur des comptes rendu d''ouvrages,de conférences,depéplums et de revues que l''auteur a réalisés sur la Rome ancienne,le cadre des travaux dirigés (TD) et qui ont donné lieu à diverses publications,méthodologie pour un compte rendu critique se veut donc être une modeste contribution à la connaissance et à la maîtrise de cet exercice capital.

Bibliogr.Préf.EWANE Kangé Fabien.Postfac.GOMGNIMBOU Moustapha', 'methodologie compte rendu', '#5B3A7A', 'livre', 224, '2015-11-16 17:38:06', NULL, NULL),
(141, 'Comment gérer l''argent de votre famille? : La clé de votre fortune', '979-1-09-305202-1', 'Maurice D. KOUE', 'Abidjan:Edition CCDE', 2014, 'Français', 'Sciences appliquées', '658.15 KOU', 'Bibliothèque principale — Finance', 'La gestion des finances personnelles des familles devient de jour en jour une affaire complex.Pendant que les charges évoluent d''année en année,sous la pression des crises économiques et la montée du taux de pauvreté,les ressources des familles apparaissent insufisantes pour répondre adé

Bibliogr.', 'gestion financiere budget famille', '#8A5A00', 'livre', 149, '2015-11-16 17:55:26', NULL, NULL),
(142, 'Finance de marché : Instruments de base,produits dérivés,portefeuilles et risques', '978-2-247-13695-7', 'Roland PORTAIT, Patrice PONCET', 'Paris:Dalloz', 2014, 'Français', 'Sciences sociales', '332.5 POR', 'Bibliothèque principale — Economie', 'L''objectif de cet ouvrage est de pallier l''insuffisance des livres de finance traditionnels et ceux de finance mathématique. En effet, les premiers ne présentent pas les techniques mathématiques avancées utilisées actuellement par les meilleurs professionnels . les seconds, sont souvent plus centrés sur les raffinements mathématiques que sur l''utilisation pratique des instruments et la logique financière des marchés . en outre, certains sont d''un niveau inaccessible aux non-mathématiciens, même ingénieurs. Cet ouvrage propose une présentation exhaustive et cohérente de l''ensemble de la finance de marché. Il couvre en particulier tous les actifs primitifs (actions, taux d''intérêt et de change, indices, crédits bancaires), la plupart des produits dérivés vanille et exotiques (swaps, futures, options, hybrides et dérivés de crédit), la théorie et la gestion des portefeuilles, et l''appréciation et la couverture des risques, tant des positions individuelles que des portefeuilles et des bilans.

Index', 'finance marche produits derives gestion portefeuille gestion risques', '#3D4F5C', 'livre', 1200, '2015-11-17 10:59:22', NULL, NULL),
(143, 'Genre et construction dune paix durable en Afrique : Comprendre pour vaincre la violence et la haine dans les sociétés ouest-africaines', '978-2-915352-59-7', 'Ténin Touré DIABATE', 'Abidjan:Les Editions du CERAP', 2010, 'Français', 'Sciences sociales', '303.6 DIA', 'Bibliothèque principale — Sociologie', 'Cet ouvrage propose au lecteur la construction culturelle d''une paix durable,avec l''homme et la femme comme acteurs majeurs.Dans cette entreprise,la femme apparaît comme étant l''élément principal de la chaîne de la paix dans les sociétés africaines.Vecteur des transformations sociales,la femme,mère,confidente,éducatrice et détentrice des valeurs de la société,devrai contribuer à la consolidation d''une paix durable en Afrique

Réf.bibliogr.', 'conflits sociaux violence haine paix durable societes ouest africaines afrique', '#6B2D5C', 'livre', 397, '2015-11-17 11:28:42', NULL, NULL),
(144, 'Art (l'') d''aller à l''essentiel', '978-2-84899-531-1', 'Léo BABAUTA', 'Paris:Quotidien malin', 2012, 'Français', 'Non classé', '001.2 BAB', 'Bibliothèque principale — Généralité', '« Babauta est devenu maître dans l''art de la productivité sur le Web pour une bonne raison : ses conseils fonctionnent ! » Tim Ferriss, auteur du best-seller La semaine de 4 heures Être plus efficace et plus détendu, avancer dans ses projets professionnels tout en ayant du temps pour soi et pour les êtres qui nous sont chers, jouir des plaisirs de la vie tout en remplissant ses obligations... Le secret ? Simplifier sa vie, se fixer moins d objectifs et obtenir plus de résultats. Ce livre vous initie à l''art d''aller à l''essentiel : il vous transmet le pouvoir d''une vie simplifiée. En apprenant à identifier les choses indispensables de votre vie et à sélectionner le nécessaire, vous déplacerez des montagnes. En appliquant ce concet, Leo Babauta a réussi à... - arrêter de fumer - se mettre à la course à pied - mieux s organiser et être plus productif - devenir un lève-tôt - mettre de l argent de côté

Préf.ROLAND Olivier', 'acquisition savoir acquisition connaissances vie professionnelle developpement personnel', '#101B33', 'livre', 223, '2015-11-17 11:44:53', NULL, NULL),
(145, 'Services (les) dans le monde', '978-2-7298-2542-3', 'Pierre MARTIN', 'Paris:ellipses', 2006, 'Français', 'Sciences sociales', '330 MAR', 'Bibliothèque principale — Economie', 'Rien ne sera moins industriel que la civilisation née de la révolution industrielle prophétisait Fourastié.L''auteur des trente glorieuses qui avait démonté les ressorts industriels de la croissance des années 1945-1975 avait également pressenti l''inéluctable montée en puissance des services.Pouvait-il pourtant imaginer que les trente années suivantes seraient celles d''une croissance si spectaculaire des services? Les années 1975-2005 sont bien celles de la révolution des invisible.

Bibliogr.', 'economie service croissance mondialisation', '#1F4E79', 'livre', 160, '2015-11-17 13:14:00', NULL, NULL),
(146, 'Gestion (la) du risque opérationnel dans les services de transfert d''argent de Versus Bank', NULL, 'Yagnan Marie-Christelle Désirée DELI', NULL, 2010, 'Français', 'Mémoire', '658 DEL', 'Bibliothèque principale — Finance', 'Le marché du transfert d''argent connait ces dernières années une croissance fulgurante.De plus en plus d''entreprises spécialisées dans les services de transfert d''argent collaborent avec les banques afin d''assurer les services de transfert d''argent dans le monde entier.L''étude porte sur la gestion du risque opérationnel des services de transfert d''argent à Versus Bank.', 'finance gestion risque operationnel transfert argent versus bank', '#7A2E2E', 'memoire', 69, '2015-12-21 09:17:32', 'Finance bibliogr', 'Master'),
(147, 'Zones monétaires et facteurs rééquilibrant:cas de l''UEMOA', NULL, 'Ibrahim Koniba TANGARA', NULL, 2015, 'Français', 'Mémoire', '330 TAN', 'Bibliothèque principale — Economie', 'Le but de cette étude est d''étudier l''optimalité de la zone monétaire ouest-africaine et d''identifier les facteurs rééquilibrant pour une zone monétaire optimale.', 'economie zones monetaires facteurs reequilibrant uemoa', '#2E5E4E', 'memoire', 86, '2015-12-21 09:32:02', 'Economie', 'Master'),
(148, 'Etude de la politique de recrutement dans une entreprise de communication: cas du premier centre de contact international de la Côte d''Ivoire (PCCI-CI)', NULL, 'Laurelle Larissa KOFFI', NULL, 2015, 'Français', 'Mémoire', '658 KOF', 'Bibliothèque principale — Gestion des ressources humaines', 'L''étude a pour objet d''examiner la politique de recrutement à PCCI en vue de mieux la comprendre et l''améliorer éventuellement.', 'gestion ressources humaines politique recrutement entreprise communication pcci cote ivoire', '#5B3A7A', 'memoire', 44, '2015-12-21 10:11:54', 'Gestion des ressources humaines', 'Master'),
(149, 'Impact du salaire et des avantages sociaux sur la motivation au travail chez les enseignants du groupe scolaire Emmanuel Trinité', NULL, 'Abonga Elise AKOCHI', NULL, 2014, 'Français', 'Mémoire', '658 AKO', 'Bibliothèque principale — Gestion des ressources humaines', 'La crise que vit aujourd''hui l''école ivoirienne est imputable à plusieurs facteurs d''ordres sociaux,institutionnels,politiques et organisationnels.La motivation des principaux acteurs dont les enseignants sont régulièrement remis en cause dans les études menées à ce titre.L''objectif principal de cette étude est de déterminer l''influence des salaires et des avantages sociaux sur la motivation au travail chez les enseignants du groupe scolaire Emmanuel Trinité.', 'salaire avantages sociaux motivation travail enseignants', '#8A5A00', 'memoire', 81, '2015-12-21 10:31:41', 'Gestion des ressources humaines', 'Master'),
(150, 'problématique (la) de la promotion des droits de l''enfant en Afrique:Le cas du droit à l''éducation des enfants en Côte d''Ivoire', NULL, 'Amalan Hermance N''GUESSAN', NULL, 2014, 'Français', 'Mémoire', '340 NGU', 'Bibliothèque principale — Droit', NULL, 'droit droit enfant education afrique cote ivoire', '#3D4F5C', 'memoire', 65, '2015-12-28 09:45:07', 'II', 'Master'),
(151, 'Perception des messages du marketing social,niveau d''instruction et attitude des professionnelles du sexe à l''égard du préservatif à N''djamena', NULL, 'Judith Alhéré MAMADOU', NULL, 2015, 'Français', 'Mémoire', '658 MAM', 'Bibliothèque principale — Marketing', 'La présente étude vise à examiner l''influence de la perception des messages du marketing social et du niveau d''instruction des professionnelles du sexe sur leur attitude à l''égard du préservatif', 'marketing social professionnelles sexe preservatif n djamena', '#6B2D5C', 'memoire', 47, '2015-12-28 10:13:37', 'II', 'Master'),
(152, 'Motivation (la) et la performance des merchandiseurs d''unilever Côte d''Ivoire', NULL, 'Edwige Prisca ZOUGOURI', NULL, 2015, 'Français', 'Mémoire', '658 ZOU', 'Bibliothèque principale — Gestion des ressources humaines', 'La présent étude a pour objet d''examiner l''impact de la satisfaction par rapport au salaire et de la définition des objectifs de travail des merchandiseurs sur leur performance.', 'motivation performance merchandiseurs unilever cote ivoire', '#101B33', 'memoire', 80, '2015-12-28 10:23:55', 'II', 'Master'),
(153, 'Protection (la) du contribuable en matière de contrôle fiscal en Côte d''Ivoire', NULL, 'Khadissa Sandrine Marie-Ange YAPO', NULL, 2015, 'Français', 'Mémoire', '340 YAP', 'Bibliothèque principale — Mémoires', NULL, 'droit protection contribuable controle fiscal cote ivoire', '#1F4E79', 'memoire', 70, '2016-01-25 08:40:39', 'Droit: fiscalité des entreprises', 'Master'),
(155, 'Investissement public et croissance économique en Côte d''Ivoire', NULL, 'Jean Michel Roméo N''GBO', NULL, 2015, 'Français', 'Mémoire', '330 NGB', 'Bibliothèque principale — Mémoires', 'Comme la plupart des pays en développement,la Côte d''Ivoire a engagé des réformes structurelles au début des années 1980 qui n''ont pas permis d''enregistrer des progrès notables sur le plan de la croissance économique et du recul de la pauvreté.Au cours de la dernière décennie,le taux de croissance du produit intérieur brut (PIB) réel n''a guère dépassé les 5% et les investissements publics n''ont cessé de décroître en volume.L''objectif de ce travail consiste à évaluer des investissements publics sur la croissance économique en Côte d''Ivoire.', 'economie investissement public croissance economique cote ivoire', '#2E5E4E', 'memoire', 75, '2016-01-25 09:21:26', 'Non précisée', 'Master'),
(157, 'Analyse de la corruption en Côte d''Ivoire', NULL, 'Djedji Franck-Antonin SE', NULL, 2016, 'Français', 'Mémoire', '330 SED', 'Bibliothèque principale — Mémoires', 'Ce mémoire s''ouvre sur le thème de la corruption en Côte d''Ivoire.A la vue des insuffisances dans la lutte contre ce fléau qui mine notre société,il s''est vu impératif de mener une réflexion sur les procédures de lutte existantes.', 'corruption pouvoir achat cote ivoire', '#8A5A00', 'memoire', 65, '2016-01-25 10:27:20', 'Économie', 'Master'),
(158, 'Profil de carrière,perception de l''organisation et performance en entreprise : Cas de coditrans', NULL, 'épouse Augustt Marie Clémence FRONDO', NULL, NULL, 'Français', 'Mémoire', '658 FRO', 'Bibliothèque principale — Mémoires', 'La présente étude a pour objectif d''examiner l''influence du profil de carrière et de la perception de l''organisation sur la performance des travailleurs de coditrans.', 'gestion profil carriere performance entreprise', '#3D4F5C', 'memoire', 39, '2016-01-25 10:45:45', 'Non précisée', 'Master'),
(159, 'Catégorie socioprofessionnelle,performance et mobilité des travailleurs de la SODEFOR', NULL, 'Ena Roseline Nadia DOGUI', NULL, 2015, 'Français', 'Mémoire', '658 DOG', 'Bibliothèque principale — Mémoires', 'La présent étude a pour objectif d''examiner l''influence de la catégorie socioprofessionnelle et de la performance des travailleurs de la SODEFOR sur leur mobilité interne.', 'gestion ressources humaines categorie socioprofessionnelle mobilite sodefor', '#6B2D5C', 'memoire', 154, '2016-01-25 11:02:11', 'Gestion des ressources humaine', 'Master'),
(160, 'Processus (le) budgétaire et la performance des PME : Application au cas Sive', NULL, 'Kouassi Jean-Michel DRAMAN', NULL, 2012, 'Français', 'Mémoire', '658 DRA', 'Bibliothèque principale — Finance', 'Le processus budgétaire a été l''objet de plusieurs études dans le milieu de la recherche en sciences de gestion.Celles portant sur la relation entre le budget et la performance de l''entreprise ont donné lieu à des résultats divergents dans la mesure où certains chercheurs ont montré que le processus budgétaire permettait à l''entreprise d''être performante.', 'processus budgetaire performance pme sive', '#101B33', 'memoire', 75, '2016-03-02 12:39:01', 'Finance', 'Master'),
(161, 'Impact du mobile banking sur le niveau d''inclusion financière en Côte d''Ivoire', NULL, 'Kouamé Jöel-Arnaud DEHOULE', NULL, 2015, 'Français', 'Mémoire', '658 DEH', 'Bibliothèque principale — Finance', NULL, 'mobile banking inclusion financiere cote ivoire', '#1F4E79', 'memoire', 75, '2016-03-02 13:47:16', 'Finance', 'Master'),
(162, 'Conquête (la) des clients sur un marché purement concurrentiel : Cas du marché de l''eau minérale en Côte d''Ivoire', NULL, 'Zoko Ulrich Davy TAPE', NULL, 2016, 'Français', 'Mémoire', '658 TAP', 'Bibliothèque principale — Management', 'Le marché de l''eau minérale en Côte d''Ivoire a enregistré lors de la dernière décennie l''arrivé de plusieurs nouvelles entreprises à travers la commercialisation de nouvelles marques.Ce marché devient de plus en plus concurrentiel donnant une importance primordiale au choix des clients face aux différentes marques présentes sur le marché.', 'clients marche concurrentiel eau minerale cote ivoire', '#7A2E2E', 'memoire', 87, '2016-03-02 13:57:32', 'Management', 'Master'),
(163, 'Gouvernance d''entreprise et prévention de la fraude comptable : Cas des entreprises ivoiriennes', NULL, 'N''gbesso Igor ESSE', NULL, 2013, 'Français', 'Mémoire', '657 ESS', 'Bibliothèque principale — Mémoires', 'Dans le dynamisme émergent de l''économie de notre pays,la fraude comptable constitue un handicap majeur.La pérennité de nos organisations est rongée par la fraude comptable au sein des entreprises ivoiriennes et celles du monde.Ainsi,les entreprises ont développé un système de gouvernance en vue de lutter contre ce phénomène.', 'gouvernance entreprise fraude comptable entreprises ivoiriennes', '#2E5E4E', 'memoire', 80, '2016-03-02 14:18:34', 'Non précisée', 'Master'),
(164, 'Guide méthodologique universitaire : Un programme en 12 semaines', '978-2-7606-2264-7', 'Aude JIMENEZ, Jamal EDDINE TADLAOUI, Jean TREPANIER', 'Les presses de l''université de montréal', 2011, 'Français', 'Sciences sociales', '378.1 JIM', 'Bibliothèque principale — Enseignement', 'Voici un programme en 12 semaines pour vous aider à bien interpréter des examens et des travaux;prendre efficacement des notes;bien cibler vos recherches bibliographiques;utiliser internet à bon escient;tirer le meilleur parti des connaissances acquises;construire une argumentation solide;rédiger clairement

Annexes', 'sciences sociales methode guide', '#5B3A7A', 'livre', 146, '2016-04-06 15:52:25', NULL, NULL),
(165, 'Communication organisationnelle : Approches,processus et enjeux', '978-2-7650-2953-3', 'Sylvie GROSJEAN, Luc BONNEVILLE', 'Chenelière Education', 2011, 'Français', 'Sciences appliquées', '658.45 GRO', 'Bibliothèque principale — Gestion de l''entreprise', 'L’ouvrage est consacré à la communication organisationnelle qui comprend toutes les formes de communication utilisées par une organisation pour communiquer avec ses clients ou employés. Né de la collaboration de plusieurs auteurs de qualité du champ des sciences de l’information et de la communication, cet ouvrage est assez conséquent : il contient 346 pages en grand format. Le livre peut se lire chapitre après chapitre ou dans le désordre selon l’intérêt du lecteur pour un sujet particulier. Il demande une lecture appliquée, nécessaire à une bonne compréhension du thème abordé. Il revient sur l’histoire et les origines de la communication organisationnelle, développe ses différentes approches et montre en quoi ses applications sont importantes aujourd’hui. Pour le spécialiste en sciences de gestion, il rappelle certains ouvrages en « théorie des organisations » par les nombreuses énumérations théoriques qui sont faites au fil des chapitres. Ce travail de recherche est un bon éclairage pour mieux comprendre le champ assez nouveau de la communication organisationnelle.

Gloss.Bibliogr.Index', 'communication organisationnelle approche processus enjeux', '#8A5A00', 'livre', 346, '2016-04-06 16:40:01', NULL, NULL),
(166, 'Marketing des services', '978-2-7440-7265-9', 'Christopher LOVELOCK, Jochen WIRTZ, Denis LAPERT, Annie MUNOS', 'Pearson', 2008, 'Français', 'Sciences appliquées', '658.8 LOV', 'Bibliothèque principale — Marketing', 'Secteur économique très dynamique (à l’origine des ¾ des richesses en France) les services recouvrent une grande diversité d’activités menées par des organisations très différentes : banque transports commerce de détail écoles associations médecins restaurants… Comment alors développer une stratégie marketing adaptée et performante? Résolument axé sur les problématiques managériales et de marketing stratégique ce manuel montre comment utiliser différents concepts cadres d’analyse et méthodes pour identifier et relever les défis auxquels sont confrontés les entreprises de services. Il repose sur des études universitaires sérieuses des recherches récentes et des illustrations concrètes. Cette nouvelle édition analyse les bouleversements à l’œuvre : les services empiètent sur le terrain classique des produits (location versus achat). Leur banalisation a pour revers une sévère concurrence par les prix au détriment de la qualité (hotline des FAI) et/ou une tarification de plus en plus complexe mais la création de valeur pour les entreprises passe plus que jamais par les services notamment au-delà du produit. Outre un plan remanié pour mieux dégager les éléments stratégiques des éléments opérationnels cet ouvrage propose une sélection entièrement nouvelle de lectures (innovation dans les services culture de services orientation client) et d’études de cas (une banque internationale un garage automobile eBay la consommation de services des étudiants…). Enfin de nombreux nouveaux exemples viennent illustrer la singularité et le dynamisme des services. Par son orientation managériale et son parfait équilibre entre théorie et pratique l’ouvrage intéressera autant les étudiants en marketing que les professionnels du secteur.

Index.', 'marketing services', '#3D4F5C', 'livre', 620, '2016-04-06 17:31:43', NULL, NULL),
(167, 'Savoir plus : Outils et méthodes de travail intellectuel', '978-2-7650-1208-5', 'Raymond Robert TREMBLAY, Guy ROCHER', 'Chenelière Education', 2006, 'Français', 'Sciences sociales', '378.1 TRE', 'Bibliothèque principale — Enseignement', 'Encore plus de savoir Sans perdre les qualités qui ont fait son succès, Savoir plus présente près de 40 % de contenu inédit, résolument axé sur la pratique (la prise de notes, des exemples de dossiers de presse, de comptes rendus et de dissertations critiques). Ce guide du « bien travailler » présente les techniques de base pour étudier, faire une recherche et rédiger un travail en sciences humaines ou dans une autre discipline et aide les étudiants à se préparer aux examens, à structurer leurs présentations orales et écrites et à travailler intelligemment, seuls ou en équipes. De plus, cette 2e édition comporte une nouvelle mise en page et organisation pour encore plus de clarté. Elle contient davantage d''exemples et d''exercices ainsi que des capsules d''information sur l''utilisation des technologies telles que Outlook, Palm, la recherche sur le Web et l''utilisation des banques de données. Des explications claires et complètes, des outils et des références utiles ainsi que des exercices concrets donneront aux étudiants les clés de la réussite, tant au collégial qu''à l''université.

Index', 'outils methodes travail intellectuel', '#6B2D5C', 'livre', 230, '2016-04-06 18:16:47', NULL, NULL),
(168, 'Evaluation (l'') : Concepts et méthodes', '978-2-7606-2221-0', 'Astrid BROUSSELLE, François CHAMPAGNE, André-Pierre CONTANDRIOPOULOS, Zulmina HARTZ', 'Les presses de l''université de montréal', 2011, 'Français', 'Sciences sociales', '361 BRO', 'Bibliothèque principale — Etude de développement', 'Quiconque juge évalue ; à ce titre, l’évaluation est universelle. Mais cette activité humaine peut être plus ou moins formalisée, et des stratégies peuvent être adoptées pour en augmenter la validité. Dans la pratique, la rigueur méthodologique autant que la réponse aux besoins réels des organismes demandeurs et le souci constant de l’utilisation de l’information produite sont les meilleurs garants d’une évaluation réussie. Exhaustif et pragmatique, cet ouvrage présente le modèle d’évaluation qui s’élabore depuis 20 ans autour du cours « Méthodes d’évaluation » du secteur de la santé publique de l’Université de Montréal. Si la plupart des exemples utilisés sont issus du domaine de la santé, le modèle proposé s’applique à l’étude des interventions de tous les secteurs, comme l’éducation, l’administration ou les sciences politiques. Ce manuel permettra aux étudiants, aux chercheurs et aux professionnels qui ont recours à l’évaluation de mieux définir les interventions soumises à leur expertise, et de choisir les approches et les questions les mieux adaptées à chaque contexte. Les directeurs enseignent l’évaluation de programme et sont membres du Groupe de recherche interdisciplinaire en santé (GRIS) de l’Université de Montréal. Praticiens, chercheurs et enseignants, les auteurs comptent parmi les meilleurs spécialistes de l’évaluation.

Bibliogr.', 'evaluation sante publique concepts methodes', '#101B33', 'livre', 332, '2016-04-07 10:01:57', NULL, NULL),
(169, 'Introduction à la démographie', '978-2-200-60185-0', 'Cathérine ROLLET, François DE SINGLY', 'Armand colin', 2015, 'Français', 'Sciences sociales', '304.6 ROL', 'Bibliothèque principale — Sociologie', 'La démographie participe aux grands débats de ce début du XXIe siècle : où en est-on dans la transition démographique ? La fécondité diminue-t-elle dans tous les pays du monde ? Combien serons-nous sur la planète à la fin du siècle ? Quelle est l’ampleur des migrations ? Comment mesurer l’intégration des migrants ? Quel est l’impact d’une épidémie comme le sida ? À chaque question correspondent des données et des méthodes d’analyse spécifiques. Cet ouvrage offre une synthèse de tout ce qu’il faut savoir (histoire, méthodes, champs, enjeux). Il tient compte des évolutions en matière de fécondité, de migrations et de mortalité, et explore les comportements nouveaux comme les unions par le PACS ou la procréation médicalement assistée. Il présente également les résultats d’enquêtes menées par l’INSEE et par l’INED sur les relations intergénérationnelles et de voisinage, les appartenances (langues parlées en France), la venue d’un enfant dans la famille, ce qui relie la démographie aux autres sciences sociales.

Bibliogr.', 'population demographie mortalite procreation urbanisation', '#1F4E79', 'livre', 127, '2016-04-07 10:35:57', NULL, NULL),
(170, 'Introduction à la démographie : Domaines et approches', '978-2-200-25991-4', 'Cathérine ROLLET, François DE SINGLY', 'Armand colin', 2011, 'Français', 'Sciences sociales', '304.6 ROL', 'Bibliothèque principale — Sociologie', 'La démographie participe aux grands débats de ce début du XXIe siècle : où en est-on dans la transition démographique ? La fécondité diminue-t-elle dans tous les pays du monde ? Combien serons-nous sur la planète à la fin du siècle ? Quelle est l’ampleur des migrations ? Comment mesurer l’intégration des migrants ? Quel est l’impact d’une épidémie comme le sida ? À chaque question correspondent des données et des méthodes d’analyse spécifiques. Offrant à l’étudiant et au public intéressés une synthèse de tout ce qu’il faut savoir (histoire, méthodes, champs, enjeux) sur cette science dont le point le plus sensible est l’interprétation que l’on fait de ses résultats, cette 3e édition a été complètement remaniée. Elle tient compte des évolutions les plus récentes en matière de fécondité, de migrations et de mortalité, et explore les comportements nouveaux comme les unions par le PACS ou la procréation médicalement assistée. Elle présente également les résultats des récentes enquêtes menées par l’INSEE et par l’INED sur des sujets aussi variés que les relations intergénérationnelles et de voisinage, les appartenances (langues parlées en France), la venue d’un enfant dans la famille, ce qui relie la démographie aux autres sciences sociales.', 'population demographie mortalite procreation urbanisation', '#7A2E2E', 'livre', NULL, '2016-04-07 11:03:41', NULL, NULL),
(171, 'Démographie : Eléments d''analyse et évolution du peuplement humain', '978-2-7061-1086-3', 'Annie VIDAL', 'PUG', 2002, 'Français', 'Sciences sociales', '304.6 VID', 'Bibliothèque principale — Sociologie', 'Explosion de l''épidémie de SIDA, chute de l''espérance de vie dans de nombreux pays. Régression des morts subites du nourrisson dans les pays développés. Baisse plus rapide que prévue de la fécondité au Maghreb et en Afrique subsaharienne. Un statut pour les couples non mariés - le PACS - et fin des recensements classiques en France. La dernière décennie " démographique " a été riche en faits nouveaux tout en prolongeant les tendances lourdes antérieures : poursuite du vieillissement des populations, ralentissement de la croissance démographique mondiale, stabilisation de la population mondiale : terme de la dynamique du peuplement ou mythe de la croissance zéro ? Les démographes ont élaboré des outils et des méthodes qui permettent d''éclairer ces faits bruts et ces tendances. C''est l''objet de l''analyse démographique. Après une présentation des sources d''information, l''ouvrage aborde les outils et méthodes de traitement des phénomènes démographiques (mortalité, fécondité, nuptialité, migrations) en liaison avec les faits démographiques et leur évolution.

Bibliogr.', 'demographie mortalite fecondite nuptialite migration', '#2E5E4E', 'livre', 192, '2016-04-07 11:15:43', NULL, NULL),
(172, 'English dictionary', '978-0-00-783277-4', 'Anonyme', 'Harpercollins publishers', 2008, 'Anglais', 'Dictionnaire', '423 ENG', 'Bibliothèque principale — Dictionnaires', 'Use a collins dictionnary and be one the best-informed language users in the world', 'dictionnaire anglais', '#5B3A7A', 'livre', 614, '2016-04-15 11:52:20', NULL, NULL),
(173, 'English dictionnary', '978-1-85534-221-7', 'Anonyme', 'Children''s Leisure Products Limited', 1998, 'Anglais', 'Dictionnaire', '423 ENG', 'Bibliothèque principale — Dictionnaires', 'Dictionnary of over 100,000 clear and accurate definitions', 'dictionnaire anglais', '#8A5A00', 'livre', 479, '2016-04-15 12:03:42', NULL, NULL),
(174, 'Marketing communications : Engagement,stratégies and practice', '978-0-273-68772-6', 'Chris FILL', 'Prentice Hall Europe', 2006, 'Anglais', 'Sciences appliquées', '658.8 FIL', 'Bibliothèque principale — Marketing', 'Well written,erudite,scholarly and academically robust,this text offers clear operational insight into industry relationships,current practises and methodology.This book is ideal for the aspirant practitioner and marketing communications student alike.

Index', 'marketing communications engagement strategies practice', '#3D4F5C', 'livre', 911, '2016-04-15 12:23:41', NULL, NULL),
(175, 'Microeconomics', '978-0-582-40487-8', 'Hugh GRAVELLE, Ray REES', 'Pearson Education Limited', 2004, 'Anglais', 'Sciences sociales', '338.5 GRA', 'Bibliothèque principale — Economie', 'To me,the strong point of the book is its clear explanation with some clever graphical analyses.The later chapters are especially noteworthy in presenting a unified,coherent introduction to ucertainty and the economics of information.

Bibliogr.index', 'microeconomie production monopole', '#6B2D5C', 'livre', 738, '2016-04-15 13:01:19', NULL, NULL),
(176, 'People resourcing', '978-1-84398-198-5', 'Stephen TAYLOR', 'Cipd', 2008, 'Français', 'Sciences appliquées', '658.3 TAY', 'Bibliothèque principale — Gestion des ressources humaines', 'People Resourcing is the leading textbook for the module CIPD PDS module and is closely aligned to CIPD standards. It provides a comprehensive overview of fundamental management issues such as attracting the best candidates, reducing staff turnover and improving employee performance, through both practical guidance and theoretical underpinning.

Index', 'gestion ressources humaines recrutement selection', '#101B33', 'livre', 623, '2016-04-15 13:14:00', NULL, NULL),
(177, 'Economics for business', '978-0-273-68335-3', 'John SLOMAN, Mark SUTCLIFFE', 'Pearson Education', 2004, 'Anglais', 'Sciences appliquées', '330 SLO', 'Bibliothèque principale — Economie', 'Economics for Business’ covers all the current issues facing today’s business world. Up-to-date case studies cover everything from the impact of the financial crisis to the examination of specific businesses.

Index', 'economie', '#1F4E79', 'livre', 726, '2016-04-15 15:11:47', NULL, NULL),
(178, 'Management', '978-0-13-149444-2', 'James A.F STONER, R.Edward FREEMAN, Daniel R., GILBERT JR', 'Prentice hall international', 1995, 'Anglais', 'Sciences appliquées', '658.14 STO', 'Bibliothèque principale — Management', 'These are unabridged paperback reprints of established titles widely used by universities and colleges throughout the world.

Index', 'management', '#7A2E2E', 'livre', 628, '2016-04-16 09:20:29', NULL, NULL),
(179, 'European union law', '978-0-521-12151-4', 'Damian CHALMERS, Gareth DAVIES, Giorgio MONTI', 'Cambridge', 2010, 'Anglais', 'Sciences sociales', '341.242 CHA', 'Bibliothèque principale — Droit', 'This new edition Awaited eagerly Significantly revised after-has-been extensive user feedback to meet current teaching requirements. The first major textbook to be published since the rejuvenation of the Lisbon Treaty, it responsibility for fuels the best Elements of the first edition - The Engaging, Easily understandable writing style, extracts from a variety of sources showing the establishment, interpretation and enforcement of the law and comprehensive coverage. In addition It has separate chapters on EU law in national courts, governance and external relationships Reflecting the new directions in the field qui est moving. The examination of the free movement of goods and competition law has-been restructured. Chapter introductions Clearly set out what will be covered in section Each ALLOWING students to approach complex material with confidence and reading sections further Top detailed study encourages further Top. Put simply, it is required reading for all serious students of EU law.

Index', 'union europeenne droit loi institution justice', '#2E5E4E', 'livre', 1116, '2016-04-16 09:47:22', NULL, NULL),
(180, 'The european Union : Economics and policies', '978-0-273-67999-8', 'Ali M. EL-AGRAA', 'Prentice Hall', 2004, 'Anglais', 'Sciences sociales', '337.142 ELA', 'Bibliothèque principale — Economie', 'The European Union is designed for readers from all disciplines studying the EU, its economics and policies, and the effects of economic integration. Its wealth of information, detail and analysis will ensure that it is read by students, researchers and professional policymakers alike.The European Union gained an excellent reputation since it first published and has established itself as a best-selling textbook in the field, offering a uniquely comprehensive guide to the economics and policies of the European Union.

Index', 'union europeene economie politique', '#5B3A7A', 'livre', 566, '2016-04-16 11:29:53', NULL, NULL),
(181, 'Apocalyse khmère', '978-2-84948-164-6', 'Somanos SAR', 'Jean Picollec', 2003, 'Français', 'Sciences sociales', '303.64 SAR', 'Bibliothèque principale — Sociologie', 'Sous le Kampuchéa démocratique, alors dirigé par les Khmers rouges de Pol Pot, un million sept cent mille Cambodgiens ont trouvé la mort. Exécutions sommaires, travaux forcés, mauvais traitements, privation, famine et désespoir, tel fut le lot quotidien du peuple khmer d''avril 1975 à janvier 1979. Dans ce témoignage sobre mais sans détour, l''auteur retrace ces quatre années vécues sous l férule impitoyable d''Angkar, nom de l''organisation chargée de façonner un peuple nouveau, quatre années d''une vie dans les camps de la mort, où il a vu sa famille, père, frères, sœurs, tantes, oncles, cousins dévorés par le monstre communiste. Quatre années d''apocalypse', 'guerre civile revolution apocalypse', '#8A5A00', 'livre', 307, '2016-04-16 12:05:45', NULL, NULL),
(182, 'Un destin pour l''Afrique : L''Afrique d''un continent', '978-2-7499-0388-0', 'Abdoulaye WADE', 'Michel Lafon', 2005, 'Français', 'Sciences sociales', '320.12 WAD', 'Bibliothèque principale — Sciences Politiques', 'La réédition de l''ouvrage de Me Abdoulaye Wade donne suite aux demandes pressantes d''un lectorat avide de découvrir le message, mais surtout la réflexion théorique et la réponse de l''auteur face aux angoisses d''une Afrique ballottée par les remous d''une globalisation tous azimuts.

Bibliogr.', 'geopolitique afrique', '#3D4F5C', 'livre', 246, '2016-04-16 12:24:13', NULL, NULL),
(183, 'Mes dernières paroles pour l''Afrique : Rassemblement et réconciliation à quelle condition?', '978-2-84948-185-1', 'Zaourou Bernard ZADI', 'Frat Mat Editions', 2013, 'Français', 'Sciences sociales', '320.5 ZAD', 'Bibliothèque principale — Sciences Politiques', 'Le présent manifeste constitue un appel à l''appel à tous les intellectuels vivant en terre ivoirienne,ceux du public et ceux du privé et notamment les universitaires,les étudiants,les journalistes de haut niveau et les créateurs d''art et de littérature.', 'ideologie politique afrique rassemblement reconciliation', '#6B2D5C', 'livre', 79, '2016-04-16 12:44:50', NULL, NULL),
(184, 'Obligation (l'') de renseignement du banquier en Côte d''Ivoire', NULL, 'Laureen Karlène Abouah ANGO', NULL, 2016, 'Français', 'Mémoire', '340 ANG', 'Bibliothèque principale — Droit', NULL, 'obligation renseignement banquier cote ivoire', '#101B33', 'memoire', 68, '2016-05-23 09:05:09', 'Droit', 'Master'),
(185, 'Impact (l'') de l''investissement immobilier dans la gestion dans l''UEMOA', NULL, 'Gohou Marie C.Siamba KONE', NULL, 2014, 'Français', 'Mémoire', '658 KON', 'Bibliothèque principale — Finance', 'L''investissement immobilier connaît de plus en plus de succès,tant de la part des investisseurs institutionnels et des particuliers.Avant de prendre la décision d''investir dans un tel actif,il faut se demander quels sont ses objectifs et les contraintes en termes de rendement et de risque pour l''investisseur.', 'investissement immobilier gestion portefeuille uemoa', '#1F4E79', 'memoire', 67, '2016-05-23 09:44:15', 'Finance', 'Master'),
(186, 'Déterminants de la dégradation du portefeuille créance au sein des SFD de Côte d''Ivoire', NULL, 'Brou Victorien ANGUI', NULL, 2015, 'Français', 'Mémoire', '658 ANG', 'Bibliothèque principale — Finance', 'Les SFD sont des intermédiaires financiers sans pouvoir de création monétaire.Ce rôle d''intermédiaire financier trouve sa raison d''être dans la théorie moderne d''intermédiation.Aujourd''hui la micro finance s''est élargie pour inclure désormais une gamme de services variés.L''objectif général de notre étude est d''identifier les différents déterminants à l''origine de la réduction de la probabilité de remboursement de créance au sein des SFD de Côte d''Ivoire.', 'determinant degradation portefeuille creance sfd cote ivoire', '#7A2E2E', 'memoire', 67, '2016-05-23 10:09:54', 'Finance', 'Master'),
(187, 'Etude de faisabilité et de rentabilité d''une société d''apporteur d''affaires sur le marché boursier de l''espace UEMOA: cas de N''diouryah', NULL, 'Abdoulaye TOURE', NULL, 2016, 'Français', 'Mémoire', '658 TOU', 'Bibliothèque principale — Finance', 'Ce rapport vise à étudier la faisabilité et la rentabilité d''un projet d''apporteur d''affaires sur la BRVM.Nous avons utilisé les données de la banque mondiale mondiale année 2015 et des prix collectés sur le marché au cours de l''année 2015.Le filtre de Hodrick et Prescott nous a permis d''extraire l''inflation tendancielle et l''approche univarrié de Box et Jenkins a été utilisée pour la prévision du coût du projet.', 'societe apporteurs affaires marche boursier espace uemoa n diouryah', '#2E5E4E', 'memoire', 82, '2016-05-23 10:37:01', 'Finance', 'Master'),
(188, 'Actions de lutte contre la traite des enfants en Côte d''Ivoire', NULL, 'Gueu Victorien OUEI', NULL, 2013, 'Français', 'Mémoire', '340 OUE', 'Bibliothèque principale — Droit', NULL, 'droit international traite enfants cote ivoire', '#5B3A7A', 'memoire', 61, '2016-05-23 10:55:12', 'Droit', 'Master'),
(189, 'Mesures (les) d''incitation fiscale et la réalisation des investissements directs étrangers en Côte d''Ivoire', NULL, 'Agbatous Jean Pascal DAGOU', NULL, 2015, 'Français', 'Mémoire', '340 DAG', 'Bibliothèque principale — Droit', NULL, 'fiscalite investissements directs etrangers cote ivoire', '#8A5A00', 'memoire', 108, '2016-05-23 11:08:12', 'Droit', 'Master'),
(190, 'Réglementation prudentielle et gestion des risques en assurance:Application de <<solvabilité II', NULL, 'Cho Rebecca GNANCHOU', NULL, 2014, 'Français', 'Mémoire', '658 GNA', 'Bibliothèque principale — Sciences Politiques', 'Cette étude a pour objectif d''évaluer l''incidence qu''aura l''application de solvabilité II sur la gestion des risques des assureurs.Elle s''inscrit,pour ce faire,dans le cadre technique de l''analyse de la gestion des risques en assurance.Pour atteindre cet objectif,nous proposons un point de vue général dans lequel le niveau du capital cible est pris en compte.', 'finance gestion risques assurance', '#3D4F5C', 'memoire', 78, '2016-05-23 11:23:34', 'Sciences Politiques', 'Master'),
(191, 'Eviews 7 user guide I', '978-1-88041-140-7', 'Anonyme', 'QMS', 2009, 'Anglais', 'Informatique', '005 EVI', 'Bibliothèque principale — Informatique', 'Index', 'programmation logiciel eviews7', '#6B2D5C', 'livre', 670, '2016-05-23 12:06:31', NULL, NULL),
(192, 'Eviews7 user''s guide II', '978-1-884111-41-4', 'Anonyme', 'QMS', 2009, 'Anglais', 'Informatique', '005 EVI', 'Bibliothèque principale — Informatique', NULL, 'programmation logiciel eviews7', '#101B33', 'livre', 818, '2016-05-23 12:13:13', NULL, NULL),
(193, 'Eviews7 object reference', '978-1-88041-142-1', 'Anonyme', 'QMS', 2009, 'Anglais', 'Informatique', '005 EVI', 'Bibliothèque principale — Informatique', 'Index', 'programmation logiciel eviews7 object reference', '#1F4E79', 'livre', 760, '2016-05-23 12:22:36', NULL, NULL),
(194, 'Eviews7 command and programming reference', '978-1-88041-143-8', 'Anonyme', 'QMS', 2009, 'Anglais', 'Informatique', '005 EVI', 'Bibliothèque principale — Informatique', NULL, 'programmation logiciel eviews7', '#7A2E2E', 'livre', 564, '2016-05-23 12:29:25', NULL, NULL),
(195, 'Eviews illustrated : For version 7', '978-1-88041-144-5', 'Richard STARTZ', 'QMS', 2009, 'Anglais', 'Informatique', '005 STA', 'Bibliothèque principale — Informatique', 'Index', 'programmation logiciel eviews7', '#2E5E4E', 'livre', 420, '2016-05-23 12:41:53', NULL, NULL),
(196, 'Traité pratique de procédure pénale', '978-2-363-50005-2', 'Kouakou Eloi YAO', 'Les éditions ABC', 2016, 'Français', 'Sciences sociales', '345.05 YAO', 'Bibliothèque principale — Droit pénal', 'Permettre une répression efficace des infractions,et à la victime d''obtenir la réparation de son préjudice,tout en garantissant au prévenu ou à l''inculpé les moyens de sa défense,telle est la noble mission que s''assigne la procédure pénale dans le labyrinthe de la justice répressive.

Annexes', 'procedure penale proces penal droit', '#5B3A7A', 'livre', 462, '2016-06-07 10:19:01', NULL, NULL),
(198, 'Réforme (la) des Nations Unies en Afrique : << Unis dans l''Afrique >>', '978-2-371-63000-0', 'Babacar Cissé, Luc-Joel Grégoire, Christian DO ROSARIO, Toikeusse Albert MABRI', 'Grandvaux', 2016, 'Français', 'Sciences sociales', '361 CIS', 'Bibliothèque principale — Etude de développement', 'Pour être encore plus innovante,réactive et efficace au service de la paix,de la sécurité et du développement durable,l''Organisation des Nations Unies (ONU) s"est engagée dans une réforme intitulée << Unis dans l''action >>.Cette réforme définit les orientations stratégiques,les nouvelles pratiques de coopération et permet de perfectionner la coordination des agences de l''ONU;

Annexes.Bibliogr.', 'developpement durable onu cooperation afrique', '#3D4F5C', 'livre', 397, '2016-06-21 10:08:27', NULL, NULL),
(199, 'Développement durable et émergence de l''Afrique', '978-2-909550-98-5', 'Remy ALLAH-KOUADIO, Babacar Cissé, Luc-Joel Grégoire', 'Grandvaux', 2016, 'Français', 'Sciences sociales', '361 ALL', 'Bibliothèque principale — Etude de développement', 'L''Afrique dispose d''une fenêtre d''opportunité unique pour accélérer sa marche vers l''émergence.Ses potentialités sont exceptionnelles,tant sur le plan humain,puisqu''elle est aujourd''hui peuplée de plus d''un milliard d''habitants,que du point de vue agricole,minier ou énergétique.Toutefois,ses ambitions de développement ne pourront se réaliser sans prendre en compte les défis du développement humain durable et ceux de l''adaptation au changement climatique.

Bibliogr.Acronymes', 'developpement durable emergence afrique', '#6B2D5C', 'livre', 782, '2016-06-21 10:42:06', NULL, NULL),
(200, 'Sustainable development and the emergence of Africa', '978-2-909550-99-2', 'Remy ALLAH-KOUADIO, Babacar Cissé, Luc-Joel Grégoire', 'Grandvaux', 2016, 'Anglais', 'Sciences sociales', '361 ALL', 'Bibliothèque principale — Etude de développement', 'Africa has a unique window of opportunity to accelerate its progress towards emergence.Its potential is exceptional,on the human front-with its population of over one billion inhabitants-as well as on the agriculture,mining or energy fronts.

Annexes.Bibliogr.', 'development emergence africa', '#101B33', 'livre', 806, '2016-06-21 11:23:20', NULL, NULL),
(201, 'Cahiers (les) de la SFSIC', NULL, 'Anonyme', NULL, 2016, 'Français', 'Sciences sociales', '302.24 CAH', 'Bibliothèque principale — communication', 'J''aurais aimé,une fois dans ma vie,pleinement communiquer avec un animal.C''est un but inaccessible. Il m''est presque douloureux de savoir que je ne pourrai jamais trouver de quoi composée la matière et la structure de l''univers.Cela eût signifié:être capable de parler avec un oiseau.Mais là est la frontière qu''on ne peut franchir.Traverser cette frontière serait un grand bonheur pour moi.Si vous pouvez me procurer une bonne fée qui exaucerait un de mes vœux,c''est celui-là que je choisirais.', 'communication information sfsic', '#1F4E79', 'livre', 270, '2016-06-21 11:44:52', NULL, NULL),
(202, 'Redressement d''une compagnie d''assurance vie : Cas de la CEA-Vie', NULL, 'Guy Stéphane AYEMOU', NULL, 2009, 'Français', 'Mémoire', '658 AYE', 'Bibliothèque principale — Mémoires', 'Dans le cadre de l''obtention du master 2 en administration des affaires option finance(MBA2),nous avons réfléchi sur un thème sanctionné par la rédaction d''un mémoire de fin de cycle.Nos recherches ont porté sur le redressement d''une compagnie d''assurance vie:cas de la CEA-vie.L''objectif recherché en traitant ce présent thème est d''apporter des solutions concrètes en vue de relever la CEA-Vie,d''anticiper et lui éviter de subir" un redressement" des autorités de tutelle.', 'compagnie assurance vie cea vie finance cote ivoire', '#7A2E2E', 'memoire', 99, '2016-07-01 09:48:51', 'Non précisée', 'Master'),
(203, 'Impact (l) de l''intermédiation financière sur la croissance économique en Côte d''Ivoire', NULL, 'Bassiriki Nouhoun DIALLO', NULL, 2012, 'Français', 'Mémoire', '330 DIA', 'Bibliothèque principale — Mémoires', 'En observant les vingts dernières années de l''économie ivoirienne,nous constatons que le paysage bancaire s''est fortement densifié.Le nombre d''établissements bancaires a plus que triplé,passant de sept en 1989 à vingt-trois en 2011 avec un volume croissant de crédits accordés.Le taux de croissance économique s''est établi à moins de 2% en moyenne sur la période 2000-2010.La finalité de l''étude étant de déterminer l''impact des intermédiaires financiers sur la croissance économique en Côte d''Ivoire.', 'intermediation financiere developpement financier croissance', '#2E5E4E', 'memoire', 57, '2016-07-01 10:32:16', 'Non précisée', 'Master'),
(204, 'Analyse de l''accessibilité des PME/PMI aux crédits bancaires : Cas de la banque nationale d''investissement', NULL, 'Kodjo Williams AMAN', NULL, 2016, 'Français', 'Mémoire', '330 AMA', 'Bibliothèque principale — Mémoires', 'Cette étude analyse les déterminants de l''accessibilité des PME/PMI aux crédits bancaires en Côte d''Ivoire.', 'pme pmi credit bancaire bni', '#5B3A7A', 'memoire', 53, '2016-07-01 11:09:33', 'Non précisée', 'Master'),
(205, 'Impact des représentations sociales des banques sur la bancarisation des populations de yopougon', NULL, 'Adjoba Nadège ANDOH', NULL, 2015, 'Français', 'Mémoire', '658 AND', 'Bibliothèque principale — Mémoires', 'Le présent mémoire a pour objet l''étude de l''impact des représentations sociales des banques sur la bancarisation des populations de yopougon. Relativement à cela,nous avons réalisé une enquête par entretien et questionnaire auprès d''un échantillon de cents (100) personnes vivant à yopougon.', 'marketing banques bancarisation strategie yopougon', '#8A5A00', 'memoire', 74, '2016-07-01 11:29:06', 'Non précisée', 'Master'),
(206, 'CEDEAO (la) face au terrorisme transnational : mécanismes et stratégies de lutte', NULL, 'Lancina DIARRA', NULL, 2016, 'Français', 'Mémoire', '320 DIA', 'Bibliothèque principale — Mémoires', 'Le présent ouvrage vise à expliquer et à présenter les mécanismes et les stratégies mis en oeuvre par la CEDEAO pour endiguer l''expansion fulgurante de l''islamisme violent dans la région.', 'terrorisme transnational mecanismes lutte strategies lutte cedeao', '#3D4F5C', 'memoire', 156, '2016-07-01 11:53:20', 'Non précisée', 'Master'),
(207, 'Dette extérieure et croissance économique : Cas de la Côte d''Ivoire', NULL, 'Tiemoko Djibril TRAORE', NULL, 2015, 'Français', 'Mémoire', '330 TRA', 'Bibliothèque principale — Mémoires', 'L''objet de ce mémoire est de faire une analyse empirique de l''impact de la dette extérieure sur la croissance en Côte d''Ivoire.', 'dette exterieure croissance economique cote ivoire', '#6B2D5C', 'memoire', 65, '2016-07-01 12:15:47', 'Non précisée', 'Master'),
(208, 'Analyse de l''impact de la dette publique intérieure sur la croissance économique ivoirienne', NULL, 'Paul-Pacôme EGUE', NULL, 2014, 'Français', 'Mémoire', '330 EGU', 'Bibliothèque principale — Mémoires', 'Cette étude examine d''un point de vue théorique et empirique l''impact de la dette publique intérieure sur la croissance économique ivoirienne.', 'dette publique croissance economique cote ivoire', '#101B33', 'memoire', 54, '2016-07-01 12:23:42', 'Non précisée', 'Master'),
(209, 'Principes de microéconomie', '978-2-89710-803-8', 'Sharam MANOUCHEHRI, Fortura PETER, Marc PRUD''HOMME', 'Modulo', 2014, 'Français', 'Sciences sociales', '338.5 MAN', 'Bibliothèque principale — Economie', 'Ce guide est un outil indispensable pour l''étudiant qui désire approfondir sa compréhension de l''économie.L''ouvrage concrétise davantage les méthodes et les concepts présentés dans le manuel principes de microéconomie,2è édition.', 'microeconomie firmes externalites', '#1F4E79', 'livre', 314, '2016-08-11 09:54:00', NULL, NULL),
(210, 'Principes de macroéconomie', '978-2-89710-804-5', 'Peter FORTURA, Sharam MANOUCHEHRI, Marc PRUD''HOMME', 'Modulo', 2014, 'Français', 'Sciences sociales', '339 FOR', 'Bibliothèque principale — Economie', 'Ce guide est un outil indispensable pour l''étudiant qui désire approfondir sa compréhension de l''économie.L''ouvrage concrétise davantage les méthodes et les concepts présentés dans le manuel principes de macroéconomie,2è édition.', 'macroeconomie', '#7A2E2E', 'livre', 250, '2016-08-11 11:15:13', NULL, NULL),
(211, 'Savoir préparer une recherche : La définir,la structurer,la financer', '978-2-89105-825-4', 'André-Pierre CONTANDRIOPOULOS, François CHAMPAGNE, Louise POTVIN, Jean-Louis DENIS, Pierre BOYLE', 'Gaëtan morin', 2005, 'Français', 'Non classé', '001.4 CON', 'Bibliothèque principale — Généralité', 'Savoir préparer une recherche guidera systématiquement l''utilisateur à passer de la problématique au financement de son projet.Pratique et théorique,l''ouvrage se veut à la fois une introduction et une initiation aux approches et techniques pratiquées en recherche.

Annexes', 'recherche methodologie', '#2E5E4E', 'livre', 196, '2016-08-11 11:45:14', NULL, NULL),
(212, 'Plan (le) de communication : L''art de séduire ou convaincre les autres', '978-2-7637-7599-9', 'Bernard DAGENAIS', 'Les presses de l''université de Laval', 2011, 'Français', 'Sciences appliquées', '658.45 DAG', 'Bibliothèque principale — Gestion de l''entreprise', 'Une entreprise que ce soit un gouvernement,une association,une personne ou une cause doit s''adapter au public ou chercher à l''influencer.

Bibliogr.', 'communication planification entreprise organisation', '#5B3A7A', 'livre', 370, '2016-08-11 12:35:53', NULL, NULL),
(213, 'Recherche sociale : De la problématique à la collecte des données', '978-2-7605-1600-7', 'Bénoît GAUTHIER', NULL, 2009, 'Français', 'Sciences sociales', '300.4 GAU', 'Bibliothèque principale — Sociologie', 'Cet ouvrage constitue une importante source d''information et de reflexion sur l''approche contemporeine de la recherche sociale

Bibliogr.', 'sciences sociales recherche methodologie', '#8A5A00', 'livre', 767, '2016-08-11 12:59:04', NULL, NULL),
(214, 'Démographie (la) appliquée à la gestion publique et des entreprises', '978-2-950935-64-9', 'ASSOCIATION INTERNATIONALE DES DÉMOGRAPHES DE LANGUE FRANCAISE', 'AIDELF', 2003, 'Français', 'Sciences sociales', '304.6 ASS', 'Bibliothèque principale — Sociologie', 'Dans nos sociétés contemporaines,l''analyse démographique trouve une multitude de champs d''application aussi bien dans le domaine de la gestion publique que dans le cadre de la gestion de l''entreprise ou l''étude de la consommation.

Bibliogr.', 'population demographie gestion publique entreprises', '#3D4F5C', 'livre', 218, '2016-08-12 08:59:22', NULL, NULL),
(215, 'Démographie (la) québécoise : Enjeux du XXI è siècle', '978-2-7606-1885-5', 'Victor PICHE, Céline LE BOURDAIS', 'Les presses de l''université de montréal', 2007, 'Français', 'Sciences sociales', '304.6 PIC', 'Bibliothèque principale — Sociologie', 'Cet ouvrage constitue une véritable synthèse des transformations majeures que le québec a connues au cours du xxè siècle.On emploie volontiers le terme de révolution démographique pour désigner les nombreuses modifications de comportements à la base de la reproduction démographique et sociale.

Réf.bibliogr.', 'population demographie quebec', '#6B2D5C', 'livre', 319, '2016-08-12 09:20:04', NULL, NULL),
(216, 'Demography : Measuring and modeling population process', '978-1-557-86451-2', 'Samuel H. PRESTON, Patrick HEUVELINE, Michel GUILLOT', 'Blackwell', 2001, 'Anglais', 'Sciences sociales', '304.6 PRE', 'Bibliothèque principale — Sociologie', 'Ce livre présente et développe les méthodes et les modèles de base qui sont utilisées par les démographes pour étudier le comportement des populations humaines. Les procédures sont clairement et de façon concise élaborées à partir des principes et des applications étendues sont présentées.

Index', 'population demographie processus demographique', '#101B33', 'livre', 291, '2016-08-12 09:39:34', NULL, NULL),
(217, 'Population (la) chinoise : Mythes et réalités', '978-2-7606-1968-5', 'James Z. LEE, Wang FENG', 'Les presses de l''université de montréal', 2006, 'Français', 'Sciences sociales', '304.6 LEE', 'Bibliothèque principale — Sociologie', 'Pauvreté généralisée causée par la surpopulation,familles nombreuses et nécessiteuses,croissance démographique irrépressible,absence,avant les politiques de Mao,de tout contrôle des naissances...les préjugés au sujet de la Chine ont la vie dure.

Annexes.Bibliogr.', 'population demographie chine', '#1F4E79', 'livre', 285, '2016-08-12 10:24:22', NULL, NULL),
(218, 'Sociologie (la) des populations', '978-2-7606-1655-4', 'Hubert GERARD, Victor PICHE', 'Les presses de l''université de montréal', 1995, 'Français', 'Sciences sociales', '304.6 GER', 'Bibliothèque principale — Sociologie', 'Nous assistons depuis quelques décennies à la construction d''une nouvelle discipline,la sociologie des populations,qui prend principalement sa source au cœur des sciences sociales et des études démographiques et qui ouvre de nombreuses voies de recherche non encore explorées.', 'population demographie famille fecondite migration', '#7A2E2E', 'livre', 518, '2016-08-12 10:44:21', NULL, NULL),
(219, 'Enfants (les),la pauvreté et la richesse au Canada', '978-2-922245-37-0', 'Jacques HENRIPIN', 'Les éditions varia', 1998, 'Français', 'Sciences sociales', '305.23 HEN', 'Bibliothèque principale — Sociologie', 'Dans ce petit livre Jacques Henripin nous révèle l''importance des enfants pour le bon fonctionnement d''une société,explore les conditions matérielles et familiales de enfants canadiens et mesure leurs coûts de toutes sortes pour les parents.', 'enfants conditions sociales politique gouvernementale canada', '#2E5E4E', 'livre', 189, '2016-08-12 11:07:04', NULL, NULL),
(220, 'Techniques quantitatives en marketing', NULL, 'HEC MONTREAL', 'HEC Montréal', 2010, 'Français', 'Sciences appliquées', '658.8 HEC', 'Bibliothèque principale — Marketing', NULL, 'marketing techniques quantitatives analyse variance regression lineaire', '#5B3A7A', 'livre', 274, '2016-09-30 08:47:44', NULL, NULL),
(221, 'Gouvernance environnementale et croissance économique dans l''espace CEDEAO', NULL, 'Tatiana Carole GNAHORE', NULL, 2016, 'Français', 'Mémoire', '330 GNA', 'Bibliothèque principale — Mémoires', 'La gouvernance environnementale stimule-t-elle la croissance économique en Afrique subsaharienne? Pour répondre à cette question,cette étude revisite les déterminants de la croissance économique dans l''espace CEDEAO.Ainsi,une estimation économétrique d''un modèle Cobb-Douglas est effectué sur la période 2000-2011.', 'economie economie developpement gouvernance environnementale croissance economique espace cedeao', '#8A5A00', 'memoire', 54, '2016-09-30 09:10:18', 'Non précisée', 'Master'),
(222, 'Profil de carrière,genre et motivation au travail chez le personnel de Fraternité Matin', NULL, 'Adjoumani Ali KOUASSI', NULL, 2016, 'Français', 'Mémoire', '658 KOU', 'Bibliothèque principale — Mémoires', 'L''objectif de cette étude est d''examiné l''effet du profil de carrière et du genre sur la motivation des travailleurs de la société Nouvelle de presse et d''Edition de Côte d''Ivoire (SNPECI),groupe fraternité matin.', 'profil carriere genre motivation', '#3D4F5C', 'memoire', 40, '2016-09-30 10:28:52', 'Non précisée', 'Master'),
(223, 'Profil de carrière,formation professionnelle continue et motivation au travail chez les employés de la BICICI', NULL, 'Jean-Fréjus Assohoun KASSI', NULL, 2016, 'Français', 'Non classé', '658 KAS', 'Bibliothèque principale — Mémoires', 'La présente étude a pour objectif d''examiner l''influence du profil de carrière et de la formation professionnelle continue sur la motivation au travail des employés de la BICICI.

Bibliogr.Annexes', 'profil carriere formation professionnelle continue motivation employes', '#6B2D5C', 'livre', 57, '2016-09-30 10:43:23', NULL, NULL),
(224, 'Motivation,sexe et absentéisme des agents de l''Assemblée Nationale de Côte d''Ivoire.', NULL, 'Salym DOUMBIA', NULL, 2016, 'Français', 'Mémoire', '658 DOU', 'Bibliothèque principale — Mémoires', 'Cette étude entend contribuer à l''acquisation des connaissances sur l''absentéisme en milieu professionnel notamment celui des agents de l''Assemblée Nationale de Côte d''Ivoire.', 'motivation sexe absenteisme agents assemblee nationale', '#101B33', 'memoire', 39, '2016-09-30 11:00:16', 'Non précisée', 'Master'),
(225, 'Introduction à la science politique : Subdivisions-déclinaisons thématiques-épistémologie', '978-2-343-05228-1', 'Botiagne Marc ESSIS, Stephan STETTER', 'L''Harmattan', 2015, 'Français', 'Sciences sociales', '320 ESS', 'Bibliothèque principale — Sciences Politiques', 'En tant que discipline académique,la science politique se subdivise en trois sous disciplines classiques que sont la pensée politique,la politique comparée et les relations internationales.A côté de celà,elle a vu naître quelques subdivisions relevant de l''interdisciplinarité telles que la géopolitique,l''économie politique,la sociologie politique,l''anthropologie politique,la psycologie politique ou encore la communication politique.

Réf.bibliogr.', 'sciences politiques communisme relations internationales liberalisme philosophie politique', '#1F4E79', 'livre', 207, '2016-10-17 08:53:44', NULL, NULL),
(226, 'Projet de nouvelle constitution (30 octobre 2016)', NULL, 'Anonyme', NULL, 2016, 'Français', 'Sciences sociales', '342 PRO', 'Bibliothèque principale — Sciences Politiques', NULL, 'projet constitution cote ivoire', '#7A2E2E', 'livre', 48, '2016-11-05 11:11:27', NULL, NULL),
(227, 'Analyse critique des critères de décision d''octroi de crédit bancaire aux petites et myennes entreprises : Cas de la commercial bank Tchad de Doba', NULL, 'Cirus DJELAR', NULL, 2014, 'Français', 'Mémoire', '657 DJE', 'Bibliothèque principale — Mémoires', 'Aujourd''hui,les petites et moyennes entreprises contribuent d manière importante dans le développement économique des pays.Plusieurs d''entre elles voient leurs activités disparaître ou encore être freinées dans leur développement.', 'comptabilite controle audit credit bancaire pme commercial bank tchad doba', '#2E5E4E', 'memoire', 49, '2016-12-20 10:23:37', 'Non précisée', 'Master'),
(228, 'Mesure de la volatilité des deux principaux indices de la bourse régionale des valeurs mobilières (BRVM)', NULL, 'Brou Miciasso parfait ACKA', NULL, 2016, 'Français', 'Mémoire', '658 ACK', 'Bibliothèque principale — Mémoires', 'Objectif (l'')de cette étude est de mesurer la volatilité des indices BRVM 10 et BRVMC afin de pouvoir prendre les décisions dachat et de vente des actifs su la BRVM.', 'brvm brvmc indice volatilite finance', '#5B3A7A', 'memoire', 66, '2016-12-20 10:40:10', 'Non précisée', 'Master'),
(229, 'Déterminants de la volatilité des cours boursiers : Cas du marché des actions de la bourse regionale des valeurs mobilières (BRVM)', NULL, 'Djakaridja Coulibaly Tieba KACOUNI', NULL, 2016, 'Français', 'Mémoire', '658 KAC', 'Bibliothèque principale — Mémoires', 'L''objectif de cette étude est d''identifier les déterminants et d''analyser la relation déterminants-volatilité sur le rendement des actions.L''enjeu est de cerner les facteurs influençant la variable d''intérêt qui est le taux de croissance de la BRVM composite en utilisant des données annuelles sur la période 1999-2015.Il s''agit notamment des facteurs endogènes,exogènes (annonces macroéconomiques) dans le cadre des pays de L''UEMOA.', 'finance volatilite cours boursiers brvm', '#8A5A00', 'memoire', 51, '2016-12-20 10:58:57', 'Non précisée', 'Master'),
(230, 'Qualité de service,niveau de salaire et satisfaction des clients à l''égard de la SGBCI', NULL, 'Etchere Jean Yves ASSAMOI', NULL, 2015, 'Français', 'Mémoire', '658 ASS', 'Bibliothèque principale — Mémoires', 'La présente étude vise à identifier les déterminants de la satisfaction des clients à l''égard de la SGBCI.', 'sgbci salaire satisfaction clients', '#3D4F5C', 'memoire', 56, '2016-12-20 11:30:39', 'Non précisée', 'Master'),
(231, 'Lutte (la) pour la prévention et la reduction de l''apatridie en Côte d''Ivoire', NULL, 'Gban-Netty Andréa GUE', NULL, 2016, 'Français', 'Mémoire', '340 GUE', 'Bibliothèque principale — Mémoires', NULL, 'droit apatridie cote ivoire', '#6B2D5C', 'memoire', 95, '2016-12-20 11:50:19', 'Non précisée', 'Master'),
(232, 'Analyse et modelisation previsionnelle du trafic portuaire : Cas du port autonome d''Abidjan', NULL, 'Cheick Mohamed TOURE', NULL, 2015, 'Français', 'Mémoire', '658 TOU', 'Bibliothèque principale — Mémoires', 'Le port autonome d''Abidjan concentre près de 90% des échanges de la Côte d''Ivoire,et occupe une place importante dans l''économie sous régionale.Un tel niveau de performance n''est certainement pas dû au hasard.En effet,il reflète la bonne santé économique du pays.', 'trafic portuaire port autonome abidjan finance', '#101B33', 'memoire', 72, '2016-12-20 12:06:44', 'Non précisée', 'Master'),
(233, 'Gouvernance et performance financière des banques en Côte d''Ivoire', NULL, 'Chayé Marie Ange Danielle MONNEY', NULL, NULL, 'Français', 'Mémoire', '658 MON', 'Bibliothèque principale — Mémoires', 'La gouvernance bancaire suppose une connaissance des managers des banques commerciales ivoiriennes,des mécanismes de leur contrôle et de motivation/rémunération.', 'gouvernance performance finance banques cote ivoire', '#1F4E79', 'memoire', 64, '2016-12-20 12:54:03', 'Non précisée', 'Master');
INSERT INTO _xl_notices (pmb_id, titre, isbn, auteur, editeur, annee, langue, categorie, cote, localisation, resume, mots_cles, couleur, type_document, nb_pages, date_ajout, filiere, cycle) VALUES
(234, 'Influence de la profitabilité sur la structure financière d''une PME : Cas de SICOTRAP', NULL, 'Bly Jean Marc MONSE', NULL, 2016, 'Français', 'Mémoire', '658 MON', 'Bibliothèque principale — Mémoires', 'La présnte recherche tente de valider empiriquement le cadre des travaux d''analyse le plus approprié pour appréhender l''influence de la profitabilité sur la structure financière de l''entreprise SICOTRAP.', 'profitabilite structure financiere pme sicotrap', '#7A2E2E', 'memoire', 33, '2017-01-11 13:27:59', 'Non précisée', 'Master'),
(235, 'Salaire,carrière et motivation au travail des employés du District Autonome d''Abidjan', NULL, 'Kohol Jean-Jacques MONSE', NULL, 2016, 'Français', 'Mémoire', '658 MON', 'Bibliothèque principale — Mémoires', NULL, 'salaire carriere motivation district autonome abidjan', '#2E5E4E', 'memoire', 69, '2017-03-28 09:11:58', 'Non précisée', 'Master'),
(236, 'Genre,performance et mobilité des agents du ministère de la culture et de la Francophonie', NULL, 'Inez Claude Stéphanie DIE', NULL, NULL, 'Français', 'Mémoire', '658 DIE', 'Bibliothèque principale — Mémoires', 'La présente étude a pour objet d''évaluer l''influence du genre et de la performance sur la mobilité des travailleurs du ministère de la culture et de la Francophonie.', 'genre performance mobilite agents ministere culture francophonie', '#5B3A7A', 'memoire', 62, '2017-03-28 09:51:46', 'Non précisée', 'Master'),
(237, 'Influence de la charge de travail et de la perceptiondu style managerial sur l''absenteisme au travail chez les employés de Sara Petroleum', NULL, 'Okoma victoire TCHIMOU', NULL, 2016, 'Français', 'Mémoire', '658 TCH', 'Bibliothèque principale — Mémoires', 'Cette étude vise à examiner l''influence de la charge de travail et de la perception du style managérial sur l''absentéisme au travail chez les employés de SARA PETROLEUM.', 'charge travail absenteisme sara petroleum', '#8A5A00', 'memoire', 85, '2017-03-28 10:09:19', 'Non précisée', 'Master'),
(238, 'Impact de la gestion du risque de crédit sur la performance des microfinances en Côte d''Ivoire', NULL, 'Jean Dominique EBA', NULL, 2013, 'Français', 'Mémoire', '658 EBA', 'Bibliothèque principale — Mémoires', 'La crise financière internationale mondiale des années 80 a conduit à limiter l''action des bailleurs de fonds vis à vis des pays en voie de développement,combinés à la corruption généralisée des gouvernants.Pour juguler la croissance de la pauvreté due aux facteurs cités plus haut.Les Etats sont soumis au programme d''ajustement structurel (PAS).Afin de répondre à la disparition des banques publiques dans le financement de l''économie,une alternative venant du Bangladesh s''est imposée comme alternative de financement de des PME e aux pauvres.C''est la microfinance.', 'gestion risque credit microfinances cote ivoire', '#3D4F5C', 'memoire', 78, '2017-03-28 10:26:20', 'Non précisée', 'Master'),
(239, 'Analyse de l''impact de la gestion des impayés des primes sur la performance financière des compagnies d''assurance non vie en Côte d''Ivoire', NULL, 'Mouchia Juliana Marie Emilie AGNY-BIE', NULL, 2016, 'Français', 'Mémoire', '658 AGN', 'Bibliothèque principale — Mémoires', 'L''assurance se définit comme étant la garantie accordée par l''assureur à un assuré,de l''indemniser en cas d''éventuels dommages moyennant le paiement d''une prime ou une cotisation.', 'assurance impayes performance financiere', '#6B2D5C', 'memoire', 75, '2017-03-28 10:49:30', 'Non précisée', 'Master'),
(240, 'Analyse des causes des impayés des primes dans les compagnies d''assurance non vies en Côte d''Ivoire', NULL, 'Monson Nadège Judith ALLOH', NULL, 2015, 'Français', 'Mémoire', '658 ALL', 'Bibliothèque principale — Mémoires', 'Les compagnies d''assurances sont confrontées à un véritable problème d''impayés de primes.L''objectif général de notre étude est d''identifier les facteurs favorisant les impayés de primes en vue de proposer des solutions pour un recouvrement efficace.', 'assurance impayes primes assurance non vie cote ivoire', '#101B33', 'memoire', 72, '2017-03-28 11:00:58', 'Non précisée', 'Master'),
(241, 'Analyse du système de recouvrement des impayés au sein d''une institution de microfinance en Côte d''Ivoire : Cas de l''UNACOOPEC-CI', NULL, 'Gouhanin Charles-Hermann ALLUI', NULL, 2016, 'Français', 'Mémoire', '657 ALL', 'Bibliothèque principale — Mémoires', 'La microfinance est l''octroi de services financiers,à des personnes exclues du système bancaire classique en raison de leur profil socio-économique.L''objectif général de notre étude est d''analyser la gestion des impayés à l''UNACOOPEC-CI et de faire des recommandations.', 'recouvrement microfinance unacoopec ci', '#1F4E79', 'memoire', 92, '2017-03-29 10:08:28', 'Non précisée', 'Master'),
(242, 'Le rôle de la comptabilité analytique dans la gestion stratégique et opérationnelle de la compagnie ivoirienne d''électricité (CIE)', NULL, 'Ekué Amoua Karelle M. ANZOUAN', NULL, 2015, 'Français', 'Mémoire', '657 ANZ', 'Bibliothèque principale — Mémoires', 'La comptabilité analytique est un système d''analyse et de traitement autonome des données permettant de calculer les coûts et le résultat analytique afin de fournir des informations utiles à la gestion de l''entreprise.L''objectif général de notre étude est d''analyser l''apport de la comptabilité analytique dans la gestion stratégique et opérationnelle de la CIE.', 'comptabilite analytique cie', '#7A2E2E', 'memoire', 90, '2017-03-29 10:23:57', 'Non précisée', 'Master'),
(243, 'Actifs biologiques,traitement comptable et approche d''audit : Cas des sociétés héveicoles', NULL, 'Gnamiendemy Eunice N''guessan', NULL, 2016, 'Français', 'Mémoire', '657 NGU', 'Bibliothèque principale — Mémoires', 'La présence de plusieurs référentiels comptables rend difficile la comparabilité de l''information financière au niveau mondial.Vu cette difficulté,l''harmonisation comptable a été institué dans le but de permettre une meilleur comparabilité de l''information financière à l''échelle internationale.', 'comptabilite actifs biologiques traitement comptable audit societes heveicoles', '#2E5E4E', 'memoire', 86, '2017-03-29 10:38:54', 'Non précisée', 'Master'),
(244, 'Lutte contre la prolifération illicite des armes légères et de petit calibre (ALPC) et environnement sécuritaire en Côte d''Ivoire : Cas du programme ALPC/PNUD/JAPON (2012-2015) à Guiglo,issia et yamoussoukro.', NULL, 'Mohamed El Mehdi AGRHISSA', NULL, 2016, 'Français', 'Mémoire', '300 AGR', 'Bibliothèque principale — Mémoires', NULL, 'alpc pnud armes legeres petit calibre cote ivoire', '#5B3A7A', 'memoire', 102, '2017-03-29 17:45:39', 'Non précisée', 'Master'),
(245, 'Féminisation des comités de gestion et pérennisation des pompes hydraulique en milieu rural ivoirien : Les cas des comités de Dempleu-yaokro;Kabidô;d''Agoua et de N''gribo', NULL, 'Djanin Raphael GNANBE', NULL, 2016, 'Français', 'Mémoire', '300 GNA', 'Bibliothèque principale — Mémoires', NULL, 'sciences sociales pompes hydrauliques etudes developpement', '#8A5A00', 'memoire', 105, '2017-03-29 17:55:11', 'Non précisée', 'Master'),
(246, 'Consommation (la) d''énergie renouvellable et croissance économique en Afrique de l''Ouest', NULL, 'Ninanh Sophia OUATTARA', NULL, 2016, 'Français', 'Mémoire', '330 OUA', 'Bibliothèque principale — Mémoires', 'L''objectif de cette étude est d''analyser la relation de causalité à long terme et à court terme entre la consommation d''énergie renouvelable et la croissance économique dans échantillon de six pays de l''Afrique de l''Ouest pour la période 1990-2010.', 'energie renouvelable croissance economique afrique ouest', '#3D4F5C', 'memoire', 73, '2017-03-29 18:39:42', 'Non précisée', 'Master'),
(247, 'Croissance économique et dégradation de l''environnement dans la zone UEMOA', NULL, 'Affouchata TIOTE', NULL, 2016, 'Français', 'Mémoire', '330 TIO', 'Bibliothèque principale — Mémoires', 'La croissance durable,y compris l''amélioration du bien-être social de la population doit être l''objectif principal de tous les gouvernements.', 'croissance economique environnement zone uemoa economie developpement', '#6B2D5C', 'memoire', 70, '2017-03-30 08:45:33', 'Non précisée', 'Master'),
(248, 'Mesures (les) incitatives à l''investissement : Le cas de l''agrement en Côte d''Ivoire', NULL, 'Assétou OUATTARA', NULL, 2013, 'Français', 'Mémoire', '340 OUA', 'Bibliothèque principale — Mémoires', NULL, 'droit investissement agrement cote ivoire', '#101B33', 'memoire', 98, '2017-03-30 08:59:22', 'Non précisée', 'Master'),
(249, 'Lexique des termes juridiques', '978-2-247-16075-4', 'Serges GUINCHARD, Thierry DEBARD', 'Dalloz', 2016, 'Français', 'Sciences sociales', '340.03 GUI', 'Bibliothèque principale — Droit', 'Le lexique des termes juridiques s''est imposé comme outil de référence pour tous les étudiants en droit.Véritable instrument d''information,il permet en outre à tout un chacun de connaître et de comprendre les mécanismes juridiques et l''organisation de la justice afin de mieux faire valoir ses droits,donnant ainsi un contenu concret à l''adage "nul n''est censé ignorer la loi"', 'lexiques termes juriques droit', '#1F4E79', 'livre', 1163, '2017-03-31 11:42:54', NULL, NULL),
(250, 'OHADA : Code bleu', '979-1-09-393101-2', 'Dieudonné PIIH, Joseph KAMGA, Epse Njoh Doris NGAMENI, Mayoue Désiré Basile FILS, Jean Michel BIUMLA MBOCK, Marcel SEREKOISSE-SAMBA', 'JURIAFRICA', 2016, 'Français', 'Sciences sociales', '346.11 PII', 'Bibliothèque principale — Droit', 'Le code bleu édité par JURIAFRICA comprend le traité OHADA,l''ensemble des actes uniformes et les règlements de procédure et d''arbitrage de la CCJA enrichis d''annotation de jurisprudence.

CD ROM', 'traite actes uniformes reglement procedure arbitrage jurisprudence annotee', '#7A2E2E', 'livre', 1182, '2017-03-31 12:19:52', NULL, NULL),
(251, 'Procédures (les) simplifiées de recouvrement en droit OHADA : grandes (les) orientations de la jurisprudence', NULL, 'Jérémie WAMBO, Roger MASAMBA', 'JERBERAS', 2015, 'Français', 'Sciences sociales', '346.11 WAM', 'Bibliothèque principale — Droit', 'Le volume du contentieux en matière de recouvrement de créances,aussi bien devant les juridictions internes des États membres de l''OHADA qu''à la cour commune de justice et d''arbitrage témoigne de la préférence qu''expriment les praticiens pour les procédures simplifiées de recouvrement instituées par l''OHADA,en l’occurrence l''injonction de payer,ne s''explique autrement que par le carctère rapide de ces procédures qui permettent aux créanciers de rentrer dans leurs droits dans un délai raisonnable.

Annexes', 'procedures simplifiees recouvrement droit ohada', '#2E5E4E', 'livre', 267, '2017-03-31 12:58:47', NULL, NULL),
(252, 'Comptabilité nationale', '978-2-7178-4712-3', 'Edith ARCHAMBAULT', 'Economica', 2003, 'Français', 'Sciences appliquées', '378.68 ARC', 'Bibliothèque principale — Comptabilité', 'Ce manuel d''initiation à la comptabilité nationale est destiné principalement aux étudiants de premier cycle en sciences économiques et gestion ou en administration économique et sociale.L''ouvrage a pour objectif de permettre la lecture,l’interprétation et éventuellement la critique des comptes nationaux et concerne donc tous ceux qui ont à utiliser avec discernement l''information économique.

Bibliogr.Index.', 'comptabilite nationale comptes operations', '#5B3A7A', 'livre', 253, '2017-03-31 13:22:38', NULL, NULL),
(253, 'Comptabilité OHADA : Tome II .Systèmes comptables,travaux de fin d''exercice,opérations spécifiques', '978-2-8111-0870-0', 'Marcel DOBILL', 'Karthala', 2013, 'Français', 'Sciences appliquées', '657 DOB', 'Bibliothèque principale — Comptabilité', 'Ce deuxième tome vise à transmettre les compétences nécessaires pour utiliser les méthodes comptables et les outils de gestion,déterminer le résultat de l''exercice,contrôler efficacement le travail comptable réalisé et enfin clôturer les comptes,à savoir traduire les différents éléments dans les comptes en suivant les règles existant dans l''espace OHADA

Application avec solutions.exercices

Bibliogr.', 'comptabilite systemes comptables logiciels comptabilite etats financiers bilan', '#8A5A00', 'livre', 214, '2017-03-31 13:48:01', NULL, NULL),
(254, 'Comptabilité OHADA : Tome I :Comptabilité générale', '978-2-8111-0868-7', 'Marcel DOBILL', 'Paris:Karthala', 2013, 'Français', 'Sciences appliquées', '657 DOB', 'Bibliothèque principale — Comptabilité', 'Conçu et réalisé à l''intention des élèves,des étudiants en comptabilité et des professionnels,ce manuel présente l''environnement comptable OHADA( Organisation pour l''harmonisation en Afrique du droit des affaires)

Application avec solutions.exercices

Bibliogr.', 'comptabilite generale emballages comptabilite gestion credit bail', '#3D4F5C', 'livre', 423, '2017-03-31 14:04:05', NULL, NULL),
(255, 'Comptabilité OHADA : tome III:comptabilité des sociétés', NULL, 'Marcel DOBILL', 'Paris:Karthala', 2013, 'Français', 'Sciences appliquées', '657 DOB', 'Bibliothèque principale — Comptabilité', 'Dans ce troisième et dernier volet de la comptabilité OHADA,Marcel Dobill traite un certain nombre d''évènements de la vie des sociétés commerciales,tels que la constitution(type de société et statuts),l''impôt sur les sociétés,les opérations avec les associés,la modification du capital,l''évaluation et la fusion,la consolidation et la combinaison,la dissolution-liquidation.

Application avec solutions.exercices

Bibliogr.', 'comptabilite comptabilite societes', '#6B2D5C', 'livre', 362, '2017-03-31 14:21:38', NULL, NULL),
(256, 'Comptabilité générale', NULL, 'Diakariya DOUMBIA', 'Abidjan:NEI', 2015, 'Français', 'Sciences appliquées', '378.68 DOU', 'Bibliothèque principale — Comptabilité', 'Corrigé des exercices', 'comptabilite generale', '#101B33', 'livre', 230, '2017-03-31 14:34:24', NULL, NULL),
(257, 'Comptabilité générale : Cours et sujets d''examens', '978-2-84487-277-7', 'Diakariya DOUMBIA', 'Abidjan:NEI', 2015, 'Français', 'Sciences appliquées', '657 DOU', 'Bibliothèque principale — Comptabilité', 'Cet ouvrage permet aux utilisateurs de mieux maîtriser la pratique comptable grâce aux nombreux exercices,études de cas et sujets d''examens proposés.

Exercices

Annexes', 'comptabilite generale comptes bilan', '#1F4E79', 'livre', 520, '2017-03-31 14:49:44', NULL, NULL),
(258, 'Système comptable OHADA : De la comptabilité générale à la technique comptable approfondie', NULL, 'Joël MABUDU', NULL, 2005, 'Français', 'Sciences appliquées', '657.4 MAB', 'Bibliothèque principale — Comptabilité', 'Cet ouvrage offre un panorama complet et actualisé des connaissances indispensables à la pratique de la comptabilité financière des entreprises.

Synthèse-cas pratiques corrigés', 'systeme comptable ohada normes comptables internationales amortissements', '#7A2E2E', 'livre', 667, '2017-03-31 17:09:34', NULL, NULL),
(259, 'Droit administratif général : Tome 1:organisation (L'') administrative', '979-1-09-278506-7', 'René DEGNI-SEGUI', 'Omniprésence', 2013, 'Français', 'Sciences sociales', '342.06 DEG', 'Bibliothèque principale — Droit administratif', 'Le droit est, en général,appréhendé comme l''ensemble des règles qui régissent les rapports humains dans une société donnée;il en va ainsi des rapports entre commerçants et clients,entre employeurs et salariés,entre propriétaires et locataires,entre administrations et administrés...

Index alphabétique', 'droit administratif general administration decentralisation primature', '#2E5E4E', 'livre', 331, '2017-03-31 18:17:44', NULL, NULL),
(260, 'Audit et revision des comptes : Aspects internationaux et espace OHADA', '978-9991919-365-3-6', 'Evariste AHOUANGANSI', 'MondExpert', 2010, 'Français', 'Sciences appliquées', '657.45 AHO', 'Bibliothèque principale — Comptabilité', 'Le présent ouvrage est un livre de cours qui contient 170 cas pratiques corrigés et qui se propose de définir les fondements de l''audit;l''organisation et la pratique de l''audit,le contrôle interne et externe les NEPs,les DDLs,le code de la deontologie.

Cours-cas pratiques corrigés

Plan comptable bancaire UEMOA.Bibliogr.', 'audit comptes espace ohada controle interne', '#5B3A7A', 'livre', 923, '2017-03-31 18:40:28', NULL, NULL),
(261, 'Ohada : Traité et actes uniformes commentés et annotés', '978-2-913556-14-0', 'Anonyme', 'Juriscope', 2016, 'Français', 'Sciences sociales', '346.11 OHA', 'Bibliothèque principale — Droit', 'Le droit Ohada ambitieux:droit uniforme,commun à dix-sept Etats parties,il vise à offrir aux acteurs économiques locaux et aux investisseurs étrangers un cadre juridique moderne et stable pour favoriser les investissements et le développement économique de ces pays d''Afrique sub-saharienne.', 'droit actes uniformes', '#8A5A00', 'livre', 1440, '2017-04-11 09:48:32', NULL, NULL),
(262, 'Algèbre et géométrie 2è année', '978-2-10-007025-1', 'François LIRET, Dominique MARTINAIS', 'Dunod', 2002, 'Français', 'Mathématique', '512 LIR', 'Bibliothèque principale — Mathématiques', 'Dans ce volume d''algèbre et de géométrie pour la deuxième année de licence,on explique les conditions de diagonalisation ou de trigonalisation des endomorphismes et la résolution de systèmes différentiels linéaires.

Index', 'algebre geometrie', '#3D4F5C', 'livre', 331, '2017-04-25 15:47:58', NULL, NULL),
(263, 'Efficacité (l'') des pactes d''actionaires en droit OHADA', NULL, 'Ahou Alexandre Audrey BROU', NULL, 2016, 'Français', 'Mémoire', '340 BRO', 'Bibliothèque principale — Mémoires', NULL, 'droit ohada pactes actionnaires', '#6B2D5C', 'memoire', 82, '2017-06-02 10:25:57', 'Non précisée', 'Master'),
(264, 'Performance des agents,correspondance des services proposés et satisfaction des abonnés à l''égard du service client d''orange Côte d''Ivoire', NULL, 'epse Angora Ange LOUANE', NULL, 2013, 'Français', 'Mémoire', '658 LOU', 'Bibliothèque principale — Mémoires', 'La présente étude a pour objectif de déterminer l''influence de la performance des agents du service client et du niveau de correspondance des services proposés par rapport aux attentes des clients sur la satisfaction de ces derniers.', 'marketing performance agents service client cote ivoire', '#101B33', 'memoire', 51, '2017-06-02 11:00:03', 'Non précisée', 'Master'),
(265, 'Gestion de la fille d''attente avec les nouveaux outils technologiques et satisfaction de la clientèle:cas de la CIE', NULL, 'Adjo Ketty Tetiane Laurencia ESSOH', NULL, 2016, 'Français', 'Mémoire', '658 ESS', 'Bibliothèque principale — Mémoires', 'La présente a pour objectif d''examiner l''influence de la gestion de la file d''attente avec les NTICS sur la satisfaction des clients de l''agence CIE de Yopougon Attié. pour ce faire,une enquête sociologique a été entreprise,au moyen d''un questionnaire validé lors d''une pré enquête,au près de 100 clients de la dite agence.', 'marketing gestion file attente ntic satisfaction cie', '#1F4E79', 'memoire', 60, '2017-06-02 11:17:03', 'Non précisée', 'Master'),
(266, 'Analyse de l''impact de la gestion du risque de change sur la performance financière bancaire/cas d''ECOBANK-CI', NULL, 'Djega Martine epse Beda LOBA', NULL, 2016, 'Français', 'Mémoire', '658 LOB', 'Bibliothèque principale — Mémoires', 'L''activité bancaire est parsemée de risques parmi lesquels le risque change.Le risque de change peut être défini comme étant le risque que l''évolution des taux de change futurs viennent réduire la marge prévisionnelle.Ainsi,notre objectif général est d''analyser l''impact de la gestion du risque de change sur la performance financière bancaire.', 'risque change performance financiere bancaire ecobank ci', '#7A2E2E', 'memoire', 81, '2017-06-02 11:40:57', 'Non précisée', 'Master'),
(267, 'Audit fiscal et performance financière:cas des PME ivoiriennes', NULL, 'Kpandotchin Jean Cyrille TRAORE', NULL, 2016, 'Français', 'Mémoire', '657 TRA', 'Bibliothèque principale — Mémoires', 'L''audit fiscal permet de réaliser le diagnostic des obligations fiscales de l''entreprise,de faire le point sur la stratégie fiscale de l''entreprise et proposer le cas échéant des solutions de nature à rendre la gestion fiscale plus performante en diminuant la charge fiscale.L''objectif de notre étude est de montrer l''impact de l''audit sur la performance des PME.', 'audit fiscal risque fiscal performance financiere', '#2E5E4E', 'memoire', 82, '2017-06-02 11:51:55', 'Non précisée', 'Master'),
(268, 'Rôle (le) du tableau de bord prospectif dans l''atteinte de la performance financière et sociale d''un cabinet d''expertise comptable: cas de la SECC', NULL, 'Anonyme', NULL, 2015, 'Français', 'Mémoire', '657 ROL', 'Bibliothèque principale — Mémoires', 'LE Contôle de gestion a connu une évolution rapide ces dernières années,notamment avec l''apparition du tableau prospectif de Kaplan et Norton en 2001.Ils proposent leur tableau de bord prospectif comme un outil clé dans l''effort de mise en oeuvre d''une nouvelle stratégie.L''objectif général de notre étude est de montrer que le tableau de bord prospectif est plus avantageux que le budget classique dans l''attente de la performance financière et sociale et montrer son application au sein de la SECC.', 'tableau bord prospectif budget performance financiere performance sociale', '#5B3A7A', 'memoire', 117, '2017-06-02 12:05:09', 'Non précisée', 'Master'),
(269, 'Analyse de la variabilité de la prime de risques des actions:une application au marché action de la BRVM', NULL, 'Nafi Nonné Déman SOLAMA', NULL, 2016, 'Français', 'Mémoire', '658 SOL', 'Bibliothèque principale — Mémoires', 'Cette recherche vise à montrer l''effet que pourrait avoir la variabilité de la prime de risque sur le rendement des actions.Elle s''attache ainsi à traiter une question de recherche en sciences de gestion,en mettant en lumière et en précisant l''importance de la maîtrise de cette notion.Ce qui permettra aux investisseurs de pouvoir faire des choix judicieux et cela en tout état de cause.La problématique retenue concerne l''impact qu''à la variation de la prime de risque sur le rendement des actions.', 'actions investissement prime risque rendement risque', '#8A5A00', 'memoire', 68, '2017-06-02 12:36:54', 'Non précisée', 'Master'),
(270, 'Analyse de l''effet de la gestion du risque de crédit sur la rentabilité bancaire en Côte d''Ivoire', NULL, 'Alexandra Akoua Félicité KOFFI', NULL, 2016, 'Français', 'Mémoire', '658 KOF', 'Bibliothèque principale — Mémoires', 'Dans notre étude,nous avons essayé de montrer via un modèle économétrique,l''impact de la gestion du risque de crédit sur la rentabilité des grandes banques en Côte d''Ivoire.', 'risque credit gestion rentabilite', '#3D4F5C', 'memoire', 70, '2017-06-02 12:44:39', 'Non précisée', 'Master'),
(271, 'Analyse comparative des déterminants de la rentabilité des banques domestiques et étrangères en Côte d''Ivoire', NULL, 'Amoin Bernadine N''DRI', NULL, 2016, 'Français', 'Mémoire', '658 NDR', 'Bibliothèque principale — Mémoires', 'L''objectif de ce travail est d''identifier les déterminants internes et externes de la rentabilité bancaire qui différencient les banques domestiques des banques étrangères en Côte d''Ivoire.', 'banques domestiques banques etrangeres cote ivoire', '#6B2D5C', 'memoire', 70, '2017-06-02 13:07:52', 'Non précisée', 'Master'),
(272, 'Droit des transports', '978-2-247-06441-0', 'Isabelle BON-GARCIN, Maurice BERNADET, Yves REINHARD', 'Paris:Dalloz', 2010, 'Français', 'Sciences sociales', '346.21 BON', 'Bibliothèque principale — Droit', 'Les transports ont depuis toujours joué un rôle essentiel dans le développement de nos sociétés.Portées par l’interaction entre nécessités économiques et progrès techniques,les activités de transport ont acquis progressivement un cadre juridique en perpétuelle évolution tant dans le domaine du droit public( organisation des marchés par les pouvoirs publics )que dans celui du droit privé( relations entre opérateurs de transports,et entre opérateurs et utilisateurs).

Index aphabétique', 'transports contrat transport droit concurrence', '#101B33', 'livre', 683, '2017-06-16 11:54:05', NULL, NULL),
(273, 'Droit (le) ivoirien des successions', '978-2-918466-46-8', 'Jacqueline A. LOHOUES-OBLE', 'CNDJ', 2016, 'Français', 'Sciences sociales', '346.05 LOH', 'Bibliothèque principale — Droit', 'Il est opportun que la gestion importante des successions soit réexaminée,trente quatre années après l''étude qui a porté sur le droit des successions en Côte d''Ivoire.

Index alphabétique', 'successions heritage droit ivoirien cote ivoire', '#1F4E79', 'livre', 527, '2017-06-16 12:34:50', NULL, NULL),
(274, 'Droit (le) droit foncier ivoirien', '978-2-918466-48-2', 'Boti Séraphin NENEBI, Jean-Paul COFFI, Lamarche Aline AKA, Gago Chelom NIHO', 'CNDJ', 2016, 'Français', 'Sciences sociales', '349 NEN', 'Bibliothèque principale — Droit', 'La terre a occupé et occupe encore aujourd''hui une place prépondérante dans la vie de l''ivoirien.La Côte d''Ivoire est encore essentiellement agricole et pour qui s''intéresse à l''aménagement du territoire,certaines solutions aux problèmes de développement passent les réponses aux questions que l''on pose à l''espace.Le foncier est un enjeu politique fort et une des données de la vie locale.

Bibliogr.Index alphabétique.', 'droit foncier propriete immatriculation titre foncier certificat foncier cession domaine public droit coutumier droit colonial', '#7A2E2E', 'livre', 379, '2017-06-16 13:08:35', NULL, NULL),
(275, 'Contrats (les) publics : Dans l''espace UEMOA', '978-2-918466-45-1', 'Loa Kouablé clarisse GUEU, Gilles J. GUGLIELMI', 'CNDJ', 2016, 'Français', 'Sciences sociales', '346.02 GUE', 'Bibliothèque principale — Droit', 'Les contrats publics ont acquis,au cours des trois dernières décennies une importance nationale et internationale dans le cadre de la gestion des deniers publics des Etas modernes.Tous les Etats dits développés ou sous-développés,voire émergents connaissent une pratique des contrats publics même si l''intensité peut être variable d''un Etat à un autre.', 'contrats contrat public contentieux contractuel espace uemoa', '#2E5E4E', 'livre', 443, '2017-06-16 13:31:46', NULL, NULL),
(276, 'Introduction historique au droit ivoirien', '978-2-918466-47-5', 'Séraphin NENE BI', 'CNDJ', 2016, 'Français', 'Non classé', '340 NEN', 'Bibliothèque principale — Droit', 'Bibliogr.Index alphabétique', 'droit ivoirien cote ivoire', '#5B3A7A', 'livre', 595, '2017-06-16 13:48:05', NULL, NULL),
(277, 'Liberté (la) syndicale en Côte d''Ivoire', NULL, 'Niamien René Ange Lewis BEUGRE', NULL, 2017, 'Français', 'Sciences sociales', '340 BEU', 'Bibliothèque principale — Mémoires', 'Bibliogr.Annexes', 'liberte syndical syndicat cote ivoire', '#8A5A00', 'livre', 137, '2017-06-23 11:02:38', NULL, NULL),
(278, 'Analyse des déterminants de l''octroi de crédit bancaire aux entreprises:cas de la SGBCI', NULL, 'Linda N''GUESSAN', NULL, 2017, 'Français', 'Sciences sociales', '330 NGU', 'Bibliothèque principale — Mémoires', 'L''octroi de crédits aux entreprises reste l''activité la plus traditionnelle des banques.Cette relation reste caractérisée par la prise de risque qui commence dès l''entrée en relation avec les entreprises et la formulation de besoins de financement.

Réf.bibliogr.Webogr.Annexes', 'banque risque credit intermediation financiere sgbci', '#3D4F5C', 'livre', 58, '2017-06-23 11:15:13', NULL, NULL),
(279, 'Contrôle (le) de gestion et la performance des PME à Abidjan', NULL, 'Aïcha KONE', NULL, 2016, 'Français', 'Sciences appliquées', '657 KON', 'Bibliothèque principale — Mémoires', 'Le contrôle de gestion est le processus par lequel les dirigeants s''assurent que les ressources sont obtenues et utilisées avec efficacité et efficience pour réaliser la stratégie globale de l''entreprise.L''objectif de notre étude est de montrer l''impact du contrôle de gestion sur la performance financière des PME ivoiriennes.

Bibliogr.Webogr.Annexes', 'controle gestion pme performance abidjan', '#6B2D5C', 'livre', 97, '2017-06-23 11:41:27', NULL, NULL),
(280, 'Audit (l'') interne dans les collectivités territoriales en Côte d''Ivoire: cas des communes d''Abidjan', NULL, 'N''guessan Paul N''GUESSAN', NULL, 2016, 'Français', 'Sciences appliquées', '657 NGU', 'Bibliothèque principale — Mémoires', 'L''objectif principal de notre étude est de montrer l''impact de l''audit interne sur les services proposés par les collectivités territoriales ivoiriennes.

Réf.bibliogr.Webogr.Annexes', 'audit interne collectivites territoriales controle interne', '#101B33', 'livre', 79, '2017-06-23 11:50:14', NULL, NULL),
(281, 'Contribution (la) du contrôle fiscal dans la gestion financière des PME', NULL, 'Yefarikiya KONE', NULL, 2016, 'Français', 'Sciences appliquées', '657 KON', 'Bibliothèque principale — Mémoires', 'Le contrôle fiscal se définit comme le pouvoir reconnu à l''administration fiscale de réparer les omissions,les insuffisances ou les erreurs d''imposition commises par les contribuables.Il est le corollaire logique et indispensable de tout système déclaratif.

Réf.bibliogr.Annexes', 'controle fiscal pme impots', '#1F4E79', 'livre', 83, '2017-06-23 11:59:57', NULL, NULL),
(282, 'Encyclopédie de sécurité et de santé au travail Vol.I', '978-92-220-9814-9', 'Mager Jeanne STELLMAN', 'Bureau international du travail (BIT)', 2000, 'Français', 'Encyclopédies', '503 STE', 'Bibliothèque principale — Encyclopédie', 'Présente des données exhaustives, à jour et fiables sur les principaux domaines liés à la sécurité et à la santé au travail. Élaboré en collaboration avec des experts de renommée internationale, ce document de référence des plus complets offre des réponses claires aux questions les plus fondamentales en matière de sécurité et de santé au travail.

Instruments et Approche', 'encyclopedie sante travail securite travail', '#7A2E2E', 'livre', 4838, '2017-08-10 12:15:50', NULL, NULL),
(283, 'Encyclopédie de sécurité et de santé au travail Vol.II', '978-92-220-9815-6', 'Mager Jeanne STELLMAN', 'Bureau international du travail (BIT)', 2000, 'Français', 'Encyclopédies', '503 STE', 'Bibliothèque principale — Encyclopédie', 'Présente des données exhaustives, à jour et fiables sur les principaux domaines liés à la sécurité et à la santé au travail. Élaboré en collaboration avec des experts de renommée internationale, ce document de référence des plus complets offre des réponses claires aux questions les plus fondamentales en matière de sécurité et de santé au travail.

Instruments et Approche', 'encyclopedie sante travail securite travail', '#2E5E4E', 'livre', 4838, '2017-08-11 09:31:55', NULL, NULL),
(284, 'Encyclopédie de sécurité et de santé au travail Vol.III', '978-92-220-9816-3', 'Mager Jeanne STELLMAN', 'Bureau international du travail (BIT)', 2000, 'Français', 'Encyclopédies', '503 STE', 'Bibliothèque principale — Encyclopédie', 'Présente des données exhaustives, à jour et fiables sur les principaux domaines liés à la sécurité et à la santé au travail. Élaboré en collaboration avec des experts de renommée internationale, ce document de référence des plus complets offre des réponses claires aux questions les plus fondamentales en matière de sécurité et de santé au travail.

Instruments et Approche', 'encyclopedie sante travail securite travail', '#5B3A7A', 'livre', 4838, '2017-08-11 09:48:08', NULL, NULL),
(285, 'Encyclopédie de sécurité et de santé au travail Vol.IV', '978-92-220-9817-0', 'Mager Jeanne STELLMAN', 'Bureau international du travail (BIT)', 2000, 'Français', 'Encyclopédies', '503 STE', 'Bibliothèque principale — Encyclopédie', 'Présente des données exhaustives, à jour et fiables sur les principaux domaines liés à la sécurité et à la santé au travail. Élaboré en collaboration avec des experts de renommée internationale, ce document de référence des plus complets offre des réponses claires aux questions les plus fondamentales en matière de sécurité et de santé au travail

Instruments et Approche

Index', 'encyclopedie sante travail securite travail', '#8A5A00', 'livre', 4838, '2017-08-11 10:02:15', NULL, NULL),
(286, 'Promouvoir les relations entre l''université et les intervenants du secteur de l''enseignement supérieur en Afrique : Synthèses de six études thématiques', '978-9988-589-56-5', 'ASSOCIATION DES UNIVERSITÉS AFRICAINES', 'AUA', 2014, 'Français', 'Sciences sociales', '371.3 ASS', 'Bibliothèque principale — Enseignement', 'Les universités sont reconnues comme des sources de création de connaissances,d''innovation et de progrès technologique dans la société.Pour atteindre ce but,les universités n''aménagent aucun effort à créer et renforcer des relations avec des partenaires externes à travers des cadres de partenariat grâce auxquels leurs produits et leurs compétences sont évalués et utilisés.

Annexes', 'universites enseignement superieur afrique', '#3D4F5C', 'livre', 95, '2017-08-16 11:43:29', NULL, NULL),
(287, 'Influence du niveau de sociabilité et du profil de carrière sur l''implication organisationnelle des agents de la société pour le développement minier de la Côte d''Ivoire', NULL, 'N''da Amany Blédja Marie-Laurianne YAO', NULL, 2016, 'Français', 'Mémoire', '658 YAO', 'Bibliothèque principale — Mémoires', 'L''actuel étude vise spécifiquement à mettre en lumière l''influence du niveau de sociabilité,d''une part,et du profil de carrière,sur l''implication organisationnelle chez les agents de la société pour le développement minier de la Côte d''Ivoire (SODEMI).', 'gestion ressources humaines sociabilite profil carriere', '#6B2D5C', 'memoire', 96, '2017-09-30 09:25:57', 'Non précisée', 'Master'),
(288, 'Etude des facteurs influençant le comportement d''achat des hommes a l''égard des produits cosmétiques corporels à yopougon', NULL, 'Konan Marie Mireille YOCOLI', NULL, 2016, 'Français', 'Mémoire', '658 YOC', 'Bibliothèque principale — Mémoires', 'La présente étude a pour objectif d''identifier les facteurs qui influencent le comportement d''achat des hommes à l''égard des produits cosmétiques à yopougon.', 'marketing comportement achat mix marketing', '#101B33', 'memoire', 43, '2017-09-30 09:36:45', 'Non précisée', 'Master'),
(289, 'Déterminants (les) de l''attractivité des investissements directs étrangers en Côte d''Ivoire', NULL, 'Aïssata BERETE', NULL, 2016, 'Français', 'Mémoire', '330 BER', 'Bibliothèque principale — Mémoires', 'Cette étude essaye de mener une réflexion sur la problématique d''attractivité des IDE en Côte d''Ivoire.Autrement dit,nous cherchons à comprendre les facteurs qui attirent les IDE dans ce pays afin de pouvoir prescrire des orientations des politiques économiques en vue de la rendre plus attractive.', 'economie attractivite investissements directs cote ivoire', '#1F4E79', 'memoire', 45, '2017-09-30 09:49:09', 'Non précisée', 'Master'),
(290, 'Influence de la perception des salaires et de la communication verticale sur la relation conflictuelle dirigeants/ employé de la société HUILUX', NULL, 'Antonio Miguel CAHUITA', NULL, 2017, 'Français', 'Mémoire', '658 CAH', 'Bibliothèque principale — Mémoires', 'Cette étude a pour objectif d''examiner l''influence de la perception des salaires et de la communication verticale sur les relations conflictuelles dirigeants/travailleurs.', 'gestion ressources humaines salaires communication verticale relation conflictuelle huilux', '#7A2E2E', 'memoire', 33, '2017-09-30 10:04:24', 'Non précisée', 'Master'),
(291, 'Attributions (les) du cpnseil constitutionnel dans le régime politique ivoirien', NULL, 'Gbogbou Philemon DJAH', NULL, 2017, 'Français', 'Mémoire', '340 DJA', 'Bibliothèque principale — Mémoires', NULL, 'droit conseil constitutionnel regime politique ivoirien', '#2E5E4E', 'memoire', 103, '2017-09-30 10:16:51', 'Non précisée', 'Master'),
(292, 'Impact (l'') du contrôle fiscal sur le rendement de l''impôt au titre des années 2012 à 2014 en Côte d''Ivoire', NULL, 'Akoua Benedicte BENDE', NULL, 2016, 'Français', 'Mémoire', '340 BEN', 'Bibliothèque principale — Mémoires', NULL, 'droit fiscalite controle fiscal impot rendement', '#5B3A7A', 'memoire', 80, '2017-09-30 10:27:59', 'Non précisée', 'Master'),
(293, 'Déterminants de l''épargne privée en Côte d''Ivoire', NULL, 'Saint Michel Landry GBONGBO', NULL, 2014, 'Français', 'Mémoire', '330 GBO', 'Bibliothèque principale — Mémoires', 'Ce document analyse les déterminants de l''épargne privée en Côte d''Ivoire de 1970 à 2009.L''étude a utilisé le modèle à correction d''erreur pour déterminer la relation entre l''épargne privée et les facteurs internes et externes.', 'economie epargne privee cote ivoire', '#8A5A00', 'memoire', 53, '2017-09-30 11:04:38', 'Non précisée', 'Master'),
(294, 'Analyse de l''effet du risque de liquidité sur la performance financière des banques en Côte d''Ivoire', NULL, 'Marie Noel Kouassi BENDJE', NULL, 2017, 'Français', 'Mémoire', '330 BEN', 'Bibliothèque principale — Mémoires', 'Dans notre étude,nous avons montré via un modèle économétrique,l''impact de la gestion du risque de liquidité sur la performance financière des grandes banques en Côte d''Ivoire.', 'economie risque liquidite performance financiere banques cote ivoire', '#3D4F5C', 'memoire', 60, '2017-09-30 11:14:12', 'Non précisée', 'Master'),
(295, 'Processus (le) du développement économique', '978-2-7081-3397-6', 'Douglass NORTH', 'Editions d''Organisation', 2005, 'Français', 'Sciences sociales', '337.2 NOR', 'Bibliothèque principale — Economie', 'Les économistes le savent bien,l''économie est une théorie du choix.Mais pour améliorer les perspectives de l''homme,il faut comprendre les sources de ses décisions.C''est une condition nécessaire pour la survie de l''humanité.

Bibliogr.Index', 'developpement economique processus changement economique', '#6B2D5C', 'livre', 237, '2017-10-13 11:14:45', NULL, NULL),
(296, 'Finance d''entreprise : Analyse financière-prévision financière', '978-2-84487-547-1', 'Nouaman Albert KOUAKOU', 'NEI CEDA', 2014, 'Français', 'Sciences appliquées', '658.22 KOU', 'Bibliothèque principale — Finance', 'La formation des étudiants est dorénavant orientée vers la prise en compte du référentiel comptable propre aux Etats membres de l''OHADA,mais aussi tournée vers la prise en compte des évolutions économiques et technologiques rapides qui modifient sans cesse les pratiques de la comptabilité,de la finance et de la gestion des entErprises tant au plan international que local.Cet ouvrage est conçu pour être adapté à ce nouveau contexte et aux nouvelles exigences de l''ère de l''information et de la communication auxquels nos entreprise sont confrontées dans leur fonctionnement quotidien.

Index', 'finance entreprise analyse financiere prevision financiere', '#101B33', 'livre', 591, '2017-10-26 11:23:47', NULL, NULL),
(297, 'Comptabilité de gestion et contrôle de gestion', '978-2-84487-525-9', 'Nouaman Albert KOUAKOU', 'NEI CEDA', 2012, 'Français', 'Sciences appliquées', '657.6 KOU', 'Bibliothèque principale — Comptabilité', 'L''objectif de ce manuel est d''une part,de vulgariser la nouvelle vision de la performance par les coûts à base d''activités,le coût cible et l''analyse de la valeur d''autre part,permettre aux praticiens du contrôle de gestion,d''adapter rapidement leurs connaissances en comptabilité de gestion,aux évolutions du management des organisations.

Index', 'comptabilite gestion controle gestion', '#1F4E79', 'livre', 452, '2017-10-26 11:42:54', NULL, NULL),
(298, 'Théories (les) économiques du développement', '978-2-7071-3648-0', 'Elsa ASSIDON', 'La découverte', 2002, 'Français', 'Sciences sociales', '330.1 ASS', 'Bibliothèque principale — Economie', 'L''économie est,pour sa majeur partie,une discipline nette et élégante;mais,pour une part,elle ne l''est pas.Il est généralement admis que l''économie du développement est née après la seconde guerre mondiale,bien que l''on puisse en trouver des fondements plus anciens dans la pensée économique.

Bibliogr.', 'economie generale theories economiques economie developpement', '#7A2E2E', 'livre', 108, '2018-01-11 09:06:07', NULL, NULL),
(299, 'Introduction à l''histoire économique mondiale', '978-2-7071-7783-4', 'C.Robert ALLEN, Christophe Jaquet, Christophe DAUDIN', 'La découverte', 2014, 'Français', 'Sciences sociales', '330.1 ALL', 'Bibliothèque principale — Economie', 'Pourquoi certains pays sont ils riches et d''autres pauvres? Dans cette introduction qui se veut un petit manuel d''histoire économique à l''échelle mondiale ,Robert C.Allen explore les interactions qui existent entre la géographie,la mondialisation, l''évolution technologique,la politique économique et les institutions pour montrer comment sont formées la richesse et la pauvreté des nations.

Index,Bibliogr.', 'economie mondiale histoire economique mondiale revolution industrielle', '#2E5E4E', 'livre', 161, '2018-01-11 09:38:52', NULL, NULL),
(300, 'Introduction à l''économie de la santé', '978-2-7061-2135-7', 'Valérie FARGEON, Pierre SAVIGNAT', 'Presses Universitaires de Grenoble', 2014, 'Français', 'Sciences sociales', '338.4 FAR', 'Bibliothèque principale — Economie', 'Besoin universel,la santé est une préoccupation majeure.Cet ouvrage analyse les systèmes de santé, de leurs spécificités économiques à la mutation des secteurs hospitaliers en passant par les débats actuels sur les dépenses de santé.

Bibliogr.', 'economie economie sante sante', '#5B3A7A', 'livre', 128, '2018-01-11 09:55:02', NULL, NULL),
(301, 'Sécurité (la) sociale', '978-2-13-073017-0', 'Julien DAMON, Benjamin FERRAS', 'Presses Universitaires de France', 2015, 'Français', 'Sciences sociales', '362 DAM', 'Bibliothèque principale — Etude de développement', 'La sécurité sociale se trouve au coeur de la vie quotidienne comme des grands équilibres économiques.La complexité de ses instruments et institutions déroute souvent jusqu''aux experts les plus aguerris.

Bibliogr.', 'securite sociale', '#8A5A00', 'livre', 126, '2018-01-11 10:32:38', NULL, NULL),
(302, 'Santé (la) publique', '978-2-13-063290-0', 'Aquilino MORELLE', 'Presses Universitaires de France', 2010, 'Français', 'Sciences sociales', '344.04 MOR', 'Bibliothèque principale — Etude de développement', 'La santé publique constitue d''abord un objectif politique, celui de préserver et d''élever le niveau de santé des populations.

Bibliogr.', 'sante publique', '#3D4F5C', 'livre', 127, '2018-01-11 11:15:08', NULL, NULL),
(303, 'Politique (la) sociale', '978-2-11-009305-9', 'Gilles NEZOSI, Christine FABRE', 'La documentation Française', 2016, 'Français', 'Sciences sociales', '361 NEZ', 'Bibliothèque principale — Etude de développement', 'La protection sociale est sans doute la politique publique la plus proche des citoyens qui en bénéficient d''un bout à l''autre de leur vie.

Annexes.', 'protection sociale securite sociale risque sante', '#6B2D5C', 'livre', 239, '2018-01-11 11:35:45', NULL, NULL),
(304, 'Politique (la) de santé en France', '978-2-13-073240-2', 'Bernard BONNICI', 'Presses Universitaires de France', 1993, 'Français', 'Sciences sociales', '361.61 BON', 'Bibliothèque principale — Etude de développement', 'A la fois politique,sociale et économique,la politique de santé constitue pour chacun un enjeu de premier ordre.Cet ouvrage expose comment une politique sociale ambitieuse doit faire cohabiter harmonieusement la dimension juridique qui exalte les droits et la protection des malades,avec la dimension économique fondée sur la contribution des groupes constituant le système de santé

Bibliogr.', 'sante politique sante', '#101B33', 'livre', 123, '2018-01-11 12:21:32', NULL, NULL),
(305, 'Victoires et déboires I : Histoire économique et sociale du monde du XVIè siècle à nos jours', '978-2-07-032976-2', 'Paul BAIROCH', 'Gallimard', 1997, 'Français', 'Sciences sociales', '330.1', 'Bibliothèque principale — Economie', 'Fruit de plus vingt ans de recherche et d''enseignement à l''université de Genève,cette histoire économique et sociale restitue,dans la diversité du temps et de l''espace,l''internationalisation du monde.Le tome premier traite des sociétés industrielles occidentales et de la révolution industrielle.

Bibliogr.', 'histoire economique histoire sociale revolution industrielle', '#1F4E79', 'livre', 662, '2018-01-15 09:20:58', NULL, NULL),
(306, 'Victoires et déboires II : Histoire économique et sociale du monde du XVIè siècle à nos jours', '978-2-07-032977-9', 'Paul BAIROCH', 'Gallimard', 1997, 'Français', 'Sciences sociales', '330.1 BAI', 'Bibliothèque principale — Economie', 'Fruit de plus vingt ans de recherche et d''enseignement à l''université de Genève,cette histoire économique et sociale restitue,dans la diversité du temps et de l''espace,l''internationalisation du monde.Le tome deuxième est consacré aux pays développés au XIXème siècle (1815-1914) et aux tiers-monde face aux pays industrialisés (1492-1943).

Bibliogr.', 'histoire economiques histoire sociale pays developpes xixeme siecle', '#7A2E2E', 'livre', 1015, '2018-01-15 09:47:41', NULL, NULL),
(307, 'Victoires et déboires III : Histoire économique et sociale du monde du XVIè siècle à nos jours', '978-2-07-032978-6', 'Paul BAIROCH', 'Gallimard', 1997, 'Français', 'Sciences sociales', '330.1 BAI', 'Bibliothèque principale — Economie', 'Fruit de plus vingt ans de recherche et d''enseignement à l''université de Genève,cette histoire économique et sociale restitue,dans la diversité du temps et de l''espace,l''internationalisation du monde.Le tome troisième traite du XX siècle chez les nantis et dans le Tiers -Monde.

Bibliogr.', 'histoire economique histoire sociale tiers monde', '#2E5E4E', 'livre', 1111, '2018-01-15 10:04:23', NULL, NULL),
(308, 'Développement (le) : Histoire d''une croyance occidentale', '978-2-7246-1279-0', 'Gilbert RIST', 'Presses de la fondation nationale des science politiques', 2013, 'Français', 'Sciences sociales', '361 RIS', 'Bibliothèque principale — Etude de développement', 'Remontant le cours de l''histoire,ce livre fait le point sur les théories et les stratégies qui,depuis la fin des années 1940,ont prétendu transformer le monde.

Bibliogr.Index', 'developpement croyance occidentale mondialisation', '#5B3A7A', 'livre', 511, '2018-01-15 10:38:37', NULL, NULL),
(309, 'Sécurité intérieure : Enjeux et perspectives', '978-2-343-12253-3', 'Franck DURAND', 'L''Harmattan', 2017, 'Français', 'Sciences sociales', '361.6 DUR', 'Bibliothèque principale — Etude de développement', 'Le présent ouvrage,rédigé par une équipe d''enseignants-chercheurs,nourrit l''ambition de mettre à la disposition de tout public,au de-delà du seul cercle universitaire,un socle de connaissances permettant d''alimenter une réflexion sereine et objective sur la sécurité intérieure,tant au niveau de ses enjeux que de ses perspectives.

Bibliogr.', 'securite interieure risques sociaux securite civile', '#8A5A00', 'livre', 175, '2018-01-15 11:26:47', NULL, NULL),
(310, 'Innovation (l'') sociale', '978-2-7492-3949-1', 'Juan-Luis KLEIN, Jean-Louis LAVILLE, Franck MOULAERT', 'Erès', 2014, 'Français', 'Sciences sociales', '301 KLE', 'Bibliothèque principale — Sociologie', 'Des politiques en faveur de l''innovation sociale se mettent en place à différents niveaux (local,régional,national,européen).Pour autant et malgré l''augmentation exponentielle des références dans la littérature internationale,peut-on s''accorder sur une vision de l''innovation sociale?

Bibliogr.', 'sociologie innovation sociale services sociaux', '#3D4F5C', 'livre', 246, '2018-01-15 11:49:51', NULL, NULL),
(311, 'Essentiel (l'') du droit de la sécurité sociale', '978-2-297-06424-8', 'Dominique GRANDGUILLOT', 'Gualino', 2017, 'Français', 'Sciences sociales', '344.02 GRA', 'Bibliothèque principale — Droit', 'L''essentiel du droit de la sécurité sociale est une synthèse rigoureuse,pratique et à jour de l''ensemble des connaissances que le lecteur doit avoir sur cette matière.

Bibliogr.', 'securite sociale assurance maladie protection sociale droit', '#6B2D5C', 'livre', 128, '2018-01-15 12:57:16', NULL, NULL),
(312, 'Droit de la protection sociale', '978-2-247-16996-2', 'Francis KESSLER', 'Paris:Dalloz', 2017, 'Français', 'Sciences sociales', '344.03 KES', 'Bibliothèque principale — Droit', 'Le droit de la protection sociale accompagne,dans ses diverses expressions,toutes les étapes de la vie d''une personne.Il est objet de nombreux débats politiques et de rudes controverses idéologiques.

Index.Bibliogr.', 'assistance sociale protection sociale aide sociale action sociale', '#101B33', 'livre', 916, '2018-01-15 13:57:13', NULL, NULL),
(313, 'Politiques sociales', '978-2-247-16252-9', 'Anonyme', 'Dalloz', 2016, 'Français', 'Sciences sociales', '361.61 POL', 'Bibliothèque principale — Etude de développement', 'Ce manuel présente un champ très large qui touche à la fois la santé,la protection sociale,le travail,l''emploi et la formation professionnelle,les politiques sociales répondent à des enjeux majeurs.

Bibiogr.', 'politiques sociales', '#1F4E79', 'livre', 1179, '2018-01-15 14:09:52', NULL, NULL),
(314, 'Mythes et paradoxes de l''histoire économique', '978-2-7071-4840-7', 'Paul BAIROCH, Anne SAINT-GIRONS, Jean-Charles ASSELAIN', 'Paris:La Découverte', 1999, 'Français', 'Sciences sociales', '330.1 BAI', 'Bibliothèque principale — Economie', 'Certains mythes économiques ont la vie dure.L''idée du XXè siècle comme paradis du libre-échange,ou celle d''une prospérité de l''occident bâtie sur le pillage des colonies confortent ainsi bien des enthousiasmes ou des indignations.Mais elles ont l''inconvénient majeur d''être totalement fausses.

Bibliogr.', 'histoire economique tiers monde colonialisme', '#7A2E2E', 'livre', 288, '2018-01-16 11:02:02', NULL, NULL),
(315, 'Economie politique de la protection sociale', '978-2-13-058861-0', 'Mireille ELBAUM', 'Presses Universitaires de France', 1993, 'Français', 'Sciences sociales', '361 ELB', 'Bibliothèque principale — Etude de développement', 'Ce manuel analyse les principaux problèmes économiques auxquels est confrontée la protection sociale en France:démographie-vieillissement,emploi,redistribution financement,régulation,évaluation.Rassemblant des éléments de connaissance souvent dispersés,il fournit sur chacun de ces points une synthèse mobilisant les enseignements de l''analyse économique,les comparaisons européennes et,pour la France, l''ensemble des données récentes.', 'protection sociale economie politique', '#2E5E4E', 'livre', 525, '2018-01-16 11:36:57', NULL, NULL),
(316, 'Economie (l'') sociale et solidaire : Pratiques,théories,débats', '978-2-7578-6201-8', 'Jean-Louis LAVILLE', 'Seuil', 2016, 'Français', 'Sciences sociales', '330 LAV', 'Bibliothèque principale — Economie', 'L''économie sociale et sociale est- elle une autre économie? Pour répondre à cette question controversée,ce livre propose une réflexion originale sur la démocratie et l''économie.

Bibliogr.Index', 'economie economie sociale economie solidaire', '#5B3A7A', 'livre', 461, '2018-01-16 11:55:45', NULL, NULL),
(317, 'Planning theory : From the political debate to the methodological reconstruction', '978-88-470-0695-9', 'Franco ARCHIBUGI', 'Springer', 2008, 'Anglais', 'Sciences sociales', '301 ARC', 'Bibliothèque principale — Sociologie', '«Dans ce livre, Archibugi critique la littérature actuelle sur la théorie de l''urbanisme et le débat actuel sur l''aménagement: son idée est que beaucoup d''auteurs utilisent une notion de planification trop ample et trop générique, avec pour conséquence que leur théorie est trop ample et générique; Au lieu d''une théorie de la planification (et de la planification), nous avons donc aujourd''hui une sorte de théorie de la planification ou de la planification, une sorte de méta-analyse ou de méta-débat qui ne nous mène nulle part. C''est, selon Archibugi, la raison principale des progrès limités que nous avons connus dans ce domaine et de la perte d''identité que nous - les planificateurs et les théoriciens de la planification - éprouvons fréquemment ... Pour trouver un remède à cette situation, Archibugi propose de revenir à l''idée de planification comme méthode de prise de décision rationnelle; une méthode qui est, dans une certaine mesure, commune à de nombreux domaines. Dans cette perspective ... la planification est essentiellement orientée vers l''optimisation. Dans la perspective volontariste ex ante adoptée, la planification ne peut être autre chose qu''un effort pour obtenir le meilleur résultat possible, dans des limites données, en fonction des objectifs poursuivis ... Dans cette perspective, les formes de planification participative, collaborative et coopérative ne sont pas un nouveau mode ou type de planification, mais plutôt des procédures pour une forme viable de planification conçue comme un bon processus de décision (pas vraiment de nouvelles procédures, et encore pertinent dans des situations particulières).

Bibliogr.', 'planification planification physique theorie methodologie politique amenagement territoire politique integree amenagement territoire planification physique general politique amenagement territoire planification spatiale', '#8A5A00', 'livre', 125, '2018-01-16 12:37:49', NULL, NULL),
(318, 'Problèmes économiques : Comprendre la finance', '0032-9300', 'Anonyme', 'La documentation Française', 2016, 'Français', 'Sciences appliquées', '330 PRO', 'Bibliothèque principale — Economie', 'La finance fait rêver les uns et fait peur aux autres.Elle ne laisse personne indifférent et a par ailleurs connu des mutations profondes.Ce dernier numéro hors -série de problèmes économiques fait le point sur les principales évolutions en matière de finance et propose une synthèse claire et pédagogique des grandes controverses et des défis de l''économie financière contemporaine.

Gloss.', 'finance economie financiere dette', '#3D4F5C', 'livre', 112, '2018-01-17 13:38:26', NULL, NULL),
(319, 'Problèmes économiques : Comprendre l''économie mondiale', '0032-9304', 'Anonyme', 'La documentation Française', 2014, 'Français', 'Sciences sociales', '330 PRO', 'Bibliothèque principale — Economie', 'Depuis plus de trente ans,l''économie mondiale est façonnée par une tendance de fond:la mondialisation,commerciale et financière.Ce numéro hors -série de problèmes économiques fait le point sur l''ensemble de ces évolutions et donnent les clefs pour comprendre les rouages complexes de l''économie mondiale', 'economie mondiale', '#6B2D5C', 'livre', 119, '2018-01-17 14:03:08', NULL, NULL),
(320, 'Problèmes économiques : Comprendre le capitalisme', '0032-9304', 'Anonyme', 'La documentation Française', 2014, 'Français', 'Sciences sociales', '330 PRO', 'Bibliothèque principale — Economie', 'Si les années 1990 et 2000 ont été celles du triomphe planétaire du capitalisme,la crise dans laquelle sont restées embourbées les économies avancées pendant plusieurs années montre qu''il ne fonctionne pas sans heurts.', 'capitalisme liberalisme', '#101B33', 'livre', 119, '2018-01-17 15:21:54', NULL, NULL),
(321, 'Problèmes économiques : Comprendre les politiques économiques', '0032-9304', 'Anonyme', 'La documentation Française', 2013, 'Français', 'Sciences sociales', '330 PRO', 'Bibliothèque principale — Economie', 'La crise a jeté un nouveau regard sur les politiques économiques.Elle a notamment remis en question le consensus d''inspiration libérale qui guidait l''action publique depuis une trentaine d''années.Une réorientation est-elle à l''oeuvre depuis 2008? Ce numéro hors-séries de problèmes économiques rappelle les fondements des politiques économiques et passe en revue les différents instruments et objectifs,en insistant sur les évolutions les plus récentes.', 'politiques economiques', '#1F4E79', 'livre', 126, '2018-01-17 15:44:55', NULL, NULL),
(325, 'Problèmes économiques : Comprendre les crises économiques', '0032-9304', 'Anonyme', 'La documentation Française', 2012, 'Français', 'Sciences sociales', '330 PRO', 'Bibliothèque principale — Economie', 'Surprenante par sa brutalité et son ampleur,la grande récession déclenchée par les subprimes invite à réfléchir aux mécanismes des crises économiques.Quels sont les différents types de crises? Sont-elles prévisibles?Peut-on les prévenir par des politiques économiques appropriées?', 'crises economiques', '#8A5A00', 'livre', 127, '2018-01-17 17:14:00', NULL, NULL),
(326, 'Problèmes économiques : Mondialisation et inégalités', '0032-9304', 'Anonyme', 'La documentation Française', 2016, 'Français', 'Sciences sociales', '330 PRO', 'Bibliothèque principale — Economie', NULL, 'economie mondialisation', '#3D4F5C', 'livre', 63, '2018-01-17 17:24:44', NULL, NULL),
(327, 'Problèmes économiques : Le nouveau rôle des banques centrales', NULL, 'Anonyme', 'La documentation Française', 2016, 'Français', 'Sciences sociales', '330 PRO', 'Bibliothèque principale — Economie', NULL, 'economie problemes economiques banques centrales', '#6B2D5C', 'livre', 63, '2018-01-17 17:30:57', NULL, NULL),
(328, 'Stata : Survival analysis and epidemiological tables', '978-1-597-18061-0', 'Anonyme', 'StataCorp', 2009, 'Anglais', 'Informatique', '005.3 STA', 'Bibliothèque principale — Informatique', 'Stata is available for a variety of opérating systems,including windowns,Mac OSX,and Unix

index', 'programmes statistics graphics data management survival analysis epidemiological tables', '#101B33', 'livre', 548, '2018-01-22 08:40:17', NULL, NULL),
(329, 'Stata : Mata matrix programming [M-0]-[M-3]', '978-1-597-18057-3', 'Anonyme', 'StataCorp', 2009, 'Anglais', 'Informatique', '005.3 STA', 'Bibliothèque principale — Informatique', 'Stata is available for a variety of opérating systems,including windowns,Mac OSX,and Unix', 'programmes statistics graphics data management mata matrix programming', '#1F4E79', 'livre', 251, '2018-01-22 08:59:12', NULL, NULL),
(330, 'Stata : Programming', '978-1-597-18060-3', 'Anonyme', 'StataCorp', 2009, 'Anglais', 'Informatique', '005.3 STA', 'Bibliothèque principale — Informatique', 'Stata is available for a variety of opérating systems,including windowns,Mac OSX,and Unix

Index', 'programmes statistics graphics data management programming', '#7A2E2E', 'livre', 482, '2018-01-22 09:10:04', NULL, NULL),
(331, 'Stata : Times series', '978-1-597-18063-4', 'Anonyme', 'StataCorp', 2009, 'Français', 'Informatique', '005.3 STA', 'Bibliothèque principale — Informatique', 'Stata is available for a variety of opérating systems,including windowns,Mac OSX,and Unix

Index', 'statistics graphics data management time series', '#2E5E4E', 'livre', 537, '2018-01-22 09:17:35', NULL, NULL),
(332, 'Stata : Quick reference and index', '978-1-597-18055-9', 'Anonyme', 'StataCorp', 2009, 'Anglais', 'Informatique', '005.3 STA', 'Bibliothèque principale — Informatique', 'Stata is available for a variety of opérating systems,including windowns,Mac OSX,and Unix

Index', 'programmes statistics graphics data management quick reference', '#5B3A7A', 'livre', 166, '2018-01-22 09:24:14', NULL, NULL),
(333, 'Stata : Mata matrix programming [M-4]-[M-6]', '978-1-597-18058-0', 'Anonyme', 'StataCorp', 2009, 'Anglais', 'Informatique', '005.3 STA', 'Bibliothèque principale — Informatique', 'Stata is available for a variety of opérating systems,including windowns,Mac OSX,and Unix

Index', 'programmes statistics graphics data management', '#8A5A00', 'livre', 914, '2018-01-22 09:32:52', NULL, NULL),
(334, 'Stata : Data management', '978-1-59718-050', 'Anonyme', 'StataCorp', 2009, 'Français', 'Informatique', '005.3 STA', 'Bibliothèque principale — Informatique', 'Stata is available for a variety of opérating systems,including windowns,Mac OSX,and Unix

Index', 'programmes statistics graphics data management data management', '#3D4F5C', 'livre', NULL, '2018-01-22 09:38:35', NULL, NULL),
(335, 'Stata : Reference A-H', '978-1-597-18067-2', 'Anonyme', 'StataCorp', 2009, 'Anglais', 'Informatique', '005.3 STA', 'Bibliothèque principale — Informatique', 'Stata is available for a variety of opérating systems,including windowns,Mac OSX,and Unix

Index', 'programmes statistics graphics data management', '#6B2D5C', 'livre', 706, '2018-01-22 09:48:16', NULL, NULL),
(336, 'Stata : Reference I-H', '978-1-597-18068-9', 'Anonyme', 'StataCorp', 2009, 'Anglais', 'Informatique', '005.3 STA', 'Bibliothèque principale — Informatique', 'Stata is available for a variety of opérating systems,including windowns,Mac OSX,and Unix

Index', 'programmes statistics graphics data management', '#101B33', 'livre', 1430, '2018-01-22 10:00:12', NULL, NULL);
INSERT INTO _xl_notices (pmb_id, titre, isbn, auteur, editeur, annee, langue, categorie, cote, localisation, resume, mots_cles, couleur, type_document, nb_pages, date_ajout, filiere, cycle) VALUES
(337, 'Stata : User''s guide', '978-1-597-18064-1', 'Anonyme', 'StataCorp', 2009, 'Anglais', 'Informatique', '005.3 STA', 'Bibliothèque principale — Informatique', 'Stata is available for a variety of opérating systems,including windowns,Mac OSX,and Unix

Index', 'programmes statistics graphics data management', '#1F4E79', 'livre', 396, '2018-01-22 10:06:00', NULL, NULL),
(338, 'Stata : Multivariate statistics', '978-1-597-18059-7', 'Anonyme', 'StataCorp', 2009, 'Anglais', 'Informatique', '005.3 STA', 'Bibliothèque principale — Informatique', 'Stata is available for a variety of opérating systems,including windowns,Mac OSX,and Unix

Index', 'programmes multivariate statistics', '#7A2E2E', 'livre', 687, '2018-01-22 10:10:39', NULL, NULL),
(339, 'Stata : Longitudinal data/ panel data', '978-1-597-18065-8', 'Anonyme', 'StataCorp', 2009, 'Anglais', 'Informatique', '005.3 STA', 'Bibliothèque principale — Informatique', 'Stata is available for a variety of opérating systems,including windowns,Mac OSX,and Unix

index', 'programmes longitudinal data panel data', '#2E5E4E', 'livre', 563, '2018-01-22 10:13:37', NULL, NULL),
(340, 'Stata : Multiple imputation', '978-1-597-18070-2', 'Anonyme', 'StataCorp', 2009, 'Anglais', 'Informatique', '005.3 STA', 'Bibliothèque principale — Informatique', 'Stata is available for a variety of opérating systems,including windowns,Mac OSX,and Unix

Index', 'programmes statistics graphics data management', '#5B3A7A', 'livre', 270, '2018-01-22 10:19:42', NULL, NULL),
(341, 'Stata : Survey data', '978-59718-062-7', 'Anonyme', 'StataCorp', 2009, 'Anglais', 'Informatique', '005.3 STA', 'Bibliothèque principale — Informatique', 'Stata is available for a variety of opérating systems,including windowns,Mac OSX,and Unix

index', 'programmes survey data', '#8A5A00', 'livre', 175, '2018-01-22 10:25:37', NULL, NULL),
(342, 'Stata : Getting started with stata for windowns', '978-1-597-18054-2', 'Anonyme', 'StataCorp', 2009, 'Anglais', 'Informatique', '005.3 STA', 'Bibliothèque principale — Informatique', 'Stata is available for a variety of opérating systems,including windowns,Mac OSX,and Unix

index', 'programmes statistics graphics data management', '#3D4F5C', 'livre', 148, '2018-01-22 10:29:51', NULL, NULL),
(343, 'Stata : Getting started with stata for Mac', '978-1-597-18052-8', 'Anonyme', 'StataCorp', 2009, 'Français', 'Informatique', '005.3 STA', 'Bibliothèque principale — Informatique', 'Stata is available for a variety of opérating systems,including windowns,Mac OSX,and Unix

index', 'programmes statistics graphics data management', '#6B2D5C', 'livre', 146, '2018-01-22 10:35:53', NULL, NULL),
(344, 'Stata : Getting started with stata for Unix', '978-1-597-18053-5', 'Anonyme', 'StataCorp', 2009, 'Anglais', 'Informatique', '005.3 STA', 'Bibliothèque principale — Informatique', 'Stata is available for a variety of opérating systems,including windowns,Mac OSX,and Unix

Index', 'programmes unix', '#101B33', 'livre', 152, '2018-01-22 10:39:29', NULL, NULL),
(345, 'Stata : Reference Q-Z', '978-1-597-18069-6', 'Anonyme', 'StataCorp', 2009, 'Anglais', 'Informatique', '005.3 STA', 'Bibliothèque principale — Informatique', 'Stata is available for a variety of opérating systems,including windowns,Mac OSX,and Unix

index', 'programmes statistics data management', '#1F4E79', 'livre', 2106, '2018-01-22 10:44:04', NULL, NULL),
(346, 'Stata : Graphics', '978-1-597-18051-1', 'Anonyme', 'StataCorp', 2009, 'Français', 'Informatique', '005.3 STA', 'Bibliothèque principale — Informatique', 'Stata is available for a variety of opérating systems,including windowns,Mac OSX,and Unix

index', 'programmes graphics', '#7A2E2E', 'livre', 636, '2018-01-22 10:47:58', NULL, NULL),
(347, 'Stratégie océan bleu : Comment créer de nouveaux espaces stratégiques', '978-2-7440-6630-6', 'W. CHAN KIM, Renée MAUBORGNE', 'Pearson', 2015, 'Français', 'Sciences appliquées', '658.14 CHA', 'Bibliothèque principale — Gestion de l''entreprise', 'Pour dynamiser sa croissance,l''entreprise qui se trouve dans un environnement concurrentiel saturé,où les produits se ressemblent de plus en plus et où la guerre des prix fait rage,doit s''affranchir des contraintes de son marché.Et,pour sortir de l''océan rouge de la concurrence,il lui faut réaliser un saut de valeur,véritable déplacement stratégique,qui aboutira à la création d''un espace de marché entièrement neuf:un océan bleu.

bibliogr.Index', 'strategie', '#2E5E4E', 'livre', 309, '2018-03-07 12:17:57', NULL, NULL),
(348, 'Value proposition design', '978-2-7440-6631-3', 'Alex OSTERWALDER, Yves PIGNEUR, Greg BERNARDA, Alan SMITH', 'Pearson', 2015, 'Français', 'Sciences appliquées', '658.14 OST', 'Bibliothèque principale — Gestion de l''entreprise', 'Comment créer les produits et les services que veulent vos clients.Démarrez avec la méthode.

Index', 'design produits services', '#5B3A7A', 'livre', 290, '2018-03-07 12:36:28', NULL, NULL),
(349, 'Value proposition design', '978-1-11-896805-5', 'Anonyme', 'Wiley', 2014, 'Anglais', 'Sciences appliquées', '658.11 VAL', 'Bibliothèque principale — Gestion de l''entreprise', 'Comment créer les produits et les services que veulent vos clients.Démarrez avec la méthode.

Index', 'design management', '#8A5A00', 'livre', 290, '2018-03-07 12:58:05', NULL, NULL),
(350, 'Business Model : Nouvelle génération', '978-2-7440-6487-6', 'Alexander OSTERWALDER', 'Pearson', 2011, 'Français', 'Sciences appliquées', '658.14 OST', 'Bibliothèque principale — Gestion de l''entreprise', 'Conciliant un esprit ludique et une méthode résolument pédagogique,cet ouvrage est un guide pratique et stimulant pour tous ceux qui souhaitent améliorer ou créer leur modèle économique.

Bibliogr.', 'business management', '#3D4F5C', 'livre', 273, '2018-03-07 13:13:38', NULL, NULL),
(351, 'Business Model : Nouvelle génération', '378-0-470-87641-1', 'Alexander OSTERWALDER', 'Wiley', 2010, 'Anglais', 'Sciences appliquées', '658.14 OST', 'Bibliothèque principale — Gestion de l''entreprise', 'Conciliant un esprit ludique et une méthode résolument pédagogique,cet ouvrage est un guide pratique et stimulant pour tous ceux qui souhaitent améliorer ou créer leur modèle économique.', 'business', '#6B2D5C', 'livre', 276, '2018-03-07 13:19:55', NULL, NULL),
(352, 'Impact de la publicité sur le comportement d''achat du consommateur : cas de l''huile végétale "Aya"', NULL, 'Tchélé antah Louisette BRA', NULL, 2016, 'Français', 'Mémoire', '658 BRA', 'Bibliothèque principale — Mémoires', 'Ce travail a pour objectif la compréhension de l''influence de la publicité sur le comportement d''achat des consommateurs de l''huile Aya. Pour y arriver,une enquête a été réalisé sur un échantillon de 400 personnes pris au hasard à Angré à partir d''un questionnaire.', 'marketing comportement achat comportement consommateur', '#101B33', 'memoire', 72, '2018-03-26 08:58:44', 'Non précisée', 'Master'),
(353, 'Rôle (le) de la fiscalité dans la contre- performance des PME ivoiriennes', NULL, 'Rokiatou Inès Ouattara', NULL, 2017, 'Français', 'Mémoire', '657 OUA', 'Bibliothèque principale — Mémoires', 'Les PME représentent l''un des moyens les plus importants pour la Côte d''Ivoire d''atteindre un développement économique rapide et durable.Cependant,bon nombre d''elles sont confrontées à des difficultés qui les empêchent d''évoluer sur le long terme.Au nombre de ces difficultés figure la fiscalité.', 'comptabilite fiscalite pme contre performance', '#1F4E79', 'memoire', 65, '2018-03-26 09:12:52', 'Non précisée', 'Master'),
(354, 'Style,profil de carrière et performance au travail chez les employés de l''AIGF', NULL, 'Monhéséa Obrey Patrick BAH', NULL, 2017, 'Français', 'Mémoire', '658 BAH', 'Bibliothèque principale — Mémoires', 'La présente étude a pour objectif d''examiner l''influence du style managérial et du profil de carrière sur la performance au travail des employés de l''AIGF.', 'gestion ressources humaines style managerial profil carriere performance aigf', '#7A2E2E', 'memoire', 44, '2018-03-26 09:23:58', 'Non précisée', 'Master'),
(355, 'Absentéisme au travail selon la perception du style managérial et du salaire chez les agents du Ministère des affaires Etrangères de la Côte d''Ivoire', NULL, 'Assoh Stéphanie AKA', NULL, 2018, 'Français', 'Mémoire', '658 AKA', 'Bibliothèque principale — Mémoires', 'La présente étude vise à évaluer le lien entre la perception du style managérial et du salaire et l''absentéisme au travail chez les agents du ministère des affaires étrangères.Pour y arriver,nous avons mené une enquête auprès de 80 sujets qui on constitué notre échantillon.Ceux-ci ont été sélectionnés à partir de la technique d''échantillonnage sur place', 'gestion ressources humaines absenteisme style managerial salaire', '#2E5E4E', 'memoire', 58, '2018-03-26 09:47:32', 'Non précisée', 'Master'),
(356, 'Attitude du consommateur à l''égard des affiches publicitaires de boissons en Côte d''Ivoire', NULL, 'Akoua Etché Stéphanie KABLAN', NULL, 2016, 'Français', 'Mémoire', '658 KAB', 'Bibliothèque principale — Mémoires', 'Cette recherche visait à étudier l''attitude des consommateurs à l''égard des affiches publicitaires utilisant l''image de la femme.Pour atteindre cet objectif, nous avons mis en oeuvre une démarche qualitative et une démarche quantitative auprès des consommateurs de Côte d''Ivoire.', 'marketing consommateur affiche publicite cote ivoire', '#5B3A7A', 'memoire', 70, '2018-03-26 09:58:20', 'Non précisée', 'Master'),
(357, 'Facteurs (les) explicatifs de la rentabilité des PME en Côte d''Ivoire', NULL, 'N''goran KLO', NULL, 2017, 'Français', 'Mémoire', '658 KLO', 'Bibliothèque principale — Mémoires', 'Cette étude vise à analyser l''impact de certains facteurs sur la rentabilité des PME.Ce travail s''est effectué à partir d''un échantillon de panel non cylindré de 869 PME,observées sur une période de 14 ans.', 'finance panel non cylindre rentabilite pme cote ivoire', '#8A5A00', 'memoire', 69, '2018-03-26 10:13:26', 'Non précisée', 'Master'),
(358, 'impact de l''ancienneté et de la formation professionnelle continue sur la performance du personnel', NULL, 'De Hannah Denise AHOLIA', NULL, 2016, 'Français', 'Mémoire', '658 AHO', 'Bibliothèque principale — Mémoires', 'La présente étude vise à déterminer l''influence de l''ancienneté et de la formation professionnelle continue sur la performance chez le personnel de la direction régionale de la sodeci d''Abobo', 'gestion ressources humaines performance travail anciennete formation professionnelle', '#3D4F5C', 'memoire', 70, '2018-03-26 10:30:03', 'Non précisée', 'Master'),
(359, 'Effet de la gestion du risque de taux d''intérêt sur la rentabilité bancaire', NULL, 'Enoh Yaba Désirée KODJO', NULL, 2016, 'Français', 'Mémoire', '658 KOD', 'Bibliothèque principale — Mémoires', 'L''objectif général de cette étude est d''analyser l''impact du risque de taux d''intérêt sur la rentabilité financière de la banque.', 'finance taux interet banque rentabilite financiere', '#6B2D5C', 'memoire', 73, '2018-03-26 10:45:30', 'Non précisée', 'Master'),
(360, 'Analyse des détermiants de la politique de dividende : Cas des entreprises ivoiriennes cotées à la BRVM', NULL, 'Niangoran Pulchérie Carole KATE', NULL, 2016, 'Français', 'Mémoire', '658 KAT', 'Bibliothèque principale — Mémoires', 'Cette étude vise à analyser les déterminants qui influencent la politique de dividende des entreprises ivoiriennes cotées à la bourse régionale des valeurs mobilières.', 'finance determinant politique dividende panel dynamique valeur entreprise', '#101B33', 'memoire', NULL, '2018-03-26 10:54:54', 'Non précisée', 'Master'),
(361, 'Impact (l'') du rationnement du crédit sur la performance des PME en Côte d''Ivoire', NULL, 'Yaya Natacha N''GUESSAN', NULL, 2017, 'Français', 'Mémoire', '330 NGU', 'Bibliothèque principale — Mémoires', 'L''objectif de cette étude est d''analyser l''impact du rationnement du crédit bancaire sur la performance des PME en Côte d''Ivoire pour un panel de 500 PME sur la période de 2000 à 2012.L''étude combine à la fois les approches statistiques et économétriques pour atteindre cet objectif.', 'economie rationnement credit performance economique pme', '#1F4E79', 'memoire', 80, '2018-03-26 11:42:31', 'Non précisée', 'Master'),
(362, 'Impact de la diversification des exportations des produits sur les échanges INTRA-UEMOA', NULL, 'Meneho Didier HOUDE', NULL, 2016, 'Français', 'Mémoire', '330 HOU', 'Bibliothèque principale — Mémoires', 'Ce mémoire analyse l''effet de la diversification des produits sur l''intensité du commerce intra régional des pays de l''UEMOA sur la période 1995-2010.', 'economie echanges intra uemoa', '#7A2E2E', 'memoire', 56, '2018-03-26 12:00:24', 'Non précisée', 'Master'),
(363, 'Impact du financement bancaire des PME et croissance économique en Côte d''Ivoire', NULL, 'Kinda Florentin BLE', NULL, 2017, 'Français', 'Mémoire', '330 BLE', 'Bibliothèque principale — Mémoires', 'Ce mémoire a pour objectif d''étudier le lien entre financement bancaire des PME et croissance économique en Côte d''Ivoire sur la période 1962 à 2015.', 'economie pme croissance economique cote ivoire', '#2E5E4E', 'memoire', 83, '2018-03-26 12:18:30', 'Non précisée', 'Master'),
(364, 'Pression fiscale,dépense publiques et croissance économique dans l''espace UEMOA', NULL, 'Anderson-Fédéric Dègbeu GUEPIE', NULL, 2017, 'Français', 'Mémoire', '330 GUE', 'Bibliothèque principale — Mémoires', 'Cette étude analyse les effets de la pression fiscale et des dépenses publiques sur la croissance économique dans l''espace UEMOA au cours de la période 2000-2015.Elle a recours à un modèle de type Cobb Douglas.', 'economie pression fiscale depenses publiques croissance economique uemoa', '#5B3A7A', 'memoire', 78, '2018-03-27 09:06:11', 'Non précisée', 'Master'),
(365, 'Processus d''élaboration du budget et efficacité de la politique publique : Le cas de la Côte d''Ivoire', NULL, 'Ouraga Stéphanie KAKO', NULL, NULL, 'Français', 'Mémoire', '330 KAK', 'Bibliothèque principale — Mémoires', 'Notre mémoire porte sur l''efficacité du processus budgétaire du gouvernement de la Côte d''Ivoire.', 'economie budget politique publique', '#8A5A00', 'memoire', 73, '2018-03-27 09:21:10', 'Non précisée', 'Master'),
(366, 'Qualité des institutions et croissance économique dans la zone UEMOA', NULL, 'Appalah Fabrice Bernard EDDY', NULL, 2017, 'Français', 'Mémoire', '330 EDD', 'Bibliothèque principale — Mémoires', 'Cette étude a pour objectif de montrer l''impact de la qualité des institutions sur la croissance économique dans les pays de l''espace UEMOA durant la période 1996-2014.', 'economie institutions croissance economique', '#3D4F5C', 'memoire', 56, '2018-03-27 09:52:42', 'Non précisée', 'Master'),
(367, 'Impact du développement bancaire sur le développement humain dans les pays de l''UEMOA', NULL, 'Anonyme', NULL, 2017, 'Français', 'Mémoire', '330 KOU', 'Bibliothèque principale — Mémoires', 'L''objectif de ce mémoire est d''analyser l''impact du développement bancaire sur le développement humain des pays membres de l''UEMOA et couve la période de 1990 à 2014', 'economie developpement bancaire developpement humain uemoa', '#6B2D5C', 'memoire', 57, '2018-03-27 10:02:54', 'Non précisée', 'Master'),
(368, 'Politique (la) monétaire de la BCEAO et la règle de TAYLOR : Vérification de l''adéquation', NULL, 'Loua Jean-Stéphane MANIGA', NULL, 2018, 'Français', 'Mémoire', '330 MAN', 'Bibliothèque principale — Mémoires', 'Le présent document se propose d''évaluer la similarité entre la politique monétaire menée par la BCEAO et les recommandations de taylor.', 'economie politique monetaire regle taylor taux change bceao', '#101B33', 'memoire', 52, '2018-03-27 10:12:37', 'Non précisée', 'Master'),
(369, 'Transmission de la volatilité du taux de change : cas de la CEDEAO modèle de DCC-GARCH', NULL, 'Abdoul Karim SYLLA', NULL, 2016, 'Français', 'Mémoire', '330 SYL', 'Bibliothèque principale — Mémoires', 'Ce mémoire s''intéresse à la volatilité du taux de change et plus particulièrement à la transmission de la volatilité entre les pays de notre échantillon.', 'economie volatilite dcc garch', '#1F4E79', 'memoire', 71, '2018-03-27 10:20:31', 'Non précisée', 'Master'),
(370, 'Contribution du mobile banking sur le niveau de bancarisation en Côte d''Ivoire', NULL, 'Amadou Tidianou DIALLO', NULL, 2017, 'Français', 'Mémoire', '330 DIA', 'Bibliothèque principale — Mémoires', 'L''objectif de cette recherche est double.Le premier objectif spécifique vise précisément à mettre en évidence les facteurs socio-économiques qui expliquent l''adoption des comptes bancaires classiques et celui du m-banking. Le second,lui, cherche à déterminer si l''utilisation du m-banking contribue à l''amélioration de la bancarisation.', 'economie mobile banking bancarisation cote ivoire', '#7A2E2E', 'memoire', 74, '2018-03-28 09:02:38', 'Non précisée', 'Master'),
(371, 'Société (la) unipersonnelle en droit OHADA', NULL, 'Amara DIARRASSOUBA', NULL, 2017, 'Français', 'Mémoire', '340 DIA', 'Bibliothèque principale — Mémoires', NULL, 'droit societe unipersonnelle droit ohada', '#2E5E4E', 'memoire', 93, '2018-03-28 09:15:01', 'Non précisée', 'Master'),
(372, 'Analyse des déterminants de l''inflation en Côte d''Ivoire', NULL, 'Anselme Yves Pacôme DEZA', NULL, 2017, 'Français', 'Mémoire', '330 DEZ', 'Bibliothèque principale — Mémoires', 'L''objet de ce mémoire est d''analyser les déterminants de l''inflation en Côte d''Ivoire.Pour cette analyse empirique,nous adoptons l''approche ARDL sur une période allant de 1975-2015.Les données utilisées proviennent de la banque mondiale et de la BCEAO.', 'bibliogr annexes', '#5B3A7A', 'memoire', 72, '2018-03-28 09:35:01', 'Non précisée', 'Master'),
(373, 'Analyse de l''effet de la gestion des impayés sur la performance financière des institutions de micro finance en Côte d''Ivoire', NULL, 'KOUTEME Karen-Alicia TEBILI', NULL, 2016, 'Français', 'Mémoire', '658 TEB', 'Bibliothèque principale — Mémoires', 'Notre étude nous a permis de montrer via un modèle économétrique l''impact de la gestion des impayés sur la performance financière des institutions de micro finance en Côte d''Ivoire.', 'finance microfinance cote ivoire', '#8A5A00', 'memoire', 82, '2018-03-28 09:48:47', 'Non précisée', 'Master'),
(374, 'Performance d''un portefeuille d''investissement socialement responsable sur la bourse régionale des valeurs molières (BRVM)', NULL, 'Jean-Jacques Kevin KAUNAN', NULL, 2013, 'Français', 'Mémoire', '658 KAU', 'Bibliothèque principale — Mémoires', 'L''investissement socialement responsable,application des principes du développement durable dans la gestion de portefeuille,peut être définie comme une pratique consistant sélectionner ses déplacements,non pas uniquement sur la base de critères financiers,mais en intégrant à son choix des préoccupations sociales,éthiques ou environnementales.', 'finance portefeuille investissement bourse regionale valeurs mobilieres investissement socialement responsable', '#3D4F5C', 'memoire', 92, '2018-03-28 10:01:37', 'Non précisée', 'Master'),
(375, 'Responsabilité (la) pénale débiteur dans les procédures collectives d''apurement du passif de l''OHADA', NULL, 'Marie Christiane MEMAIN', NULL, NULL, 'Français', 'Mémoire', '340 MEM', 'Bibliothèque principale — Mémoires', NULL, 'droit responsabilite penale procedures collectives apurement passif ohada', '#6B2D5C', 'memoire', 82, '2018-03-28 10:19:08', 'Non précisée', 'Master'),
(376, 'Règlements (les) amiables des litiges commerciaux en droit ivoirien : Le cas de la conciliation et de la médiation', NULL, 'Hadja Aminata Tcheoua COULIBALY', NULL, 2017, 'Français', 'Mémoire', '340 COU', 'Bibliothèque principale — Mémoires', NULL, 'droit litiges commerciaux droit ivoirien conciliation mediation', '#101B33', 'memoire', 95, '2018-03-28 10:25:34', 'Non précisée', 'Master'),
(377, 'Protection (la) de l''acheteur dans le contrat de vente commerciale', NULL, 'Raymond Patrice MAKOI', NULL, 2017, 'Français', 'Mémoire', '340 MAK', 'Bibliothèque principale — Mémoires', NULL, 'droit contrat vente commerciale', '#1F4E79', 'memoire', 81, '2018-03-28 10:29:39', 'Non précisée', 'Master'),
(378, 'Expansion des cultures commerciales et insécurité alimentaire dans le département de Toulepleu : Cas du village de Toyéli', NULL, 'Bouadan Guy Mozart N''TOUMEY', NULL, 2016, 'Français', 'Mémoire', '300 NTO', 'Bibliothèque principale — Mémoires', NULL, 'etudes developpement cultures commerciales insecurite alimentaire', '#7A2E2E', 'memoire', 115, '2018-03-28 10:35:47', 'Non précisée', 'Master'),
(379, 'Futuribles', '0337307 X', 'Anonyme', NULL, 1983, 'Français', 'Sciences appliquées', '658.14 FUT', 'Bibliothèque principale — Management', 'Bibliogr.', 'strategie planification strategique prospective prevision analyse strategique', '#2E5E4E', 'livre', 136, '2018-04-03 08:56:19', NULL, NULL),
(380, 'Planning theory : A search for future direcctions', '978-1-412-84861-9', 'Robert W. BURCHELL, George STERNLIEB', NULL, 2012, 'Anglais', 'Sciences sociales', '307.1 BUR', 'Bibliothèque principale — Sociologie', 'La théorie et la pratique de l''urbanisme n''ont jamais été connues pour leur compatibilité. Le planificateur, traitant des tensions telles que les personnalités au travail dans une réunion du conseil d''administration et de faire face aux réalités de la collecte de fonds, les réalités politiques, et autres, peut trouver peu de conseils dans la théorie du commerce. Les problèmes des groupes de pauvreté, qu''ils soient ruraux ou urbains, la fourniture de services et leur emballage sont apparemment insurmontables. La frustration pure et simple de l''incapacité de livrer, que ressentent tant de planificateurs, peut entraîner une impatience considérable et une remise en question de la pertinence de la théorie. Les éditeurs soutiennent que cet état de fait, bien que compréhensible, est inacceptable. Alors que le sentiment de perspective peut être bénéfique pour la psyché individuelle du pratiquant, le coût peut être supporté par les intérêts à long terme des groupes à servir. Les risques d''un manque de perspective et les expériences générées par ce phénomène sont trop sérieux dans leurs implications pour permettre au processus de continuer. Dans cette nouvelle ère d''anxiété, il est essentiel que les planificateurs et les théoriciens comprennent leurs rôles et fournissent des conseils. en les façonnant. Burchell et Sternlieb ont ainsi réuni ici une variété d''individus, qui tous dans leurs modes distincts et distincts sont assaisonnés, à la fois dans la pratique et en théorie. Le livre est divisé en cinq sections: planification physique dans le changement, planification sociale dans le changement, planification de la politique publique dans le changement, planification économique dans le changement, et une dernière section détaillant les rôles des planificateurs et qui ils sont. Ces perplexités et idées partagées seront utiles à tous les praticiens et théoriciens dans le domaine de la planification.

Bibliogr.', 'planification developpement', '#5B3A7A', 'livre', 365, '2018-04-03 09:20:45', NULL, NULL),
(381, 'Planification du développement au Népal', '978-3-261-04627-7', 'Claude R. BEGLE', 'Peter Lang', 1979, 'Français', 'Sciences sociales', '361 BEG', 'Bibliothèque principale — Etude de développement', 'Dans un pays pauvre et mal structuré que le Népal,la planification du développement apparaît comme une nécessité.Cet ouvrage se veut à la portée du public non spécialisée.Tout d''abord,il s''attacha à décrire les causes du sous- dévellopement au Népal,puis l''évolution des cinq plans quinquennaux.

Bibliogr.', 'developpement sous developpement planification nepal', '#8A5A00', 'livre', 470, '2018-04-03 09:42:08', NULL, NULL),
(382, 'Gestion des approvisionnements', '978-2-89105-718-9', 'Paul FOURNIER, Jean-Pierre MENARD', 'Gaëtan morin', 1999, 'Français', 'Sciences appliquées', '658.7 FOU', 'Bibliothèque principale — Logistique', 'Cette deuxième édition s''adresse à toute personne désirant s''initier à la gestion de l''approvisionnement et des stocks des entreprises de produits ou de services. Elle peut également s''avérer un outil précieux pour les personnes qui travaillent dans ce secteur, tant au niveau industriel et commercial que dans les services. Les auteurs expliquent de façon claire et concise les principes fondamentaux de la gestion de l''approvisionnement et des stocks, par exemple le processus d''approvisionnement, qui comprend l''approvisionnement mix, les sept critères de l''approvisionnement (quantité, qualité, délai, lieu, service, source et coût), l''environnement interne ou externe d''un acheteur, ainsi que les différentes techniques modernes de gestion préconisées mondialement. Les modèles mathématiques qui permettent de gérer plus rigoureusement les stocks et les différentes fonctions reliées à la gestion des stocks y sont également décrits. Chaque chapitre comporte un objectif général, qui constitue le fil conducteur, ainsi que des objectifs spécifiques, qui facilitent l''apprentissage des éléments théoriques importants. Ces objectifs coïncident avec les compétences ministérielles qui sont rattachées aux cours offerts dans ce domaine. Au début de chaque chapitre, un encadré, conçu par un responsable de l''approvisionnement d''une entreprise québécoise, présente une situation concrète reliée au sujet du chapitre. La théorie exposée dans ce manuel s''appuie sur des exemples issus à la fois de PME et d''entreprises de grande envergure des secteurs public et privé. Finalement, des questions et exercices graduels (apprentissage, compréhension et recherche), ainsi que des analyses de cas, sont proposés à la fin de chacun des chapitres, ce qui permet à l''utilisateur de mettre en pratique les connaissances acquises ou de les évaluer. Ce manuel, qui allie harmonieusement théorie et pratique, expose les concepts nécessaires à la formation de toute personne qui s''intéresse au secteur très dynamique de la gestion de l''approvisionnement et des stocks.', 'gestion approvisionnement gestion stocks approvisionnement dans entreprise distribution economie politique qualite controle planification besoins composants', '#3D4F5C', 'livre', 376, '2018-04-14 13:23:42', NULL, NULL),
(383, 'Economie (l'') en BD : macroéconomie (la)', '978-2-357-45251-0', 'Grady KLEIN, Yoram BAUMAN', 'Nouveaux Horizons', 2014, 'Français', 'Sciences sociales', '339KLE', 'Bibliothèque principale — Macroéconomie', 'Besoin de comprendre l''économie? Le guide incontournable pour réussir les transitions de la vie ! Besoin de comprendre l''économie ? Cette introduction en BD, pédagogique et drôle, est faite pour vous ! Dans le prolongement de leur premier livre (L''Economie en BD : La microéconomie), qui présente les comportements économiques des individus et des entreprises, Yoram Bauman et Grady Klein s''intéressent ici à la macroéconomie - c''est-à-dire au fonctionnement de l''économie dans son ensemble. Us décrivent ainsi le fonctionnement du marché du travail, du commerce et de l''évolution technologique, le calcul du PIB, ou l''influence de l''Etat sur l''économie. Ludique et volontiers décalé - aurions-nous intérêt à commercer avec des extraterrestres ? -, cette bande-dessinée explore la question de fond que se pose tout économiste : pourquoi certaines économies prospèrent-elles tandis que d''autres s''effondrent ? "Personne ne rit généralement du chômage, de l''inflation, et des récessions, mais tout le monde s''amusera à la lecture de ce livre - et s''initiera en même temps à la macroéconomie." Eric Maskin, prix Nobel d''économie (2007). "Avec la complicité de leur traducteur Christophe Bontemps, Yoram Bauman et Grady Klein récidivent ! Faisant suite à un volume très abouti sur la microéconomie, ce nouvel ouvrage en BD passe en revue de façon ludique, et cependant profonde, les grands thèmes de la macroéconomie. Eclairant pour tous ceux (y compris les lycéens) qui désirent s''initier à cette discipline passionnante mais parfois difficile d''accès." Jean Tirole, professeur à la Toulouse School of Economies, médaille d''or du CNRS. Traduction et adaptation : Christophe Bontemps.

Gloss.', 'macroeconomie economie', '#6B2D5C', 'livre', 227, '2018-07-23 17:25:01', NULL, NULL),
(384, 'Economie (l'') en BD : microéconomie (la)', '978-2-357-45250-3', 'Grady KLEIN, Yoram BAUMAN', 'Nouveaux Horizons', NULL, 'Français', 'Non classé', '338.5KLE', 'Bibliothèque principale — Microéconomie', 'L''économie peut être simple, nous parler de notre quotidien... et même nous faire rire. C''est le pari que prennent les auteurs de cette bande-dessinée pas comme les autres, qui entraîne le lecteur à la (re-)découverte de la microéconomie. L''économie en BD décrit ainsi les grands principes - maximisation de l''utilité, théorie des jeux, dilemme du prisonnier, sélection adverse, etc. - de façon décalée et ludique, dans un souci constant de pédagogie. Et, soudain, la théorie se voit ajouter ce petit grain de sel qui lui donne la saveur de la vraie vie... Probablement le meilleur manuel d''économie que vous ayez pu lire ! "Le rire et l''économie ne se côtoient pas souvent, mais c''est le cas dans ce livre. Il expose de manière très pertinente les principaux concepts économiques, avec simplicité, précision et humour. Un tour de force." Eric Maskin, prix Nobel d''économie (2007). "Qu''elle étudie les comportements individuels ou de groupe, les politiques publiques ou les marchés, la science économique est passionnante. Yoram Bauman, sur des planches de Grady Klein, rend son apprentissage ludique, sans pour autant sacrifier en clarté et rigueur. A mettre entre toutes les mains, y compris celles des lycéens désirant s''initier à l''économie." Jean Tirole, professeur à la Toulouse School of Economics, médaille d''or du CNRS. "Apprendre l''économie devrait être amusant. Klein et Bauman ont tout fait pour qu''il en soit ainsi." Gregory N. Mankiw, professeur d''économie à Harvard. Traduction et adaptation : Christophe Bontemps.', 'economie microeconomie', '#101B33', 'livre', 212, '2018-07-24 09:08:46', NULL, NULL),
(385, 'Déterminants de l''épargne domestique en Côte d''Ivoire', NULL, 'Sohuei Jean-Louis Herve IRIE BI', NULL, 2015, 'Français', 'Mémoire', '330 IRI', 'Bibliothèque principale — Sciences Politiques', 'Cette étude lève le voile sur les facteurs susceptible d''influence l''épargne domestique à hausse comme à baisse et agir sur ceux-ci en vue de rehausser son niveau, tel qu''il pourrait nous conduire à une croissance économique durable.', 'finance epargne', '#1F4E79', 'memoire', 81, '2018-12-21 09:54:41', 'Sciences Politiques', 'Master'),
(386, 'Impact de l''élargissement du tec uemoa au tec cedeao sur les importations de la Côte d''Ivoire', NULL, 'Dakou Ornellia OBROU', NULL, 2018, 'Français', 'Mémoire', '330 OBR', 'Bibliothèque principale — Sciences Politiques', 'Cette étude vise à montrer l''importance de l''élargissement du Tec UEMOA au Tec CEDEAO pour le renforcementdu commerce entre la Côte d''Ivoire et extérieur.', 'tec uemoa cedeao importation', '#7A2E2E', 'memoire', 38, '2018-12-21 10:32:25', 'Sciences Politiques', 'Master'),
(387, 'La libéralisation financière et la demande de monnaie dans les pays en developpement: cas de la CEMAC', NULL, 'Soukpengo KOTTA', NULL, 2017, 'Français', 'Mémoire', '330 KOT', 'Bibliothèque principale — Sciences Politiques', NULL, 'liberalisation financiere monnaie developpement cemac', '#2E5E4E', 'memoire', 65, '2018-12-21 10:58:13', 'Sciences Politiques', 'Master'),
(388, 'Analyse de l''impact sectoriel des exportations sur la croissance économique de la Côte d''Ivoire', NULL, 'Amadou Bachirou DIALLO', NULL, 2018, 'Français', 'Mémoire', '330 DIA', 'Bibliothèque principale — Sciences Politiques', 'L''objectif de ce mémoire est d''analyser l''impact sectoriel des exportations sur la croissance économique de la Côte D''ivoire.', 'sectoriel exportations croissance economique', '#5B3A7A', 'memoire', 54, '2018-12-21 11:17:42', 'Sciences Politiques', 'Master'),
(390, 'L''impact de l''intermediation bancaire sur l''investissement prive en Côte d''Ivoire', NULL, 'Bangali Abdoul-Hamid DOUMBIA', NULL, 2017, 'Français', 'Mémoire', '330 DOU', 'Bibliothèque principale — Sciences Politiques', 'Ce mémoire met en évidence l''impact positif que pourrait avoir l''intermédiation bancaire sur l''investissement privé en Côte D''ivoire.', 'intermediation bancaire investissement', '#3D4F5C', 'memoire', 89, '2018-12-21 11:30:40', 'Sciences Politiques', 'Master'),
(391, 'La protection du salaire dans les procedures collectives de l''espace OHADA', NULL, 'Mariam BAMBA', NULL, 2015, 'Français', 'Mémoire', '340 BAM', 'Bibliothèque principale — Sciences Politiques', 'L''analyse de ce mémoire porte sur la protection du salaire dans les procédures collectives de l''espace ohada, disons que l''acte uniforme ohada fait de la protection du salarié une priorité.', 'salaire procedure collective ohada', '#6B2D5C', 'memoire', 76, '2019-01-08 13:49:53', 'Sciences Politiques', 'Master'),
(392, 'La société de fait en fait OHADA', NULL, 'Yoko Aboulaye BAKA', NULL, 2016, 'Français', 'Mémoire', '340 BAK', 'Bibliothèque principale — Sciences Politiques', NULL, 'societe droit ohada', '#101B33', 'memoire', 84, '2019-01-08 14:24:53', 'Sciences Politiques', 'Master'),
(393, 'La société de fait en fait OHADA', NULL, 'Abdoulaye BAKAYOKO', NULL, 2016, 'Français', 'Mémoire', '340 BAK', 'Bibliothèque principale — Droit', 'L''analyse de ce thème la société de fait en droit ohada nous incites à savoir que dans le droit des société se justifie par les finalités qu''elles permettent d''atteindre, en effet,en adoptant la société de fait comme une entité créatrice de droit ce qui est original en théorie du droit.', 'societe droit ohada', '#1F4E79', 'memoire', 84, '2019-01-08 14:35:28', 'Droit', 'Master'),
(394, 'Le régime juridique de la bancarisation dans l''espace UEMOA', NULL, 'Anne Cécile Marie Françoise YEBOUE', NULL, NULL, 'Français', 'Mémoire', '340 YEB', 'Bibliothèque principale — Droit', 'Ce présent mémoire ayant pour thème le régime juridique de la bancarisation dans l''espace UEMOA nous permet de comprendre que les mesures juridiques prises par les Etats de l''UEMOA participent à la bancarisation.', 'regime juridique bancarisation espace uemoa', '#7A2E2E', 'memoire', 85, '2019-01-08 14:45:19', 'Droit', 'Master'),
(395, 'La repression des atteintes aux données numériques en Côte D''ivoire', NULL, 'Ibrahim BAMBA', NULL, 2016, 'Français', 'Mémoire', '340 BAM', 'Bibliothèque principale — Droit', 'La présente étude nous invite à savoir que la cybercriminalité est une ménace réelle pour l''économie ivoire. face à cette situation, la répression des données est devenue une priorité majeure pour le gouvernement ivoirien.', 'repression donnees numeriques', '#2E5E4E', 'memoire', 65, '2019-01-08 14:56:03', 'Droit', 'Master'),
(396, 'Les apports fictifs dans la constitution des sociétés commerciales', NULL, 'Koura Thamar KONE', NULL, 2017, 'Français', 'Mémoire', '340 KON', 'Bibliothèque principale — Droit', 'Ce mémoire met en évidence les apports fictifs étant entendu comme des apports dénués de toute valeur et de toute utilité pour l''accomplissement de l''objet social.', 'apports fictifs constitution societes commerciales', '#5B3A7A', 'memoire', 72, '2019-01-08 15:05:30', 'Droit', 'Master'),
(397, 'L’attractivité du statut juridique de l''entreprenant en droit OHADA', NULL, 'Foundanra Awa OUATTARA', NULL, 2016, 'Français', 'Mémoire', '340 OUA', 'Bibliothèque principale — Droit', 'Ce mémoire ayant pour thème l''attractivité du statut juridique de entreprenant en droit OHADA a pour ambition de de créer un espace économique apte à répondre aux besoins des investisseurs nationaux et étrangers.', 'attractivite juridique ohada', '#8A5A00', 'memoire', 61, '2019-01-08 15:18:23', 'Droit', 'Master'),
(398, 'Les réglés de procédure de l''OHADA', NULL, 'Ouï Christian Djesdess Désiré DEHE', NULL, 2016, 'Français', 'Mémoire', '340 DEH', 'Bibliothèque principale — Droit', 'la présente étude nous montre l''intégration économique de l''OHADA à l''heure de la mondialisation passe d''abord par une intégration juridique, qui consiste pour les parties à transférer leurs compétences administratives et judiciaires à l''organisation.', 'regles procedure ohada', '#3D4F5C', 'memoire', 68, '2019-01-08 15:34:44', 'Droit', 'Master'),
(399, 'Le fonds de commerce : Instrument de credit', NULL, 'N''Guessan Paul-André DJOUKA', NULL, 2013, 'Français', 'Mémoire', '340 DJO', 'Bibliothèque principale — Droit', 'La présente étude présente les différents mécanismes d''utilisation du fonds de commerce technique de financement et de garantie du crédit relatif à son acquisition et son exploitation.', 'fonds instrument credit', '#6B2D5C', 'memoire', 336, '2019-01-08 15:45:47', 'Droit', 'Master'),
(400, 'L''impact des exigences minimales en fonds propres sur l''offre de crédit en côte d''ivoire', NULL, 'Marie Noëlle AKOI', NULL, 2017, 'Français', 'Mémoire', '330 Economie AKO', 'Bibliothèque principale — Economie', 'Ce mémoire analyse l''impact de l''augmentation des fonds propres des banques sur l''offre de crédit en Côte d''Ivoire.', NULL, '#101B33', 'memoire', 89, '2019-01-08 15:58:30', 'Economie', 'Master'),
(401, 'Impact de la surliquidité bancaire sur la croissance économique des pays de l''UEMOA', NULL, 'Carmen Ischa H.A KONAN', NULL, 2017, 'Français', 'Mémoire', '330 KON', 'Bibliothèque principale — Economie', 'Cette étude analyse l''impact de la surquidité bancaire sur la croissance économique dans l''UEMOA, spécifiquement montre le lien qui existe entre la surquidité bancaire et la croissance économique des pays UEMOA ainsi que l''impact du développement financier sur la croissance économique.', 'surliquidite bancaire croissance economique uemoa', '#1F4E79', 'memoire', 69, '2019-01-08 16:13:33', 'Economie', 'Master'),
(402, 'Les déterminants d''option du service MTN mobile money à Abidjan', NULL, 'Magnigui Nadia Noëlle SORO', NULL, 2018, 'Français', 'Mémoire', '658.8 SOR', 'Bibliothèque principale — Marketing', 'Ce mémoire montre que les avancées technologies en matière d''information et de communication ont été boulversées par les services bancaires mobiles durant cette dernière décennie.', 'adoption mtn mobile money', '#7A2E2E', 'memoire', 71, '2019-01-08 17:20:29', 'Marketing', 'Master'),
(403, 'Perception des déterminants de la fixation du salaire chez les salaries de la société multinationale de bitumes(SMB)', NULL, 'Eba Armande-Désir AMON', NULL, 2017, 'Français', 'Mémoire', '658.51 AMO', 'Bibliothèque principale — Gestion des ressources humaines', 'L''objectif de ce mémoire est d''analyser la perception des déterminants de la fixation du salaire chez les salariés de la sociétés multinationales de bitumes, en effet le dépouillement des données et l''analyse basé sur la méthode des scores à l''aide du logiciel stata a permis d''identifier quinze déterminants.', 'salaire salaries societe multinationale bitumes', '#2E5E4E', 'memoire', 49, '2019-01-09 07:47:09', 'Gestion des ressources humaines', 'Master'),
(404, 'L''impact de la microfinance sur l''autonomisation économique des femmes en Côte d''Ivoire:Cas du REMUCI', NULL, 'Affouet Vanessa KOUAME', NULL, 2017, 'Français', 'Mémoire', '657 KOU', 'Bibliothèque principale — Comptabilité', 'Ce mémoire nous incite à la notion de mesure d''impact de la microfinance sur l''autonomisation économiques des femmes a fait l''objet de plusieurs études qui ont relevé des facteurs positifs.', 'microfinance autonomisation econamie remuci', '#5B3A7A', 'memoire', 80, '2019-01-10 09:35:34', 'Comptabilité', 'Master'),
(405, 'Influence de l''article 13 du code CIMA sur la situation financière des sociétés ivoiriennes d''assurances non vie', NULL, 'Zana COULIBALY', NULL, 2010, 'Français', 'Mémoire', '658.14 COU', 'Bibliothèque principale — Finance', 'Le thème de ce mémoire mesure l''impact de la réforme de l''article 13 sur la trésorerie des compagnies ivoiriennes d''assurances non vie à travers l''étude de ratios et de graphiques sur les données financières des compagnies et d''offrir des perspectives de placements en vue d''accroître leurs produits financiers.', 'article13 code cima situation financiere assurance non vie', '#8A5A00', 'memoire', 81, '2019-01-10 10:40:16', 'Finance', 'Master'),
(406, 'Analyse de l''impact de la gestion de la trésorerie sur la performance financière d''une banque:cas de la SGBCI', NULL, 'Alatin Marie Hélène ATCHA', NULL, 2016, 'Français', 'Mémoire', '658 ATC', 'Bibliothèque principale — Finance', 'Ce mémoire nous donne la performance financière de la SGBCI et aussi l''influence positive et significative sur la performance financière de la SGBCI par la gestion de la Trésorerie.', 'impact gestion tresorerie performance financiere banque sgbci', '#3D4F5C', 'memoire', 54, '2019-01-10 11:37:14', 'Finance', 'Master'),
(407, 'Analyse des déterminants de la performance des fonds mutuels en Côte d''Ivoire', NULL, 'Akissi Léopoldine KOUAKOU', NULL, 2017, 'Français', 'Mémoire', '658 KOU', 'Bibliothèque principale — Finance', 'Ce mémoire nous parle des déterminants influençant la performance financière des fonds mutuels en Côte d''Ivoire en partant de de la revue de littérature qui se veut théorique et empiriques sur la performance des fonds mutuels.', 'analyse performance fonds mutuels', '#6B2D5C', 'memoire', 78, '2019-01-10 11:58:48', 'Finance', 'Master'),
(408, 'Optimisation de la trésorerie : Une Application par l''approche de Black-litterman', NULL, 'Elie Carmel Ahogo KOUAME', NULL, 2016, 'Français', 'Mémoire', '658 KOU', 'Bibliothèque principale — Finance', 'Ce mémoire nous montre les égards et une contribution d''analyse portant sur la gestion optimale des execédents de trésorerie dans les petites et moyennes entreprises.', 'optimisation tresorerie application approche black litterman', '#101B33', 'memoire', 73, '2019-01-10 12:26:00', 'Finance', 'Master'),
(409, 'Influence de gestion de trésorerie sur la performance financière des banques en Côte d''Ivoire', NULL, 'Eric Juste SAMMAN', NULL, 2017, 'Français', 'Mémoire', '658 SAM', 'Bibliothèque principale — Finance', 'Ce mémoire nous fait comprendre que la gestion de la trésorerie à travers l''échantillon étudié peut avoir une influence positive ou négative.', 'influence gestion tresorerie performance financiere banques', '#1F4E79', 'memoire', 90, '2019-01-10 13:47:05', 'Finance', 'Master'),
(410, 'Analyse des facteurs d''inéfficacité dans la gestion d''un devis-programme : Proposition d''un manuel de procédures administrative,comptable et financière à la CCC CI/UE', NULL, 'Namama Korotoum KONE', NULL, 2016, 'Français', 'Mémoire', '657 KON', 'Bibliothèque principale — Comptabilité', 'Ce mémoire nous incite sur les facteurs d’inefficacités et les recommandations dans la gestion des devis-programmes .', 'inefficacite gestion devis programme manuel procedure comptable ccc ci ue', '#7A2E2E', 'memoire', 86, '2019-01-10 15:11:08', 'Comptabilité', 'Master'),
(411, 'Coût de l''endettement et viabilité financière des IMF', NULL, 'Diyominlin Béatrice OUATTARA', NULL, 2016, 'Français', 'Mémoire', '658 OUA', 'Bibliothèque principale — Finance', 'Le thème de ce mémoire nous parle de l''impact négatif et des charges financière qui influencent l''endettement sur la viabilité financière des IMF.', 'endettement viabilite financiere imf', '#2E5E4E', 'memoire', 69, '2019-01-10 15:27:32', 'Finance', 'Master'),
(412, 'Effet de la motivation et de la formation professionnelle sur la performance des salariés du bureau national d''études techniques et de développement(BNETD)', NULL, 'Kanlé Ella Murielle KOUEVI', NULL, 2016, 'Français', 'Mémoire', '658.51 KOU', 'Bibliothèque principale — Gestion des ressources humaines', 'Ce mémoire montre que la motivation et la formation professionnelle continue ont un impact sur la performance des employés.', 'motivation formation professionnelle performance salaries etudes techniques developpement', '#5B3A7A', 'memoire', 74, '2019-01-11 07:49:46', 'Gestion des ressources humaines', 'Master'),
(415, 'Impact de l''anciennete et des relations hierarchiques : Subordonnes sur le niveau d''implication organisationnelle chez les agents du ministère des transports de Côte d''Ivoire', NULL, 'Ahoué Collette ANDOH', NULL, 2016, 'Français', 'Mémoire', '658.51AND', 'Bibliothèque principale — Gestion des ressources humaines', 'L''objectif de ce mémoire est de montrer que l''ancienneté et- les relations supérieurs hiérarchiques/subordonnées constituent des leviers de l''implication organisationnelle chez les agents du ministère des transports notamment ceux de la DGAMP.', 'anciennete hierarchiques subordonnees organisationnelle agent transport', '#6B2D5C', 'memoire', 86, '2019-01-11 08:18:54', 'Gestion des ressources humaines', 'Master'),
(416, 'Analyse du comportement d''achat des clients de la CIE : Cas des bénéficiaires du programme électricité pour tous(PEPT)', NULL, 'Ouéma Kadidiatou KANE', NULL, 2017, 'Français', 'Mémoire', '658.8 KAN', 'Bibliothèque principale — Marketing', 'La présente étude est basée sur des faits réels et pourrait servir aux managers de l''entreprise dans la définition de leur différentes stratégies marketing.', 'achat clients cie beneficiaire programme electricite', '#101B33', 'memoire', 92, '2019-01-11 08:39:51', 'Marketing', 'Master'),
(417, 'Impact de l''e-commerce sur la satisfaction du client en Côte d''Ivoire', NULL, 'Trabou Line Andrée Marianne ZAMBLE', NULL, 2018, 'Français', 'Mémoire', '658.8 ZAM', 'Bibliothèque principale — Marketing', 'Cette étude exploratoire nous permis de comprendre le fonctionnement de e-commerce en Côte d''Ivoire, de déterminer le comportement des e-consommateurs en ligne et de mesurer leur degré de satisfaction.', 'e commerce satisfaction client', '#1F4E79', 'memoire', 90, '2019-01-11 09:10:23', 'Marketing', 'Master'),
(418, 'L''influence du sexe et de la commune de residence sur le comportement d''achat en ligne des abidjanais : Cas des téléphones mobiles', NULL, 'Akpo Affouet Marie-Esther KOUAKOU', NULL, 2016, 'Français', 'Mémoire', '658.8 KOU', 'Bibliothèque principale — Marketing', 'Ce mémoire examine la relation entre le sexe, la commune et le comportement d''achat en ligne des abidjanais plus précisément dans le cas des achats de téléphone mobiles.', 'sexe comportement achat ligne abidjnais telephone mobile', '#7A2E2E', 'memoire', 56, '2019-01-11 09:33:53', 'Marketing', 'Master'),
(419, 'Obstacles au développement de la culture entrepreneuriale en fin de cycle du BTS et du master : Cas des étudiants de la commune de Cocody', NULL, 'Fabien Michael KOFFIE', NULL, 2017, 'Français', 'Mémoire', '300 SCIENCE SOCIALE KOF', 'Bibliothèque principale — Etude de développement', 'Ce mémoire nous démontre qu''il préfère le statut de l''entrepreneur au détriment de celui de salarié mais il ne dispose pas de formation et d''information sur l''écosystème entrepreneurial.', 'developpement culture entrepreneuriale bts master', '#2E5E4E', 'memoire', 77, '2019-01-11 10:17:43', 'Etude de développement', 'Master'),
(420, 'Insalubrité des marchés d’Abidjan et risques sanitaires sur les commerçnts : Cas du forum des marchés d''Adjamé', NULL, 'Nanou Olivier ADJOUMA', NULL, 2017, 'Français', 'Mémoire', '300 ADJ', 'Bibliothèque principale — Etude de développement', 'Ce thème nous permet de dire que les commerçants et les employés des supermarchés ont pratiquement les même caractéristiques sociodémographiques avec plus de musulmans et d''étrangers au forum des marchés contre plus de chrétiens et d''ivoiriens dans les supermarchés.', 'insalubrite marche sanitaire commercant forum adjame', '#5B3A7A', 'memoire', 83, '2019-01-11 10:47:46', 'Etude de développement', 'Master'),
(421, 'Croissance économique et chômage en Côte d''Ivoire', NULL, 'Katiée Félicité-Marthe SORO', NULL, 2016, 'Français', 'Mémoire', NULL, 'Bibliothèque principale', 'Cette étude porte sur le lien entre la croissance économique et le chômage en Côte d''Ivoire, l''objectif est de mesurer l''impact du taux de croissance économique sur le chômage.', 'croissance economique chomage', '#8A5A00', 'memoire', 72, '2019-01-14 09:56:39', 'Non précisée', 'Master'),
(422, 'Croissance économique et chômage en Côte d''Ivoire', NULL, 'Katiée Félicité-Marthe SORO', NULL, 2016, 'Français', 'Mémoire', '330 SOR', 'Bibliothèque principale — Economie', 'Cette étude porte sur le lien entre la croissance économique et le chômage en Côte d''Ivoire, l''objectif est de mesurer l''impact du taux de croissance économique sur le chômage.', 'croissance economique chomage', '#3D4F5C', 'memoire', 72, '2019-01-14 10:00:06', 'Economie', 'Master'),
(423, 'L''impact du développement bancaire sur la valeur ajoutée industrielle en Côte d''Ivoire', NULL, 'Fanta SANGARE', NULL, 2017, 'Français', 'Mémoire', '330 SAN', 'Bibliothèque principale — Economie', 'Cette étude à analysée l''effet du développement bancaire sur la valeur ajoutée industrielle en Côte d'' Ivoire et a permis de mieux appréhender les facteurs de croissance économique en côte d''Ivoire.', 'impact bancaire valeur ajoutee industrielle', '#6B2D5C', 'memoire', 67, '2019-01-14 10:14:01', 'Economie', 'Master'),
(424, 'Analyse des déterminants de l''utilisation des services modernes de soins de santé en république de Guinée', NULL, 'Mohamed TOURE', NULL, 2018, 'Français', 'Mémoire', '330 TOU', 'Bibliothèque principale — Economie', 'Ce moire nous demontre les déterminants de l''utilisation des services modernes de soins de santé en république de Guinée.', 'utilisation services modernes soins sante guinee', '#101B33', 'memoire', 61, '2019-01-14 10:52:37', 'Economie', 'Master'),
(425, 'Les déterminants de l''inflation dans la zone UEMOA', NULL, 'Hydaya Bidemi ADJANI', NULL, 2018, 'Français', 'Mémoire', '330 ADJ', 'Bibliothèque principale — Economie', 'Ce mémoire porte sur sur les déterminants de l''inflation dans la zone uemoa, il met en exergue les facteurs explicatifs du processus inflationniste au sein de l''UEMOA', 'determinants inflation zone uemoa', '#1F4E79', 'memoire', 51, '2019-01-14 11:12:55', 'Economie', 'Master'),
(426, 'L''impact de repression financière sur le développement financier : Cas de la CEMAC', NULL, 'Nguende Modoi Jean-Marie Salomon MOLAMBO', NULL, 2017, 'Français', 'Mémoire', '330 MOL', 'Bibliothèque principale — Economie', 'Cette étude démontre la répression financière du développement financier,cette évaluation porte sur l''échantillon de six pays de la CEMAC sur la période 1990-2015', 'repression financiere developpement cemac', '#7A2E2E', 'memoire', 77, '2019-01-14 11:55:01', 'Economie', 'Master'),
(427, 'Gestion équitable des ressources publiques et croissance économique dans l''espace UEMOA', NULL, 'Mélèdje Esmel Charles-Albert Christian BEDI', NULL, 2018, 'Français', 'Mémoire', '330 BED', 'Bibliothèque principale — Economie', 'Cette étude repond à la question de gestion équitable des ressources publiques et croissance économique dans l''espace UEMOA.', 'gestion equitable ressources publique croissance economique uemoa', '#2E5E4E', 'memoire', 80, '2019-01-14 12:28:25', 'Economie', 'Master'),
(428, 'Investissement public et croissance économique en Côte d''Ivoire', NULL, 'D. Achille DJEDJE', NULL, 2017, 'Français', 'Mémoire', '330 DJE', 'Bibliothèque principale — Economie', 'La préoccupation majeure de cette étude est de mésurer l''impact investissements publics sur la croissance économique en Côte d''Ivoire.', 'investissement public croissance economiques', '#5B3A7A', 'memoire', 66, '2019-01-14 13:15:11', 'Economie', 'Master'),
(429, 'Analyse de l''effet de la gestion de trésorerie sur la performance financière d''une banque : Cas d''ECOBANK CI', NULL, 'Kalomousso Mariame BAKAYOKO', NULL, 2017, 'Français', 'Mémoire', '658 BAK', 'Bibliothèque principale — Etude de développement', 'Cette étude nous amène à savoir que les banques sont des intermédiaires financiers qui ont pour rôle principale, la vocation de collecte de fonds et d''octroi de crédits', 'effet gestion tresorerie performance financiere banque ecobank', '#8A5A00', 'memoire', 68, '2019-01-14 16:01:17', 'Etude de développement', 'Master'),
(430, 'Les déterminants de la satisfaction des clients : Clients particuliers de la SGBCI', NULL, 'Youhoua Eliane Marie Joëlle Michael ABOU', NULL, 2018, 'Français', 'Mémoire', '658 ABO', 'Bibliothèque principale — Etude de développement', 'Ce mémoire détermine les différents niveau de satisfaction de la clientèle SGBCI.', 'determinant satisfaction clients particuliers sgbci', '#3D4F5C', 'memoire', 47, '2019-01-14 16:47:28', 'Etude de développement', 'Master'),
(431, 'Analyse de l''influence des mécanismes de gouvernance sur la performance financière des banques en Côte d''Ivoire', NULL, 'Rodrigue GUIRIAHE', NULL, 2012, 'Français', 'Mémoire', '658 GUI', 'Bibliothèque principale — Finance', 'Ce theme nous parle de l''influence des mécanismes de gouvernance sur la performance financièère des banques', 'influence mecanisme performance financiere banque', '#6B2D5C', 'memoire', 59, '2019-01-16 09:46:33', 'Finance', 'Master'),
(432, 'Impact des mécanismes de gouvernance sur la politique de dividende : Cas des entreprises cotées à la BRVM', NULL, 'Henry Sibille BEDOUMIN', NULL, 2017, 'Français', 'Mémoire', '658 BED', 'Bibliothèque principale — Finance', 'Cette étude démontre la majorité des entreprises cotées à la bourse régional des valeurs mobiliers et qui distribue des liquidités à leurs actionnaires sous forme de dividende.', 'mecanisme politique dividende cotees brvm', '#101B33', 'memoire', 104, '2019-01-16 11:07:39', 'Finance', 'Master'),
(433, 'Analyse de l''effet de l''information sur la performance boursière des entreprises cotées à la bourse regionale des valeurs mobilières(BRVM)', NULL, 'Brou Elisabeth Anaïs Carole GNAMIEN', NULL, 2017, 'Français', 'Mémoire', '658 GNA', 'Bibliothèque principale — Finance', 'Ce mémoire nous montre que les marchés de capitaux permettent la rencontre entre les agents économiques ayant un excédent de capitaux et ceux ayant des besoins de financement.', 'effet information entreprise cotee bourse regionale valeur mobiliere', '#1F4E79', 'memoire', 68, '2019-01-17 08:15:04', 'Finance', 'Master'),
(434, 'Analyse de la performance des activités d''une agence de prévoyance sociale : Cas de l''APS/CNPS de Treichville', NULL, 'Kokora Jean Marc Cédric DEBEY', NULL, 2017, 'Français', 'Mémoire', '658 DEB', 'Bibliothèque principale — Finance', 'Ce thème traduit le degré d''accomplissement des objectifs visés et sert dans le cadre d''une démarche d''analyse,de critère d''évaluation de la stratégie de l''entreprise.', 'performance activites agence prevoyance sociale aps cnps', '#7A2E2E', 'memoire', 90, '2019-01-17 08:36:39', 'Finance', 'Master'),
(435, 'Evaluation de la performance du service audit interne dans les entreprises : Cas de la SOTRA', NULL, 'Mélèdje Adja Augustin BEDI', NULL, 2016, 'Français', 'Mémoire', '657 BED', 'Bibliothèque principale — Comptabilité', 'Ce mémoire a permis de connaître le niveau performance de l''audit interne de la SOTRA.', 'evaluation service audit entreprise sotra', '#2E5E4E', 'memoire', 74, '2019-01-17 09:38:10', 'Comptabilité', 'Master'),
(436, 'Analyse de l''influence des mécanismes de gouvernance sur la performance des systèmes financiers décentralisés (SFD) en Côte d''Ivoire', NULL, 'N''guessan Emmanuelle Claudia Kelly AGBIN', NULL, 2017, 'Français', 'Mémoire', NULL, 'Bibliothèque principale', 'Ce mémoire parle de l''influence des mécanismes de gouvernance en tant que stimulant de la performance des SFD est vieux de plusieurs années.', 'influence mecanisme gouvernance systeme financiers decentralises', '#5B3A7A', 'memoire', 70, '2019-01-17 09:58:20', 'Non précisée', 'Master'),
(437, 'Analyse de l''influence des mécanismes de gouvernance sur la performance des systèmes financiers décentralisés (SFD) en Côte d''Ivoire', NULL, 'N''guessan Emmanuelle Claudia Kelly AGBIN', NULL, 2017, 'Français', 'Mémoire', '658 AGB', 'Bibliothèque principale — Finance', 'Ce mémoire parle de l''influence des mécanismes de gouvernance en tant que stimulant de la performance des SFD est vieux de plusieurs années.', 'influence mecanisme gouvernance systeme financiers decentralises', '#8A5A00', 'memoire', 70, '2019-01-17 10:00:21', 'Finance', 'Master'),
(438, 'La protection du stagiaire dans le stage de qualification ou d''expérience professionnelle en droit ivoirien', NULL, 'Amouan Louise TANO', NULL, 2017, 'Français', 'Mémoire', '340 TAN', 'Bibliothèque principale — Droit', 'Dans ce mémoire il est question d''avoir une vue de panoramique de la protection du stagiaire dans le contrat stage de qualification ou d''expérience professionnelle au regard du nouveau code de travail.', 'stagiaire qualification experience professionnelle droit stage', '#3D4F5C', 'memoire', 43, '2019-01-17 11:22:59', 'Droit', 'Master'),
(439, 'La protection des parties dans le contrat de bail a usage d''habitation', NULL, 'Tinan Florence BIKOMA', NULL, 2010, 'Français', 'Mémoire', '340 BIK', 'Bibliothèque principale — Droit', 'Cette étude a permit d''apprécier les différents mécanismes protecteurs du bailleur et du locataire que le législateur à mis en place', 'protection contrat bail usage habitation', '#6B2D5C', 'memoire', 90, '2019-01-17 11:37:03', 'Droit', 'Master');
INSERT INTO _xl_notices (pmb_id, titre, isbn, auteur, editeur, annee, langue, categorie, cote, localisation, resume, mots_cles, couleur, type_document, nb_pages, date_ajout, filiere, cycle) VALUES
(440, 'Le risque de développement en droit ivoirien', NULL, 'N''dri Flora Opportune Andrée GBAMELE', NULL, 2018, 'Français', 'Mémoire', '340 GBA', 'Bibliothèque principale — Droit', 'Cette étude nous dis que chaque produit utilisé dans la vie courante possède le potentiel de présenter un danger pour le consommateur.', 'risque developpement droit ivoirien', '#101B33', 'memoire', 112, '2019-01-17 12:07:58', 'Droit', 'Master'),
(441, 'La saisie conservatoire des navires en Côte d''Ivoire', NULL, 'Alla Koffi Etienne KOMOE', NULL, 2016, 'Français', 'Mémoire', '340 KOM', 'Bibliothèque principale — Droit', 'Ce mémoire nous fait savoir que l''ouverture de la saisie conservatoire de navires obéit à certaines règles qui lui sont particulières.', 'saisie conservatoire navires', '#1F4E79', 'memoire', 84, '2019-01-17 13:58:18', 'Droit', 'Master'),
(442, 'Le risque-pays dans le secteur bancaire ivoirien : Regards juridiques', NULL, 'Dibo Yannick Freddy GOGO', NULL, 2018, 'Français', 'Mémoire', '340 GOG', 'Bibliothèque principale — Droit', 'cette etude nous parle du risque dans le secteur bancaireivoirien.', 'risque pays secteur bancaire regard juridique', '#7A2E2E', 'memoire', 101, '2019-01-17 15:03:35', 'Droit', 'Master'),
(443, 'La protection du consommateur dans l’exécution de la vente électronique en Côte d''Ivoire', NULL, 'Blékan Liliane Christelle DIBY', NULL, 2018, 'Français', 'Mémoire', '340 DIB', 'Bibliothèque principale — Droit', 'Dans cette étude il convient de retenir que la protection du consommateur dans la vente électronique est fortement réglementée en droit ivoirien.', 'protection consommateur vente electronique', '#2E5E4E', 'memoire', 132, '2019-01-18 08:09:17', 'Droit', 'Master'),
(444, 'La contractualisation dans les agro-industries en Côte d''Ivoire', NULL, 'Kock Shemaria Eurydice ESMEL', NULL, NULL, 'Français', 'Mémoire', '340 ESM', 'Bibliothèque principale — Droit', 'Dans ce mémoire il est question de la contractualisation dans les agro-industries.', 'contractualisation agro industrie', '#5B3A7A', 'memoire', 120, '2019-01-18 08:49:42', 'Droit', 'Master'),
(445, 'L''attractivité de l''agent des suretes en droit OHADA', NULL, 'Loba Frederic DJOKOUEHI', NULL, 2017, 'Français', 'Mémoire', '340 DJO', 'Bibliothèque principale — Droit', 'Ce thème met en exergue la place de l''agent des sûretés ainsi que le législateur qui assure un régime juridique susceptible de garantir son attrait.', 'attractivite agent surete droit ohada', '#8A5A00', 'memoire', 85, '2019-01-18 09:37:07', 'Droit', 'Master'),
(446, 'Les sanctions du défaut d''informations precontractuelles en droit CIMA', NULL, 'Gbotta Eudoxie Angèle-Valérie SERI', NULL, 2017, 'Français', 'Mémoire', '340 SER', 'Bibliothèque principale — Droit', 'L''analyse de ce sujet nous montre la coexistence de sanction hybride dans le droit CIMA,en effet il ressort que le législateur CIMA a prévu dans le code des assurances,des sanctions précontrctuelles à la sévère et souple.', 'sanction information precontractuelles droit cima', '#3D4F5C', 'memoire', 68, '2019-01-18 09:49:08', 'Droit', 'Master'),
(447, 'L''harmonisation fiscale dans l''espace UEMOA', NULL, 'Miéniansou Fabrice KOFFI', NULL, 2017, 'Français', 'Mémoire', '340 KOF', 'Bibliothèque principale — Droit', 'Dans cette étude nous pouvons dire que l''harmonisation fiscales dans l''espace UEMOA des avancées tant au niveau matériel qu''au niveau institutionnel.', 'harmonisation fiscale espace uemoa', '#6B2D5C', 'memoire', 124, '2019-01-18 10:16:54', 'Droit', 'Master'),
(448, 'Les mécanismes de bprotection des travailleurs migrants en Afrique de l''ouest : Cas du Burkina Faso et la de la Côte d''Ivoire', NULL, 'Secancie Daurine Tatiana KPA', NULL, 2017, 'Français', 'Mémoire', '340 KPA', 'Bibliothèque principale — Droit', 'Ce mémoire nous démontre la manière dont est assurée la protection des travailleurs migrants en Afrique de l''ouest plus précisément au Burkina Faso et en Côte d''Ivoire.', 'mecanisme travailleur migrant afrique ouest', '#101B33', 'memoire', 115, '2019-01-18 10:30:41', 'Droit', 'Master'),
(449, 'Les entravers à l''action en comblément du passif en droit Ohada', NULL, 'Nathanaël N''dah N''dry OKA', NULL, 2018, 'Français', 'Mémoire', '340 OKA', 'Bibliothèque principale — Droit', 'Notre étude démontre la portée,la mise en oeuvre et les conséquences et insuffisances de l''action en comblement du passif.', 'entraves action comblement droit ohada passif', '#1F4E79', 'memoire', 77, '2019-01-18 11:11:19', 'Droit', 'Master'),
(450, 'Code criminel : Annoté 2010', '978-2-89635-285-2', 'COURNOYER GUY, OUIMET GILLES', 'Yvon Blais', 2009, 'Français', 'Codes', NULL, 'Bibliothèque principale', NULL, 'droit penal jurisprudence article', '#7A2E2E', 'livre', 2671, '2019-01-28 10:08:25', NULL, NULL),
(451, 'Code criminel : Annoté 2010', '978-2-89635-285-2', 'COURNOYER GUY, OUIMET GILLES', 'Yvon Blais', 2009, 'Français', 'Codes', '345.71 GUY', 'Bibliothèque principale — Droit', 'Les praticiens, juges et policiers du Québec retrouveront dans le Code criminel annoté Cournoyer-Ouimet un contenu d’une grande qualité, alliant expertise et innovation.

Index', 'droit penal jurisprudence article', '#2E5E4E', 'livre', 2671, '2019-01-28 10:14:53', NULL, NULL),
(452, 'Méthodes statistiques en gestion : Application en management,production,comptabilité,finance et ressources humaines', '978-2-89094-344-5', 'Gérard BAILLARGEON', 'Les éditions SMG', 2008, 'Français', 'statistiques', '310 BAI', 'Bibliothèque principale — Statistique', 'Ce document explique des exercices et fait des démonstrations en statistique.

Index analytique.synthèse des méthodes', 'gestion marketing production relation industrielles sciences comptables', '#5B3A7A', 'livre', 745, '2019-01-28 11:09:39', NULL, NULL),
(453, 'Calcul intégral', '978-2-7616-5441-8', 'Gilles CHARRON, Pierre PARENT', 'Beauchemin chenelière éducation', 2009, 'Français', 'Mathématique', '515.43 CHA', 'Bibliothèque principale — Statistique', 'Ce livre nous les solutions complètes des exercices récapitulatifs et des problèmes de synthèses incluant les solutions réalisées avec le logiciel maple et la calculatrice à affichage graphique.

Idex. Corrigé.Annexes', 'calcul integral integration suite series', '#8A5A00', 'livre', 474, '2019-01-28 13:43:06', NULL, NULL),
(454, 'Microsoft excel 2013 : Fonctions avancées', '978-2-89580-961-6', 'Stella GARDONIO', 'Edition Logitell', 2014, 'Français', 'Informatique', '005.52 GAR', 'Bibliothèque principale — Informatique', 'Index', 'excel words powerpoint fonctions avancees', '#3D4F5C', 'livre', 361, '2019-01-29 12:59:24', NULL, NULL),
(455, 'Microsoft words 2013 : Fonctions de base', '978-2-89738-052-6', 'Stella GARDONIO', 'Logitell inc', 2014, 'Français', 'Informatique', '005.52 GAR', 'Bibliothèque principale — Informatique', 'Index', 'word fonction base fichier selection saisie', '#6B2D5C', 'livre', 397, '2019-01-29 13:13:38', NULL, NULL),
(456, 'Microsoft Word 2013 : Fonctions avancées', '978-2-89738-230-8', 'Stella GARDONIO', 'Logitell inc', 2015, 'Français', 'Informatique', '005.52 GAR', 'Bibliothèque principale — Informatique', 'Index', 'word fichier traitement', '#101B33', 'livre', 361, '2019-01-30 10:26:27', NULL, NULL),
(457, 'Evaluation de la performance du service d''audit interne : Cas de ICM Côte ''Ivoire SA', NULL, 'N''dah Lysiane BINDE', NULL, 2017, 'Français', 'Mémoire', '657 BIN', 'Bibliothèque principale — Comptabilité', 'Ce mémoire nous parle de de la performance du service d''audit interne', 'performance service audit icm sa', '#1F4E79', 'memoire', 93, '2019-02-01 09:25:59', 'Comptabilité', 'Master'),
(458, 'Le crowdfunding comme outil de finanncement et de performance dans les institutions de microfinance', NULL, 'Yanguy Jean Joseph Alex SOUNBA', NULL, 2017, 'Français', 'Mémoire', '658 SOU', 'Bibliothèque principale — Finance', 'Ce mémoire répond aux besoins financiers des pauvres qui sont exclus du système financier traditionnel.', 'crowdfunding financement institution microfinance', '#7A2E2E', 'memoire', 87, '2019-02-01 10:24:22', 'Finance', 'Master'),
(459, 'L''impact des dépenses publiques sur la croissance économique en Côte D''ivoire', NULL, 'Eleornor Gilberte ANON', NULL, 2018, 'Français', 'Mémoire', '330 ANO', 'Bibliothèque principale — Economie', 'Ce mémoire analyse l''avantage qui permet d''étudier le phénomène aussi bien à court et à long terme en une seule étape.', 'impact depenses publique croissance economique', '#2E5E4E', 'memoire', 57, '2019-02-01 10:55:20', 'Economie', 'Master'),
(460, 'Diagnostic et contribution à l''amélioration de la supply chain management : Cas des opérations du service Trucking de APM Terminals Côte d''Ivoire', NULL, 'Bethy Jean Philippe N''GUESSAN', NULL, 2018, 'Français', 'Mémoire', '658.7 NGU', 'Bibliothèque principale — Logistique', 'Ce mémoire diagnostique puis apporte des recommandations en vue d''améliorer la supply chain management des opérations de APM terminals Côte d''Ivoire,entreprise exerçant dans le domaine.', 'diagnostic supply chain management service trucking apm terminals', '#5B3A7A', 'memoire', 106, '2019-02-01 11:47:09', 'Logistique', 'Master'),
(461, 'Microsoft excel 2013 : Fonctions de base', '978-2-89580-958-6', 'Stella GARDONIO', 'Logitell inc', 2014, 'Français', 'Informatique', '005.52 GAR', 'Bibliothèque principale — Informatique', 'Index', 'excel creation mise forme tableau calcul', '#8A5A00', 'livre', 404, '2019-02-04 08:15:15', NULL, NULL),
(462, 'La sante du salarié en droit ivoirien', NULL, 'Ahué Cindy-Isabelle KOFFI', NULL, 2017, 'Français', 'Mémoire', '340 KOF', 'Bibliothèque principale — Droit', 'Ce mémoire nous parles des efforts faites par le législateurs ivoirien et l''Etat et aussi de ces insuffisances .', 'sante salarie droit ivoirien', '#3D4F5C', 'memoire', 83, '2019-02-04 09:01:58', 'Droit', 'Master'),
(463, 'Analyse de l''influence de la gestion du risque de liquidité sur la performance financière des banques en Côte d''Ivoire', NULL, 'Oi Bosson Yves Joel BOSSON', NULL, 2018, 'Français', 'Mémoire', '330 BOS', 'Bibliothèque principale — Economie', 'Ce mémoire nous dit que le risque de la liquidité est le risque pour une banque d''être à un moment donné dans l''incapacité de faire face aux passifs exigibles avec les actifs disponibles et réalisables.', 'gestion liquidite fiance banque', '#6B2D5C', 'memoire', 83, '2019-02-04 09:30:44', 'Economie', 'Master'),
(464, 'L''arbre aux souhaits', '978-2-357-45063-9', 'William FAULKNER', 'Nouveaux Horizons', 2013, 'Français', 'roman', '808.87 FAU', 'Bibliothèque principale — Littérature', 'La veille de son anniversaire, si on monte dans son lit en mettant le pied gauche le premier, et si on retourne son oreiller sens dessus dessous avant de s''endormir, on peut s''attendre à toutes sortes d''aventures merveilleuses.

Bibliogr.', 'americains poesie emouvante', '#101B33', 'livre', 89, '2019-02-04 10:03:19', NULL, NULL),
(465, 'Chroniques martinnes : The martian chronicles', '978-2-357-45355-5', 'Ray BRADBURY', 'Nouveaux Horizons', 2017, 'Français', 'roman', '808.87 BRA', 'Bibliothèque principale — Littérature', 'Bibliogr.', NULL, '#1F4E79', 'livre', 318, '2019-02-04 10:59:34', NULL, NULL),
(466, 'Le magicien d''oz', '978-2-357-45064-6', 'Franck L. BAUM', 'Nouveaux Horizons', NULL, 'Français', 'roman', '808.87 BAU', 'Bibliothèque principale — Littérature', 'Le roman raconte l''histoire de Dorothée, une petite fille orpheline qui habite dans la campagne du Kansas chez son oncle Henry et sa tante Em. Elle s''ennuie souvent dans la petite ferme toute grise, perdue au milieu des plaines, grises elles aussi, et seul son petit chien Toto apporte un peu de gaieté dans sa vie monotone. Cependant, tout change le jour où un cyclone s''abat sur le pays, et emporte avec lui la petite maison dans les airs, Dorothée et Totalisation y compris. Au bout d''un long voyage, la maison atterrit brutalement dans un pays coloré et charmant : le pays des Grignotins, situé à l''est du pays d''Oz. Cependant, la maison a chuté sur quelqu''un : la méchante sorcière de l''Est, qui régnait jusqu''à présent sans partage et sans bonté sur le pays. Seuls ses pieds, chaussés de souliers d''argent, dépassent de sous la maison. Dorothée se saisit des belles chaussures pour remplacer les siennes qui sont fort usées. Les Grignotins remercient vivement la petite fille de les avoir délivrés et la bonne fée du Nord, qui la félicite, lui applique un baiser sur le front. Ce que Dorothée ignore, c''est que les souliers sont magiques, et que la marque du baiser de la sorcière du Nord la protège désormais. Elle veut rentrer au Kansas, et suit le conseil de ses nouveaux amis : elle décide d’aller voir Oz, le Grand et Terrible magicien qui règne sur la Cité d’Émeraude, au centre du pays, pour lui demander de la faire rentrer au Kansas. Pour le rejoindre, rien n''est plus simple : il suffit de suivre une route pavée de briques jaunes.

Bibliogr.', 'aventure feerique humour', '#7A2E2E', 'livre', 188, '2019-02-04 11:41:06', NULL, NULL),
(467, 'La lettre écarlate : The scarlet letter', '978-2-357-45311-1', 'Nathaniel HAWTHORNE, Marie CANAVAGGIA', 'Gallimard', 2016, 'Français', 'roman', '808.87 HAW', 'Bibliothèque principale — Littérature', 'La Lettre écarlate relate l’histoire de Hester Prynne, une jeune femme qui vit dans une communauté puritaine. Le roman s’étend sur sept années de 1842 à 1849. Cette femme est condamnée à porter la lettre A, qui signifie adultère, sur sa poitrine. Elle est accusée d’avoir péché avec un homme de son village et d’avoir gardé leur enfant. Hester Prynne taira le nom de cet homme. Le jour où sa honte est exposée au grand jour devant toute la communauté, elle croise les yeux de son mari dans la foule. Cet homme l’avait abandonnée depuis quelques années afin d’aller vivre avec les Indiens au nom de la science. Il va donc décider de se venger de sa femme. Il se fera appeler Roger Chillingworth et se mettra en quête du père de cet enfant illégitime. Il va découvrir par intuition et observation que le pécheur n’est autre que le jeune révérend Arthur Dimmesdale. Le mari de Hester va donc emménager en tant que médecin chez le pasteur, dont la santé est fragile. Roger Chillingworth va le torturer en l’empoisonnant afin qu’il paye lui aussi pour le péché qu’il à commis.

Bibliogr.', NULL, '#2E5E4E', 'livre', 377, '2019-02-04 16:34:38', NULL, NULL),
(468, 'Ls garanties du contribuable en Côte d''Ivoire', NULL, 'Linda Marie-Thérèse Kuwa KACOUTIE', NULL, 2009, 'Français', 'Mémoire', '340 KAC', 'Bibliothèque principale — Droit fiscal', 'Ce mémoire nous explicite la garantie des contribuables en Côte d''Ivoire.', 'fiscal contentieux garantie contribuable', '#5B3A7A', 'memoire', 106, '2019-02-07 13:50:13', 'Droit fiscal', 'Master'),
(469, 'Fahrenhiet 451', '978-2-357-45312-8', 'Ray BRADBURY', 'Gallimard', 2016, 'Français', 'roman', '808.87 BRA', 'Bibliothèque principale — Littérature', 'Guy Montag est un pompier souriant. Il vit aux États-Unis dans un futur déjà lointain. Il aime son métier : brûler des livres à l''aide de son lance-flamme et du gros réservoir, la Salamandre, qui le suit en opération. En effet, les pompiers n''éteignent plus les incendies, puisque toutes les maisons sont recouvertes d''un enduit ignifugé. Maintenant, ils brûlent ce qui dérange, c’est-à-dire les livres. Un livre se consume à une température d''environ 233 degrés Celsius, soient 451 degrés Fahrenheit. Il vit avec sa femme, Mildred, qui passe ses journées coupée du monde grâce à ses coquilles d''oreilles qui diffusent de la musique légère et des publicités. En dehors de cela, elle passe ses journées dans le salon, à regarder les trois murs transformés en écrans, car c''est là qu''elle retrouve ceux qu''elle appelle « la famille », des personnages de séries à l''eau de rose sans intrigue qui passent leur temps à se disputer, à discuter de tout et de rien mais surtout de rien. Son plaisir suprême, c''est regarder ces programmes en trois dimensions en compagnie de ses amies. Quand Montag rentre du travail, après une nuit de service à la caserne, elle est couchée, les coquilles sur les oreilles, le corps saturé de somnifères. Montag travaille donc de nuit, sous les ordres du capitaine Beatty. Ses camarades et lui partent en opération détruire les maisons de ceux qui se sont rendus coupables de ce délit qu’est la possession de livres. Montag aime voir le pétrole jaillir...', 'transtextualite litterature dystopique litterature japonaise contemporaine light novel arikawa hiro ray bradbury', '#8A5A00', 'livre', 236, '2019-02-08 10:48:24', NULL, NULL),
(470, 'Le deuxième âge de la machine : Travail et prospérité à l''heure de la révolution technologique', '978-2-357-45292-3', 'Erik BRYNJOLFSSON, Andrew MCAFEE', 'Nouveaux Horizons', 2014, 'Français', 'Ouvrage', '670 BRY', 'Bibliothèque principale — Littérature', 'Dans leur ouvrage de Février 2014, les deux professeurs de la business school du MIT livrent leur vision sur les perspectives offertes par les nouvelles technologies. Et ils n’y vont pas avec le dos de la cuillère en annonçant l’entrée une ère nouvelle, qui rompt avec tous les modèles passés : un second âge des machines qui débute quelques 200 ans après la première révolution industrielle. Andrew McAfee a une formule assez parlante pour décrire sa thèse : dans le futur nous allons voir de plus en plus de choses qui ressemblent à de la science-fiction et du moins en moins qui ressemblent à des emplois. Le décor est posé. L’essai regorge d’exemples que je ne citerai pas directement ici mais dont je reparlerai dans de prochains articles. Tous pointent néanmoins dans la même direction : des compétences qu’on a très longtemps pensées l’apanage exclusif des hommes sont en train d’être acquises par des machines. Manipuler des objets fragiles, interagir avec un environnement instable, percevoir le monde, faire preuve de créativité (ou du moins en donner l’illusion)… Pour les deux américains il est clair que la technologie devient capable de choses proprement inimaginables, au point de changer durablement le monde.

Bibliogr.', 'machine emploi numerique robot intelligence artificielle', '#3D4F5C', 'livre', 329, '2019-02-08 11:23:24', NULL, NULL),
(471, 'Gouverner les ports de commerce à l''heure libérale : Regards sur les pays d’Europe du sud', '978-2-271-07654-0', 'Eric FOULQUIER, Christine LAMBERTS', 'CNRS éditions', 2014, 'Français', 'Ouvrage', '330.122 FOU', 'Bibliothèque principale — Economie', 'En 2008, le gouvernement français lance sa réforme de libéralisation des activités portuaires. Celle-ci impose la concession des terminaux au secteur privé et transforme profondément le rôle joué par les anciens ports autonomes dans leur territoire d’insertion. La France s’inscrit ainsi dans un processus de diffusion d’un modèle de gestion portuaire à l’échelle mondiale, initié dans l’Angleterre de Margaret Thatcher ou le Chili des Chicago boys dès le début des années 1980. Ce qui se joue sur les quais depuis trente ans s’inscrit dans un mouvement global de redéfinition du rôle des États dans les affaires économiques du monde. La réflexion proposée dans cet ouvrage est le fruit d’un travail d’enquêtes menées auprès des acteurs entrepreneuriaux et institutionnels, entre 2009 et 2012, dans une dizaine de ports du sud de l’Europe occidentale (France, Italie, Espagne). Cette analyse interdisciplinaire en sciences humaines et sociales propose un éclairage sur les grands principes politiques et économiques ayant conduit à ces transformations et s’interroge sur l’évolution des conditions d’exercice des activités portuaires que l’ère libérale engage.

Bibliogr.', 'communaute gouvernance ports commerce liberalisme', '#6B2D5C', 'livre', 372, '2019-02-08 12:09:25', NULL, NULL),
(472, 'Géographie du littoral de Côte d''Ivoire : Eléments de réflexion pour une politique de gestion intégrée', '978-2-916134-05-5', 'Patrick POTTIER, Kouassi Paul ANOH', 'coopération interuniversitaire', 2008, 'Français', 'Ouvrage', '910 POT', 'Bibliothèque principale — Etude de développement', 'Le littoral de Côte d''Ivoire se développe d''est en ouest sur près de 570 kilomètres de côtes, ce qui en fait l''un des plus étendus des pays de l''Afrique de l''Ouest, juste après après celui du Nigeria. À l''interface entre la terre et la mer, il est de fait original, tant du point de vue de la richesse et de la biodiversité unique de ses milieux naturels (lagune, mangrove, forêt dense humide ou marécageuse, savane), que par l''ampleur et l''intensité des pressions humaines qui s''y exercent (agro-industrie, urbanisation, pêche, tourisme...). Cet ouvrage rassemble en quinze contributions d''universitaires ivoiriens et français une synthèse des connaissances géographiques de cet espace remarquable. Au-delà d''une approche dont le but est d''en éclairer les particularités, la démarche vise également à poser la question des conditions nécessaires d''une future gestion intégrée. Car, à l''image de ce qui se passe à l''échelle du monde depuis plusieurs décennies, son évolution est marquée par des déséquilibres de plus en plus nombreux, des dégradations de plus en plus évidentes, dont les moteurs principaux de changements vont, pour un grand nombre, dans le sens d''une densification de la présence de populations et d''activités et d''une intensification de l''utilisation des ressources du littoral.

Bibliogr.', 'geographie littoral cote ivoire', '#101B33', 'livre', 325, '2019-02-08 13:32:20', NULL, NULL),
(473, 'Le chemin parcouru : Témoignage', '978-2-915236-77-4', 'Ishmael BEAH', 'Nouveaux Horizons', 2008, 'Français', 'Ouvrage', '842 BEA', 'Bibliothèque principale — Littérature', 'Sierra Leone, années 90. II s’appelle Ishmael Beah. Hier encore, c’était un enfant qui jouait à la guerre. Désormais, il la fait. Un jour de 1993, sa vie bascule brusquement dans le chaos. Ishmael a douze ans lorsqu’il quitte son village pour participer dans la ville voisine à un spectacle de jeunes talents. Il ne reverra jamais ses parents. Après des mois d’errance dans un pays ravagé par la guerre, Ishmael Beah tombe avec ses compagnons aux mains de l’armée. Faute de troupes, les deux camps – armée gouvernementale et groupes rebelles – enrôlent de force les enfants des villages capturés. Drogué, privé de tout repère moral ou simplement humain dans un monde qui s’est effondré, Ishmael devient insensible, incapable de réfléchir, transformé en machine à tuer. A quinze ans, grâce à l’UNICEF, il est envoyé dans une mission humanitaire et, avec l’aide des médecins, il va apprendre à se pardonner et à se reconstruire. Ce récit fascinant d’une traversée de l’enfer à l’aube de la vie est une leçon de courage et d’humanité, destinée à devenir un classique de la littérature de guerre.

Bibliogr.', 'chemin parcouru enfant soldat conflit', '#1F4E79', 'livre', 268, '2019-02-11 09:21:52', NULL, NULL),
(474, 'Les determinants de la faiblesse du taux de bancarisation dans la zone UEMOA', NULL, 'N''zian Marc Antoine ADJI', NULL, 2016, 'Français', 'Mémoire', '330 ADJ', 'Bibliothèque principale — Economie', 'Ce mémoire s''inscrit dans le cadre plus général de croissance économique durable.Il porte non seulement sur l''analyse de la marge de bancarisation,mais aussi sur l''analyse des facteurs de la faiblesse du taux de bancarisation à travers la vérification des différents hypothèses.', 'banque monnaie finance zone uemoa', '#7A2E2E', 'memoire', 74, '2019-02-11 09:40:14', 'Economie', 'Master'),
(475, 'Synthèse de probabilistes et outils statistiques compléments sur excel : Methodes statistiques pour les sciences de la gestion et les sciences comptables', '978-2-89094-340-7', 'Gérald BALLARGEON', 'Edituions SMG', 2016, 'Français', 'statistiques', '519 BAL', 'Bibliothèque principale — Statistique', NULL, 'synthese probabilite statistique excel methodes statistiques', '#2E5E4E', 'livre', 84, '2019-02-11 10:14:40', NULL, NULL),
(476, 'Je veux créer mon entreprise : Idée,Projet,entreprise', NULL, 'André KUYO', 'Editions ABC', 2018, 'Français', 'Ouvrage', '658.11 KUY', 'Bibliothèque principale — Gestion de l''entreprise', 'Cet ouvrage donne les idées pour entreprendre c''est à dire comment créer son propre entreprise et aussi connaitre les avantages et les limites.

Bibliogr.', 'idee projet entreprise creation', '#5B3A7A', 'livre', 94, '2019-02-12 10:24:55', NULL, NULL),
(477, 'Healthy cities and urban policy research', '978-0-415-28844-6', 'Takehito TAKANO', 'SPON PRESS', NULL, 'Français', 'Ouvrage', '613 TAK', 'Bibliothèque principale — Medecine', 'Half the world''s population lives in urban areas.The united nations estimates that the urban population of 1995 will have doubled by 2025, it is expected that there will be 33 megacities,20 of them in Asia.Urbanization affects human health in unprecedented ways.Attempting to improve the health of citizens necessitates the development of comprehensive schemes integrating a wide range of factors pertaining to urban issues.

Index', 'healthy cities project urban health health policy urban health services', '#8A5A00', 'livre', 308, '2019-02-12 12:38:04', NULL, NULL),
(478, 'Gouvernance mondiale du football et rapprochement des peuples', NULL, 'Teniloh YEO', NULL, 2018, 'Français', 'Mémoire', '320 YEO', 'Bibliothèque principale — Sciences Politiques', 'Ce mémoire nous inspire sur la gouvernance mondiale du football et le rapprochement des peuples.', 'gouvernance mondiale football peuple', '#3D4F5C', 'memoire', 87, '2019-02-18 12:07:17', 'Sciences Politiques', 'Master'),
(479, 'Exigences en capitaux propres et risques bancaires en Côte d''Ivoire', NULL, 'Akèbié Marie Michelle Victoire GNANBO', NULL, 2018, 'Français', 'Mémoire', '330 GNA', 'Bibliothèque principale — Economie', 'Ce mémoire met en évidence les exigences des capitaux propres et les risques bancaires en Côte d''Ivoire.', 'capitaux risques bancaires finance', '#6B2D5C', 'memoire', 52, '2019-02-18 14:40:32', 'Economie', 'Master'),
(480, 'L''analyse des déterminants de l''épargne domestique dans l''UEMOA', NULL, 'Gérard Jean Martin AVOCANH', NULL, 2018, 'Français', 'Mémoire', '330 AVO', 'Bibliothèque principale — Economie', 'Ce mémoire nous dit que le comportement d''épargne intérieure est influencé positivement par le produit intérieur bruit par habitant,l’investissement,l''espérance de vie à la naissance et le taux d''intérêt débiteur.', 'epargne domestique banque finance uemoa', '#101B33', 'memoire', 67, '2019-02-18 15:09:39', 'Economie', 'Master'),
(481, 'Influence du financement bancaire sur la croissance économique en Côte d''Ivoire', NULL, 'Cedric Emmanuel SAHIRI', NULL, 2019, 'Français', 'Mémoire', '330 SAH', 'Bibliothèque principale — Economie', 'Ce mémoire nous montre l''influence du financement bancaire sur la croissance économie en Côte d''Ivoire et donne aussi des recommandations pour éviter ses influences.', 'finance banque croissance economie', '#1F4E79', 'memoire', 38, '2019-02-18 15:28:33', 'Economie', 'Master'),
(482, 'L''impact de la repression financière sur la concentration bancaire dans l''UEMOA', NULL, 'Ebabla Audrey Marcelle DJADJI', NULL, 2018, 'Français', 'Mémoire', '330 DJA', 'Bibliothèque principale — Economie', 'Ce mémoire analyse l''influence de la répression financière sur la concentration bancaire dans l''UEMOA.', 'repression financiere concentration bancaire uemoa banque', '#7A2E2E', 'memoire', 57, '2019-02-18 15:58:09', 'Economie', 'Master'),
(483, 'Elaboration d''une cartographie des risques operationnels lies au cycle des immobilisations corporelles : Cas de la BICICI', NULL, 'Alphonse Auguste BOBY', NULL, 2016, 'Français', 'Mémoire', '657 BOB', 'Bibliothèque principale — Comptabilité', 'Ce mémoire nous inspire sur la recherche et la valorisation certaine de la continuité et la maîtrise de notre environnement.', 'cartographie risque operationnel immobilisation corporelle bicici', '#2E5E4E', 'memoire', 93, '2019-02-19 08:50:39', 'Comptabilité', 'Master'),
(484, 'Evaluation de la performance de la fonction contrôle de gestion : Cas du fonds d''entretien routier (FER)', NULL, 'Junior Oslin ZAGADOU', NULL, 2018, 'Français', 'Mémoire', '657 ZAG', 'Bibliothèque principale — Comptabilité', 'Ce mémoire permet de comprendre les pratiques de contrôle de gestion dans une entreprise publique et aussi d''évaluer la performance globale du service contrôle de gestion du fer et également de faire ressortir les indicateurs de cette performance ainsi que les caractéristiques du contrôle de gestion.', 'fonction controle entretien routier fonds', '#5B3A7A', 'memoire', 65, '2019-02-19 09:10:31', 'Comptabilité', 'Master'),
(485, 'Evaluation de la performance des activités d''une institution de prévoyance sociale : Cas de lAPS /Koumassi', NULL, 'Marie Edwige BLA', NULL, 2017, 'Français', 'Mémoire', '657 BLA', 'Bibliothèque principale — Comptabilité', 'Ce mémoire nous traduit la performance des activités dans l''agences prévoyance sociale de Koumassi', 'activite institution prevoyance sociale aps', '#8A5A00', 'memoire', 88, '2019-02-19 09:42:51', 'Comptabilité', 'Master'),
(486, 'Perception du dispositif de lutte contre la fraude fiscale par les entreprises ivoiriennes', NULL, 'Ginette GOHI', NULL, 2016, 'Français', 'Mémoire', '657 GOH', 'Bibliothèque principale — Comptabilité', 'Ce mémoire présente la manière dont les entreprises ivoiriennes perçoivent le dispositif de lutte contre fraude fiscale en Côte d''Ivoire.', 'dipositif fraude fiscale entreprise ivoirienne', '#3D4F5C', 'memoire', 60, '2019-02-19 10:03:34', 'Comptabilité', 'Master'),
(487, 'Contribution de l''audit interne a la gestion des risques opérationnels des entreprises non financières : Cas de la SITARAIL', NULL, 'Kousso Flore Nadine ACHI', NULL, 2016, 'Français', 'Mémoire', '657 ACH', 'Bibliothèque principale — Comptabilité', 'Ce mémoire montre l''apport du dispositif de contrôle interne dans la gestion des risques opérationnels de sitarail et apprécie le rôle du dispositif de management des risques dans la maîtrise des risques opérationnels de la SITARAIL.', 'audit interne gestion risque operationnel entreprise finance', '#6B2D5C', 'memoire', 80, '2019-02-19 10:22:30', 'Comptabilité', 'Master'),
(488, 'Impact des événement politiques et du terrorisme sur la volatilité boursière : Cas de l a Côte d''Ivoire', NULL, 'Yann Obouo Mathieu KOUAKOU', NULL, 2016, 'Français', 'Mémoire', '658 KOU', 'Bibliothèque principale — Finance', 'Ce mémoire montre comment le marché réagit à la survenance d’événement inhabituels.', 'politique terrorisme volatilite boursiere cote ivoire', '#101B33', 'memoire', 86, '2019-02-19 10:50:23', 'Finance', 'Master'),
(489, 'Réaction des marchés financiers a l''annonce de distribution de dividendes : Cas de la BRVM', NULL, 'Amoin Carole N''DJORE', NULL, 2016, 'Français', 'Mémoire', '658 NDJ', 'Bibliothèque principale — Finance', 'Ce mémoire nous parle de l''effet du dividende sur le cours de l''action de l''entreprise très crucial pour non seulement la littérature mais aussi pour la régulation et la supervision du marchés des capitaux.', 'marche finance distribution dividende brvm', '#1F4E79', 'memoire', 100, '2019-02-20 08:41:49', 'Finance', 'Master'),
(490, 'Gestion de la trésorerie dans une institution de sécurité sociale : Cas de l''agence de CNPS de Treichville', NULL, 'M''bantchin Murielle OUATTARA', NULL, 2014, 'Français', 'Mémoire', '658 OUA', 'Bibliothèque principale — Finance', 'Les difficultés financières qu''à connue l''organisme ivoirien de sécurité sociale ces dernière années ont contribué à l''éveil des consciences quant à la nécessité d''avoir une autre vision de la gestion des ressources financières.', 'gestion tresor institut securite social agence cnps', '#7A2E2E', 'memoire', 65, '2019-02-20 09:10:45', 'Finance', 'Master'),
(491, 'Effet de la gestion du risque opérationnel sur la performance financière de la société ivoirienne de banque', NULL, 'Armel Freddy Ake ASSEKE', NULL, 2018, 'Français', 'Mémoire', '658 ASS', 'Bibliothèque principale — Finance', 'Les pertes subies par certaines banques internationales ont été à l''origine de l''intérêt accru accordé aux risque opérationnels.', 'gestion risque operationnel finance societe banque', '#2E5E4E', 'memoire', 663, '2019-02-20 09:27:44', 'Finance', 'Master'),
(492, 'Les facteurs explicatifs des risques opérationnels dans la gestion des projets de développement par la BAD', NULL, 'Danielle ASSEKE', NULL, 2017, 'Français', 'Mémoire', '658 ASS', 'Bibliothèque principale — Finance', 'Les risques sont partout et leurs conséquences concernent l''humanité tout entière,le naufrage du titanic ou celui du prestige l''explosion de la navette spatiale challenger la ctastrophe de tchernobyl la faillite de la barings.', 'risque operationnel gestion projet developpement bad', '#5B3A7A', 'memoire', 92, '2019-02-20 10:08:35', 'Finance', 'Master'),
(493, 'L''effet de la relation banque-PME sur le rationnement du crédit bancaire en Côte d''Ivoire', NULL, 'Adaman Ismël SIDIBE', NULL, 2017, 'Français', 'Mémoire', '658 SID', 'Bibliothèque principale — Finance', 'La rigidité des banques envers les PME peut affecter la disponibilité des crédits à cette catégorie d''entreprise et peut aggraver leurs problèmes financiers.', 'relation banque pme ration credit', '#8A5A00', 'memoire', 81, '2019-02-20 11:58:47', 'Finance', 'Master'),
(494, 'La protection des droits du concessionnaire automobile en Côte d''Ivoire', NULL, 'Patrick Silvère OUASSENAN', NULL, 2018, 'Français', 'Mémoire', '340 OUA', 'Bibliothèque principale — Droit', 'Ce mémoire stipule que les cessionnaires automobiles jouissent de mécanismes de protections,ces protections se situent à plusieurs niveaux en premier lieu, en amont dans leurs rapports avec leurs fournisseurs puis en aval dans leurs relations commerciales avec leurs clients et leurs concurrents.', 'protection droit concession automobile', '#3D4F5C', 'memoire', 78, '2019-02-21 08:23:32', 'Droit', 'Master'),
(495, 'L''éfficacité de la législation du travail relative aux risques professionnels en Côte d''Ivoire', NULL, 'Djébo Miryam Awa ZANGO', NULL, 2013, 'Français', 'Mémoire', '340 ZAN', 'Bibliothèque principale — Droit', 'Ce mémoire met en exergue les insuffisances de la législation du travail en Côte d''Ivoire en matière de prévention et les moyens mis en place par la législation ivoirienne afin de maîtriser les risques à leur survenance tout en énonçant à chaque fois la raison pour laquelle ces mécanisme de maîtrise sont finalement efficace de manière partielle.', 'legislation travail risque professionnel', '#6B2D5C', 'memoire', 92, '2019-02-21 09:07:13', 'Droit', 'Master'),
(496, 'Le financement des entreprises par crédit bancaire dans l''espace UEMOA : Aspects juridiques', NULL, 'Kader Stéphane A. COULIBALY', NULL, 2011, 'Français', 'Mémoire', '340 COU', 'Bibliothèque principale — Droit', 'Ce mémoire stipule que le financement par crédit bancaire a connu une évolution fulgurante en passant par la multiplication des opérations de crédit jusqu''à la création d''une discipline qui tire ses ressources en grande partie du droit civil.', 'finance entreprise credit banque uemoa juridique', '#101B33', 'memoire', 110, '2019-02-21 09:40:05', 'Droit', 'Master'),
(497, 'L’efficacité du régime fiscal des investissement en Côte d''Ivoire', NULL, 'Okon Jean-Luc OKON', NULL, 2015, 'Français', 'Mémoire', '340 OKO', 'Bibliothèque principale — Droit', 'Les investissements privés représentent à n''en point douter une ressources vitale pour les économies,conscients de cette réalité les autorités ivoiriennes ont mis en place une série de mesures afin d''encourager les acteurs du secteur privé à s''engager de plus en plus dans les affaires et augmenter ainsi le volume des investissements dans le pays.', 'regime fiscal investissement entreprise', '#1F4E79', 'memoire', 110, '2019-02-21 09:55:14', 'Droit', 'Master'),
(498, 'Le client de la banque et le secret bancaire dans l''UEMOA : Cas de la Côte d''Ivoire', NULL, 'Christian Armand KPAN', NULL, 2016, 'Français', 'Mémoire', '340 KPA', 'Bibliothèque principale — Droit', 'Ce mémoire nous parles du client de la banque et le secret bancaire dans l''uemoa en Côte d''Ivoire.', 'client banque uemoa', '#7A2E2E', 'memoire', 82, '2019-02-21 10:50:19', 'Droit', 'Master'),
(499, 'Le règlement du contentieux bancaire en Côte d''Ivoire', NULL, 'Yves José KOUAME', NULL, 2014, 'Français', 'Mémoire', '340 KOU', 'Bibliothèque principale — Droit', 'Ce mémoire stipule que le traitement des conflits et tiges bancaires passe par l''intervention des modes alternatifs de règlement des conflits principalement la négociation la médiation ou la conciliation mais aussi par un recours au juge étatique et à l''arbitrage institutionnel.', 'reglement contentieux bancaire droit', '#2E5E4E', 'memoire', 100, '2019-02-22 08:04:07', 'Droit', 'Master'),
(500, 'La protection du compte bancaire en droit ivoirien', NULL, 'Kossia Inès Emmanuela KOFFI', NULL, 2017, 'Français', 'Mémoire', '340 KOF', 'Bibliothèque principale — Droit', 'Ce mémoire nous permet de comprendre que la protection du compte bancaire en droit ivoirien inclue autant le banquier que le client respectivement en tant que professionnel répondant à des exigences professionnelles et en tant que propriétaire du compte.', 'protection compte bancaire droit', '#5B3A7A', 'memoire', 91, '2019-02-22 08:34:59', 'Droit', 'Master'),
(501, 'La responsabilité pénale du banquier ivoirien en matière de protection du compte', NULL, 'Ozoua Elodie Maïte AHIDJE', NULL, 2016, 'Français', 'Mémoire', '340 AHI', 'Bibliothèque principale — Droit', 'Ce mémoire nous parle de la responsabilité pénale du banquier ivoirien en matière de protection du compte bancaire.', 'penale banque protection compte', '#8A5A00', 'memoire', 81, '2019-02-22 08:50:34', 'Droit', 'Master'),
(502, 'La protection du réfugiés en Afrique centrale : Cas du Cameroun', NULL, 'Mvogo Minette Marilyn EKOTTO', NULL, 2017, 'Français', 'Mémoire', '340 EKO', 'Bibliothèque principale — Droit', 'En Afrique le nombre de personne ne cesse de progresser,toutes les minutes quelque part dans le monde il y''a une personne au minimum qui devient réfugie ou qui demande l’asile.', 'protection regugie afrique centrale', '#3D4F5C', 'memoire', 98, '2019-02-22 09:17:26', 'Droit', 'Master'),
(503, 'La protection du salarié par l''inspecteur du travail t des lois sociales en Côte d''Ivoire', NULL, 'Larissa Laurelle KANGAH', NULL, 2016, 'Français', 'Non classé', NULL, 'Bibliothèque principale', NULL, NULL, '#6B2D5C', 'livre', NULL, '2019-02-22 09:29:42', NULL, NULL),
(504, 'La protection du salarié par l''inspecteur du travail t des lois sociales en Côte d''Ivoire', NULL, 'Larissa Laurelle KANGAH', NULL, 2016, 'Français', 'Mémoire', '340 KAN', 'Bibliothèque principale — Droit', 'Le respect des lois est au cœur de toute société saine et constitue la base du développement social,en effet l''inspection du travail de par ses attributions est appelée à jouer un rôle essentiel dans le développement économique et social d''un Etat.', 'salaire inspecteur travail lois sociales', '#101B33', 'memoire', 161, '2019-02-22 10:10:52', 'Droit', 'Master'),
(505, 'La clause de non concurrence dans les relations de travail en droit ivoirien', NULL, 'Mireille Andrée AYENON', NULL, 2018, 'Français', 'Mémoire', '340 AYE', 'Bibliothèque principale — Droit', 'Ce mémoire nous dit que la clause de non-concurrence insérée dans un contrat de travail constitue un instrument fondé sur la protection de l’entreprise.', 'clause relation travail droit ivoirien', '#1F4E79', 'memoire', 100, '2019-02-22 10:20:55', 'Droit', 'Master'),
(506, 'L''impact du contrôle fiscal sur le rendement de l''impôt au titre des années 2012 à 2014 Côte d''Ivoire', NULL, 'Akoua Benedicte BENDE', NULL, 2016, 'Français', 'Mémoire', '340 BEN', 'Bibliothèque principale — Droit', 'Les contrôles effectués ont relevé de nombreux cas de fraude qui ont abouti à des redressement des contribuables, ce qui a permis de recueillir les réactions des contribuables face aux mesures prises notamment en matière de d.élivrance de la facture normalisée', 'controle fiscal rendement impot', '#7A2E2E', 'memoire', 74, '2019-02-22 10:34:13', 'Droit', 'Master'),
(507, 'Les droits de l''usufruitier en droit des associés commerciales OHADA', NULL, 'Nancy Georgia Elisabeth-Marie AMESSAN', NULL, 2018, 'Français', 'Mémoire', '340 AME', 'Bibliothèque principale — Droit', 'Le démembre de propriété de parts sociales ou d''actions entre un usufruitier et un nu propriétaire est rendu possible par l''AUSCGIE qui prévoit également une répartition des pouvoirs entre deux.', 'droit usufruitier societe commerciale ohada', '#2E5E4E', 'memoire', 108, '2019-02-25 09:33:41', 'Droit', 'Master'),
(508, 'Méthodes des sciences sociales', '2247041138', 'Madeleine GRAWITZ', 'Dalloz', 2015, 'Français', 'Ouvrage', NULL, 'Bibliothèque principale', 'Résumé Les sciences sociales, par opposition aux sciences dites « dures », ont souffert de l''instabilité de la méthodologie, de la recherche constante de la meilleure façon d''appréhender leur terrain d''étude : l''homme, le corps social. Après une rapide histoire des sciences, l''ouvrage aborde les diverses sciences sociales, les problèmes qu''elles soulèvent (qualitatif, quantitatif, clinique, expérimental, etc...), les diverses méthodes (fonctionnalisme, systématisme, etc ;) proposées pour l''étude des faits sociaux, les instruments techniques dont disposent les chercheurs : techniques vivantes (interview, tests), techniques documentaires (analyse de contenu). Une part importante est consacrée aux divers types d''enquêtes et précautions à prendre à chacune de leurs étapes. Enfin sont abordés les moyens d''intervention pour prévenir ou tenter de résoudre les conflits.

Bibliogr.', 'technique recherche evolution sciences etude', '#5B3A7A', 'livre', 989, '2019-04-15 15:56:20', NULL, NULL),
(509, 'Méthodes des sciences sociales', '2247041138', 'Madeleine GRAWITZ', 'Dalloz', 2015, 'Français', 'Ouvrage', NULL, 'Bibliothèque principale', 'Résumé Les sciences sociales, par opposition aux sciences dites « dures », ont souffert de l''instabilité de la méthodologie, de la recherche constante de la meilleure façon d''appréhender leur terrain d''étude : l''homme, le corps social. Après une rapide histoire des sciences, l''ouvrage aborde les diverses sciences sociales, les problèmes qu''elles soulèvent (qualitatif, quantitatif, clinique, expérimental, etc...), les diverses méthodes (fonctionnalisme, systématisme, etc ;) proposées pour l''étude des faits sociaux, les instruments techniques dont disposent les chercheurs : techniques vivantes (interview, tests), techniques documentaires (analyse de contenu). Une part importante est consacrée aux divers types d''enquêtes et précautions à prendre à chacune de leurs étapes. Enfin sont abordés les moyens d''intervention pour prévenir ou tenter de résoudre les conflits.

Bibliogr.', 'technique recherche evolution sciences etude', '#8A5A00', 'livre', 989, '2019-04-15 15:56:27', NULL, NULL),
(510, 'Méthodes des sciences sociales', '2247041138', 'Madeleine GRAWITZ', NULL, 2015, 'Français', 'Ouvrage', '300.4 GRA', 'Bibliothèque principale — Encyclopédie', 'Résumé Les sciences sociales, par opposition aux sciences dites « dures », ont souffert de l''instabilité de la méthodologie, de la recherche constante de la meilleure façon d''appréhender leur terrain d''étude : l''homme, le corps social. Après une rapide histoire des sciences, l''ouvrage aborde les diverses sciences sociales, les problèmes qu''elles soulèvent (qualitatif, quantitatif, clinique, expérimental, etc...), les diverses méthodes (fonctionnalisme, systématisme, etc ;) proposées pour l''étude des faits sociaux, les instruments techniques dont disposent les chercheurs : techniques vivantes (interview, tests), techniques documentaires (analyse de contenu). Une part importante est consacrée aux divers types d''enquêtes et précautions à prendre à chacune de leurs étapes. Enfin sont abordés les moyens d''intervention pour prévenir ou tenter de résoudre les conflits.

Bibliogr.Tab', 'technique recherche evolution sciences etude', '#3D4F5C', 'livre', 989, '2019-04-15 15:57:53', NULL, NULL),
(511, 'Prendre des notes vite et bien : Vie professionnelle', '978-2-10-053530-9', 'Gérard HOFFBECK, Jacques WALTER', 'Dunod', 2013, 'Français', 'Ouvrage', '001.1 HOF', 'Bibliothèque principale — Littérature', 'Comment dégager les points importants d''un cours ou d''une conférence quand l''orateur parle vite ? Comment ne rien oublier lors d''une réunion où les participants s''expriment en même temps ? Comment tout noter en menant un entretien ? Comment regrouper les informations utiles avant de rédiger une note de synthèse ? Autant de situations différentes auxquelles les auteurs de ce guide pratique vous préparent en vous donnant méthodes et conseils. Que vous soyez étudiant ou professionnel, prendre des notes, cela s''apprend ! Cette troisième édition met l''accent sur l''enseignement de la prise de notes pour les formateurs. Vous aimerez aussi.

Bibliogr.', 'enseignement vie professionnelle efficacite travail note', '#6B2D5C', 'livre', 135, '2019-04-15 16:44:23', NULL, NULL),
(512, 'La boite à outils de l’efficacité professionnelle', '978-2-10-074349-0', 'Pascal BELORGEY', 'Dunod', 2017, 'Français', 'Ouvrage', NULL, 'Bibliothèque principale', 'Un guide pour apprendre à développer les outils nécessaires pour améliorer son efficacité professionnelle : gérer son temps, piloter sa carrière, traiter l''information, maintenir son équilibre, travailler ensemble.

Bibliogr.Webogr.', 'objectif efficacite profession outil', '#101B33', 'livre', 191, '2019-04-17 11:03:48', NULL, NULL),
(513, 'La boite à outils de l’efficacité professionnelle', '978-2-10-074349-0', 'Pascal BELORGEY', NULL, 2017, 'Français', 'Ouvrage', '001 BEL', 'Bibliothèque principale — Généralité', 'Un guide pour apprendre à développer les outils nécessaires pour améliorer son efficacité professionnelle : gérer son temps, piloter sa carrière, traiter l''information, maintenir son équilibre, travailler ensemble.

Bibliogr.Webogr.', 'objectif efficacite profession outil', '#1F4E79', 'livre', 191, '2019-04-17 11:05:56', NULL, NULL),
(514, 'La boite à outils de la gestion du temps', '978-2-10-077631-3', 'Pascal BELORGEY', 'Dunod', 2019, 'Français', 'Ouvrage', '001 BEL', 'Bibliothèque principale — Littérature', 'Par où commencer ? Comment bien s’organiser ? Comment gagner du temps et être plus productif ? Comment clarifier les priorités ? Comment gérer la surcharge de travail, les sollicitations et les urgences ? Comment optimiser le temps passé en réunion ? Comment trouver un fonctionnement efficace qui convienne à sa propre personnalité ? Découvrez 71 outils et méthodes de gestion du temps pour savoir anticiper, s’adapter et être réactif. Chaque outil est traité de manière visuelle et pragmatique sur 2 ou 4 pages. L’essentiel en anglais et en français, l’objectif et le contexte d’utilisation vous permettent de repérer rapidement les outils qui correspondent à vos besoins actuels. Les étapes de mise en oeuvre, les conseils méthodologiques, les avantages et limites facilitent leur appropriation. Plusieurs outils sont enrichis d’exemples concrets, de témoignages vidéo ou de fiches pratiques à télécharger. Les dossiers sont introduits par des contes originaux de l’auteur. La gestion du temps est une spirale vertueuse : le fil que vous choisirez de tirer vous mènera là où vous aurez choisi d’aller.

Bibliogr.Web', 'metier competences gestion temps developpement personnel', '#7A2E2E', 'livre', 198, '2019-04-17 11:33:59', NULL, NULL),
(515, 'Apprendre à rédiger', '978-2-290-10879-6', 'Pascale MATTEÏ', 'LIBRIO', 2015, 'Français', 'Ouvrage', '001 MAT', 'Bibliothèque principale — Généralité', 'Exprimer ses idées, organiser un brouillon, éviter les erreurs d''expression et ponctuer correctement sa copie... En dix-sept sujets types de rédaction, du commentaire de texte à la parodie en passant pas le rapport de stage, ce guide propose des exemples concrets de sujets corrigés, et de précieux conseils pour respecter certains codes de présentation et appliquer les recettes qui retiendront l''attention du correcteur.

Bibliogr.', 'apprendre rediger savoir explication', '#2E5E4E', 'livre', 103, '2019-04-17 12:28:46', NULL, NULL),
(516, 'Réussir des comptes rendus : Prise de notes,rédaction du plan,présentation', '978-2-212-56686-4', 'Michelle FAYET', 'EYROLLES', 2016, 'Français', 'Ouvrage', '001 FAY', 'Bibliothèque principale — Littérature', 'Renforcez l''impact de vos comptes rendus Cinq types de comptes rendus, accompagnés de leurs méthodologies spécifiques, à adapter selon vos besoins Des conseils clairs et précis concernant la prise de notes, le plan, le style, le vocabulaire, la présentation... Des exemples éclairants L''art du compte rendu est une des clés de l''efficacité professionnelle mais savoir rédiger des comptes rendus de qualité, ce n''est pas si simple ! Bien sûr, il faut posséder une bonne capacité d''écoute, privilégier l''objectivité, et avoir un bon esprit de synthèse. Il faut aussi agir avec méthode et savoir s''adapter au contexte. En vous donnant les repères méthodologiques nécessaires, ce guide facilitera votre tâche rédactionnelle et vous aidera à établir des documents utiles et percutants.

Bibliogr.', 'plan note presentation compte rendu', '#5B3A7A', 'livre', 134, '2019-04-18 08:19:31', NULL, NULL),
(517, 'Droits fonciers des femmes et des cadets sociaux en côte d''ivoire : Cellue de suivi et d''analyse de la mise en oeuvre de la loi sur le foncier rural', '978-2-343-15394-0', 'Anonyme', 'Harmattan', 2018, 'Français', 'Ouvrage', '349 DRO', 'Bibliothèque principale — Droit', 'Ce document relate les faits du séminaire-ateliers tenu à Grand-Bassam du 20 au 21 avril 2017 qui avait pour objectif d''identifier les dispositions,existantes ou à adopter,pour améliorer la sécurisation des droits fonciers des femmes et des cadets sociaux en milieu rural.', 'droit foncier rural loi femmes cadets sociaux', '#8A5A00', 'livre', 187, '2019-10-01 10:52:31', NULL, NULL),
(518, 'Chimie générale', '978-2-357-45228-2', 'MC QUARRIE, ROCK, GALLOGLY', 'Nouveaux Horizons', 2012, 'Français', 'Ouvrage', '541 MCQ', 'Bibliothèque principale — Chimie', 'Tout étudiant en sciences, quelle que soit l''orientation qu''il a choisie (chimie, biologie, médecine, pharmacie,...), a besoin d''une base solide en chimie générale. Tel est l''objectif de ce grand classique de la chimie qui est non seulement très complet mais de surcroît parfaitement actualisé. Sa conception, remarquablement pédagogique, concrète et pratique, permet l''étude et la maîtrise de la discipline par des étudiants sans connaissance préalable. Les illustrations en quatre couleurs rendent la lecture très agréable et divers interchapitres judicieusement positionnés montrent, par des exemples d''actualité, l''imbrication permanente de la chimie générale dans la vie de tous les jours. Chaque chapitre est suivi d''une série de problèmes. Les solutions des problèmes-types sont données en annexe. Un index extrêmement complet permet au lecteur d''exploiter au mieux les informations exhaustives de ce magnifique traité.

Bibliogr.Annexes', 'chimie atome carbone dioxyde molecule', '#3D4F5C', 'livre', 1099, '2019-10-01 12:38:36', NULL, NULL),
(519, 'Terre : Portrait d''une planète', '978-2-357-45253-4', 'Stephen MARSHAK', 'Nouveaux Horizons', 2014, 'Français', 'Non classé', '525 MAR', 'Bibliothèque principale — Etude de développement', 'Pédagogique et richement illustré, Terre, Portrait d''une planète permet de comprendre l''origine de la Terre, la diversité de ses ressources et de ses paysages, mais aussi de retracer son passé et de mieux appréhender les défis à venir pour la planète. Chaque chapitre s''articule autour de deux théories-clef qui ont émergé en sciences de la Terre au XXème siècle, c''est-à-dire la tectonique des plaques et le concept de système Terre caractérisé par des interactions complexes entre le milieu physique et la vie. Le lecteur est également invité à se poser des questions (Géopuzzle) et à faire des liens avec sa vie de tous les jours. L''ouvrage permet aussi d''aller plus loin pour ceux qui désirent approfondir certaines notions, grâce à de nombreux encadrés thématiques. Terre, Portrait d''une planète est une référence inédite en français, il se démarque des autres ouvrages par son approche didactique et la présence de centaines d''illustrations issues du monde entier et de nombreux schémas et graphiques explicatifs. La quatrième édition américaine a fait l''objet d''une mise à jour minutieuse de la part de son auteur. Il traite ainsi de catastrophes naturelles récentes (comme le séisme qui a durement affecté Haïti en 2010, ou encore le tsunami et l''accident nucléaire qui ont frappé le Japon en mars 2011). Il intègre également une présentation des enjeux liés à l''exploitation du gaz de schiste.

Bibliogr.Annexes', 'terre planete science emergence', '#6B2D5C', 'livre', 819, '2019-10-02 11:06:26', NULL, NULL),
(520, 'Droit de l''environnement : Tout en un', '978-2-369-94042-5', 'Akissi Nativité Epse Kouadjané N''GUESSAN', 'Loidici', 2019, 'Français', 'Codes', '344.046 NGU', 'Bibliothèque principale — Droit', 'Ce document dénommé tout en un est un document qui facilite l''exploitation des lois,décrets,arrêtés,règlements,conventions internationales.', 'loi decret arrete reglement article', '#101B33', 'livre', 612, '2019-11-06 08:21:44', NULL, NULL),
(521, 'Droit bancaire : Tout en un', '979-1-09-083590-0', 'Akissi Nativité Epse Kouadjané N''GUESSAN', 'Loidici', 2019, 'Français', 'Codes', '346.08 NGU', 'Bibliothèque principale — Droit', 'Ce document facilite est un recueils de vingt texte de lois pour faciliter leur exploitation', 'code loi banque reglementation', '#1F4E79', 'livre', 392, '2019-11-06 09:07:18', NULL, NULL),
(522, 'Droit des sociétés et autres groupements : Tout en un', '978-2-369-94039-5', 'Akissi Nativité Epse Kouadjané N''GUESSAN', NULL, 2019, 'Français', 'Codes', '346.07 NGU', 'Bibliothèque principale — Droit', 'Ce document nous parle des lois et des réglementations en droit ivoirien.', 'societe commerce decret loi arret', '#7A2E2E', 'livre', 568, '2019-11-06 10:27:34', NULL, NULL),
(523, 'Droit maritime et portuaire : Tout en un', '978-2-369-94038-8', 'Akissi Nativité Epse Kouadjané N''GUESSAN', 'Loici', 2019, 'Français', 'Codes', NULL, 'Bibliothèque principale', 'Ce code nous parle du droit maritime et portuaire de la Côte d''Ivoire.', 'maritime portuaire droit mer port ivoirien', '#2E5E4E', 'livre', 799, '2019-11-06 11:35:13', NULL, NULL),
(524, 'Droit maritime et portuaire : Tout en un', '978-2-369-94038-8', 'Akissi Nativité Epse Kouadjané N''GUESSAN', 'Loidici', 2019, 'Français', 'Codes', '341.45 NGU', 'Bibliothèque principale — Droit', 'Ce code nous parle du droit maritime et portuaire de la Côte d''Ivoire.', 'maritime portuaire droit mer port ivoirien', '#5B3A7A', 'livre', 799, '2019-11-06 11:37:58', NULL, NULL),
(525, 'Droit foncier : Tout en un', '978-2-369-94006-7', 'Akissi Nativité Epse Kouadjané N''GUESSAN', 'Loidici', 2019, 'Français', 'Codes', '349 NGU', 'Bibliothèque principale — Droit', 'Ce document résume tout sur les lois et réglementations du droit foncier', 'droit foncier lotissement construire domaine public', '#8A5A00', 'livre', 664, '2019-11-07 08:00:59', NULL, NULL),
(526, 'Droit penal : Tout en un', '979-1-09-083563-4', 'Akissi Nativité Epse Kouadjané N''GUESSAN', 'Loici', 2019, 'Français', 'Codes', '345 NGU', 'Bibliothèque principale — Droit pénal', 'Ce document résume le code pénal international', 'droit penal code penal procedure penal', '#3D4F5C', 'livre', 800, '2019-11-07 08:26:39', NULL, NULL),
(527, 'Droit des affaires : Tout en un', '979-1-09-083565-8', 'Akissi Nativité Epse Kouadjané N''GUESSAN', 'Loidici', 2019, 'Français', 'Codes', NULL, 'Bibliothèque principale', 'Ce document résume le code du droit des affaires ivoirien', NULL, '#6B2D5C', 'livre', 848, '2019-11-07 08:37:49', NULL, NULL),
(528, 'Droit des affaires : Tout en un', '979-1-09-083565-8', 'Akissi Nativité Epse Kouadjané N''GUESSAN', 'Loidici', 2019, 'Français', 'Codes', '346.07 NGU', 'Bibliothèque principale — Droit', 'Ce document résume le code du droit des affaires ivoirien', 'droit commercial societe commerciale droit affares', '#101B33', 'livre', 848, '2019-11-07 08:43:25', NULL, NULL),
(529, 'Droit civil : Tout en un', '979-1-09-083564-1', 'Akissi Nativité Epse Kouadjané N''GUESSAN', 'Loidici', 2019, 'Français', 'Codes', '347NGU', 'Bibliothèque principale — Droit civil', 'Ce document expose les lois et reglementations en droit civil ivoirien', 'code procedure civile droit social droit administrative', '#1F4E79', 'livre', 628, '2019-11-07 09:09:49', NULL, NULL),
(530, 'Droit social : Tout en un', '979-1-09-083562-7', 'Akissi Nativité Epse Kouadjané N''GUESSAN', 'Loidici', 2019, 'Français', 'Codes', '344 NGU', 'Bibliothèque principale — Droit civil', NULL, 'code travail contrat droit social', '#7A2E2E', 'livre', 696, '2019-11-07 09:25:30', NULL, NULL),
(531, 'Droit des assurances : tout en un', '978-2-369-94010-4', 'Akissi Nativité Epse Kouadjané N''GUESSAN', 'Loidici', 2019, 'Français', 'Codes', '346.08 NGU', 'Bibliothèque principale — Droit', 'ce document expose sur le droit des assurances en côte dIvoire', 'assurance traite code cima traite cima', '#2E5E4E', 'livre', 523, '2019-11-07 09:42:54', NULL, NULL),
(532, 'Comptabilité générale : Cours et sujets d''examen', '978-2-84487-617-1', 'Diakariya DOUMBIA', 'NEI CEDA', 2018, 'Français', 'Ouvrage', '657 DOU', 'Bibliothèque principale — Comptabilité', 'A travers cet ouvrage, M. Doumbia se propose de faciliter la mise en application de ce référentiel du Système comptable de l’Organisation pour l’Harmonisation en Afrique du Droit des Affaires (OHADA), destiné à toutes les entreprises, à l’exception des banques, des établissements financiers et des assurances. Ce manuel représente pour lui, sa modeste contribution à la vulgarisation de la comptabilité. Dans ce livre, l’auteur traite des questions d’opérations courantes et spécifiques, des méthodes d’évaluation et de la présentation des états financiers. En tant qu’enseignant et pédagogue, il préconise également le livre aux élèves, étudiants, les enseignants et les professionnels de la comptabilité, afin de mieux maîtriser la pratique comptable grâce aux nombreux exercices, études de cas et sujets d’examens proposés. Le Système comptable ouest africain (SYSCOA), qui s’était inspiré du projet de l’Acte Uniforme de l’OHADA portant organisation et harmonisation des comptabilités des entreprises dans l’espace OHADA, est entré en application dans les Etats de l’Union économique et monétaire (UEMOA) depuis le 1er janvier 1998. Le 26 janvier 2017, le Conseil des ministres de l’OHADA a adopté à l’unanimité l’acte uniforme relatif au droit comptable et à l’information financière, acte qui révise certains points du SYSCOHADA. Depuis le 1er janvier 2018, le document est entré en vigueur pour les comptes personnels des entités et le 1er janvier 2019 pour les comptes consolidés, les comptes combinés et les états financiers selon les normes IFRS. Il concerne essentiellement les questions d’évaluation et de comptabilisation des opérations spécifiques, du plan comptable, de la présentation des états financiers et des notes liées à ces états, apprend-t-on.

Index', 'comptabilite generale', '#5B3A7A', 'livre', 639, '2019-11-12 08:59:00', NULL, NULL),
(533, 'Le praticien : SYSCOHADA', '978-2-912221-23-0', 'Oumar SAMBE, Mamadou Ibra DIALLO', 'Editions comptables et juriques', 2017, 'Français', 'Ouvrage', '657SAM', 'Bibliothèque principale — Comptabilité', 'LE PRATICIEN COMPTABLE SYSCOHADA 4éme Edition vous permet de tout savoir sur la révision de l''Acte uniforme relatif au droit comptable et à l''information financière (AUDCIF) et son annexe le Système comptable OHADA (SYSCOHADA).

Index', 'comptabilite systeme comptable ohada syscohada', '#8A5A00', 'livre', 1346, '2019-11-12 09:48:03', NULL, NULL),
(534, 'Droit civil : Les personnes', '978-2-917487-16-7', 'Anne-Marie Hortense ASSI-ESSO', 'IUBA', 2019, 'Français', 'Ouvrage', '346.01 ASS', 'Bibliothèque principale — Droit civil', 'Depuis la dernière édition du précis ,le droit des personnes s''est retrouvé au cœur de l''actualité juridique avec l''adoption de textes nouveaux.L''inflation des textes applicables a rendu nécessaire la mise à jour de cet ouvrage.de plus avec la reforme L.M.D la rédaction des nouveaux précis de droit civil a été accompagnée des ouvrages comportant des exercices pratiques et leurs corrigés.', 'droit civil droit personnes', '#3D4F5C', 'livre', 567, '2019-11-12 10:52:10', NULL, NULL),
(535, 'Droit constitutionnel : Tome I', '978-2-363-50090-8', 'Hubert OULAYE', 'Editions ABC', 2019, 'Français', 'Ouvrage', '342 OUL', 'Bibliothèque principale — Droit constitutionnel', 'Cet ouvrage de Hubert OULAYE parle de la constitution ivoirienne et ses lois en théorie générale

Bibliogr.', 'constitution loi droit', '#6B2D5C', 'livre', 312, '2019-11-12 11:45:37', NULL, NULL),
(536, 'Code de la famille', '978-2-918466-10-9', 'Anonyme', 'CNDJ', 2019, 'Français', 'Codes', '346.015 COD', 'Bibliothèque principale — Droit', 'Ce document explique le droit de la famille dans le mariage et dans la succession', 'code famille succession', '#101B33', 'livre', 423, '2019-11-13 08:38:00', NULL, NULL),
(537, 'Droit constitutionnel : Les régimes politique', '978-2-363-50090-8', 'Hubert OULAYE', 'Editions ABC', 2019, 'Français', 'Ouvrage', '342 OUL', 'Bibliothèque principale — Droit constitutionnel', NULL, 'constitution regime politique loi', '#1F4E79', 'livre', 577, '2019-11-13 09:00:06', NULL, NULL),
(538, 'Les grands arrêts de la jurisprudence administrative ivoirienne', '978-2-918466-07-9', 'Djézou Martin BLEOU', 'CNDJ', 2012, 'Français', 'Ouvrage', '342.06 BLE', 'Bibliothèque principale — Droit', 'L’ouvrage Les Grands Arrêts de la Jurisprudence Administrative ivoirienne comprend, comme son nom l’indique, les arrêts les plus illustres ayant façonnés le droit administratif ivoirien.', 'droit administratif jurisprudence re 769 pertoires responsabilite 769', '#7A2E2E', 'livre', 484, '2019-11-13 09:27:11', NULL, NULL),
(539, 'Statut des rois et chefs traditionnels', NULL, 'Anonyme', 'CNDJ', 2018, 'Français', 'Codes', '342 STA', 'Bibliothèque principale — Droit constitutionnel', NULL, NULL, '#2E5E4E', 'livre', 33, '2019-11-13 10:24:09', NULL, NULL);
INSERT INTO _xl_notices (pmb_id, titre, isbn, auteur, editeur, annee, langue, categorie, cote, localisation, resume, mots_cles, couleur, type_document, nb_pages, date_ajout, filiere, cycle) VALUES
(540, 'Code des biens et des obligations', '97829184660301', 'Anonyme', 'CNDJ', 2006, 'Français', 'Codes', '346 COD', 'Bibliothèque principale — Droit', 'Le Code des biens et des obligations est constitué des livres deuxième et troisième du Code Civil ivoirien (subdivisé en deux Codes). Le Code des biens et des obligations va régir le régime juridique des biens, l’acquisition et la modification de la propriété.', NULL, '#5B3A7A', 'livre', 222, '2019-11-13 12:11:32', NULL, NULL),
(541, 'Régime juridique de la presse et régime juridique de la communication audiovisuelle Côte dIvoire', NULL, 'Anonyme', 'CNDJ', 2018, 'Français', 'Codes', '342 REG', 'Bibliothèque principale — Droit', 'Le Régime juridique de la Presse est un texte de loi ayant pour objet de réglementer le secteur de la presse en Côte d’Ivoire. Il s’agit d’apporter des règles juridiques relative à la création d’établissement presse, au traitement, à la publication d’informations, etc.', 'regime presse communication audivisuelle', '#8A5A00', 'livre', 192, '2019-11-13 14:47:00', NULL, NULL),
(542, 'Acte uniforme relatif au droit des sociétés coopératives', '978-2-918466-22-2', 'Anonyme', 'CNDJ', 2018, 'Français', 'Codes', '346.11 ACT', 'Bibliothèque principale — Droit', 'En abrégé AUSCOOP, a pour objet d''harmoniser dans l’espace OHADA, les règles relatives aux sociétés à caractère commerciales dites sociétés ... * Pour connaître les derniers tarifs et la disponibilité, consultez le site Web. Les images peuvent être soumises à des droits d''auteur', 'acte uniforme societe cooperative', '#3D4F5C', 'livre', 139, '2019-11-13 15:01:12', NULL, NULL),
(547, 'Investissement direct étranger et diversification économique dans la zone UEMOA', NULL, 'Marie Yolande TIAPANI', NULL, 2019, 'Français', 'Mémoire', '330 TIA', 'Bibliothèque principale — Mémoires', 'L''objet de ce mémoire est d''analyser les effets des IDE dans le processus de diversification économique dans la zone UEMOA sur la période 1995-2015.Il a un recours à un modèle de panel dynamique de Longmore,Jaupart et Carzolla(2014). Cet modèle a permis de montrer l''impact positif de l''investissement direct étranger sur la diversification économique dans la zone UEMOA. Ainsi il recommande de promouvoir une réforme de l''administration fiscale afin d''encourager l''afflux des IDE dans les pays de l''UEMOA, mais aussi orienter les IDE vers les secteurs d''activités extractives.', 'ide diversification economique investissement', '#2E5E4E', 'memoire', 87, '2020-11-25 09:45:39', 'Non précisée', 'Master'),
(548, 'Effet du développement financier sur la sécurité alimentaire dans les pays UEMOA', NULL, 'Amouchi Abel J. N''CHO', NULL, 2018, 'Français', 'Mémoire', '330 NCH', 'Bibliothèque principale — Economie', 'Cette étude,analyse les effets du développement financier sur la sécurité alimentaire dans l''UEMOA. Pour ce faire,elle utilise des données annuelles couvrant la période 1990 à 2017 pour sept pays de l''UEMOA à l''exception de la Guinée Bissau pour manque de données. La technique d''estimation des Pool Mean Group (PMG)développée par Pesaran et al (1999)a été retenue dans cette étude après plusieurs tests. les résultats de l''étude révèlent tout d''abord le crédit au secteur privé a un effet négatif sur la sécurité alimentaire dans l''UEMOA. Ensuite, la liquidité de l''économie a un effet négatif sur la sécurité alimentaire dans l''UEMOA.Et enfin,la croissance économique agit positivement sur la sécurité alimentaire dans l''UEMOA. Ces résultats doivent interpeller les autorités monétaires sur le rôle que joue la finance dans la lutte contre la sécurité alimentaire .', 'developpement financier securite alimentaire uemoa pool mean grop', '#5B3A7A', 'memoire', 75, '2020-11-25 10:56:16', 'Economie', 'Master'),
(549, 'Les effets de structure de marché bancaire sur le coût du crédit dans l''Union Economique et Monétaire Ouest-Africaine(UEMOA)', NULL, 'Aïsseta GUIRA', NULL, 2019, 'Français', 'Non classé', '330 GUI', 'Bibliothèque principale — Economie', 'L''objectif de ce mémoire est de tester empiriquement les effets de la structure du marché bancaire sur le coût du crédit dans la zone UEMOA sur la période 1996-2017.L''étude porte sur les pays de l''UEMOA excepté la Guinée-Bissau du fait de l''absence de séries suffisamment longues.Pour mener à bien notre étude, nous avons opté pour la méthode des moindres carrés ordinaires entièrement modifiés(FMOLS)mise en oeuvre respectivement par Philips et Hansen (1990)et Philips(1995).Au total,les résultats indiquent que le ratio de concentration du marché bancaire a un double effet sur le coût du crédit.Le ration de concentration augmente dans un premier temps le coût du crédit et dans un second temps,le fait baisser après avoir atteint un seuil de 70%.En outre, l''offre de crédit,le niveau d''inflation contribuent à faire baisser le coût du crédit tandis que le taux du marché monétaire augmente le coût du crédit.En termes d''implication de politique de politique économique suggère la mise en place de politique de promotion de la concurrence,notamment contre les ententes illicites et abus de position dominante.En outre,les autorités monétaires devraient réduire le taux d''intérêt directeur afin de faciliter l''octroi de crédit des banques.

Bibliogr.;Annexe', 'structure marche concentration bancaire cout credit fmols uemoa', '#8A5A00', 'livre', 48, '2020-11-25 12:13:06', NULL, NULL),
(550, 'Les déterminants du financement bancaire des sociétés coopératives de la filière anacarde', NULL, 'Gueguiyani Ousmane SORO', NULL, 2020, 'Français', 'Mémoire', '658 SOR', 'Bibliothèque principale — Finance', 'L''objectif principal de cette recherche,est d''examiner les déterminants les plus pertinents du financement bancaire des coopératives.Pour atteindre cet objectif,un guide d''entretien a été adressé à dix-sept (17)agents de banque et un questionnaire a été soumis à cent-vingt-deux (122)agents de banque. une analyse factorielle par correspondance suivie d''une régression multiple, nous ont aidés à analyser les résultats.les résultats montrent que les bénéfices nets,le montant des prêt, le fonds de roulement;le solde créditeur du compte ont influence positive et significative sur le financement bancaire des coopératives.Cependant, la capacité de remboursement n''a pas d''influence sur le financement bancaire.', 'financement bancaire societes cooperatives anacarde', '#3D4F5C', 'memoire', 74, '2020-11-25 13:36:58', 'Finance', 'Master'),
(551, 'Le contrat de construction et d''équipement industriel en droit ivoirien', NULL, 'Meledje Gilles Fabrice DJOUSSOU', NULL, 2019, 'Français', 'Mémoire', '340 DJO', 'Bibliothèque principale — Droit', 'Ce mémoire nous explique le contrat de construction et d''équipement industriel en droit ivoirien.', 'contrat construction equipement industrie ivoirien', '#6B2D5C', 'memoire', 100, '2020-11-25 16:07:55', 'Droit', 'Master'),
(552, 'Facteurs explicatifs de la satisfaction des patients d''une structure sanitaire privée : Le cas de la clinique sainte Rita de cas Cascia de Yopougon', NULL, 'Mukayisenga ZUHURA', NULL, 2019, 'Français', 'Mémoire', '658.8 ZUH', 'Bibliothèque principale — Marketing', 'L''objectif de cette étude est d''identifier les facteurs déterminants de la satisfaction des patients de la clinique en vue d''en améliorer l''image. pour ce faire,nous avons opté pour une méthodologie mixte(qualitative et quantitative). Cette méthodologie a consisté à faire, dans un premier temps, des entretiens semi-directifs auprès de 11 patients fidèles à la clinique Sainte Rita de Cascia pour identifier les critère de satisfaction de ceux-ci, et dans un second temps; à mener une enquête auprès de 105 patients en vue d''identifier les facteurs déterminants de leur satisfaction. Les résultats obtenus montrent huit (8) facteurs sont déterminants pour la clinique satisfaction des patients de la clinique. Il s''agit du respect du délai du rendez-vous,les examens faits à temps,de la fluidité de la communication soignant-soigné, de l''information du personnel sur les problèmes de santé, de la qualité de l''accueil,la disponibilité du soignant, du respect de la dignité et du respect de l''intimité.Ces attributs ont été regroupés en deux facteurs,à savoir la qualité relationnelle soignants-soignés et le délai d''exécution de la prise en charge des maladies.', 'patients insatisfaction satisfaction clinique personel', '#101B33', 'memoire', 58, '2020-11-26 09:49:53', 'Marketing', 'Master'),
(553, 'Les effets de la libéralisation financière sur les dépôts bancaires dans l''Union Economique et Monétaire Ouest-Africaine (UEMOA)', NULL, 'Diby Richard Patrick KOUAME', NULL, 2019, 'Français', 'Mémoire', '330 KOU', 'Bibliothèque principale — Economie', 'L''application de la théorie de libération financière s''avère être, selon McKinnon(1973)et Shaw(1973),un moyen très efficace de stimuler la mobilisation des ressources.Néanmoins,ce n''est pas toujours le cas dans la pratique.Ce mémoire s''est fixé comme objectif d''évaluer l''effet de libéralisation financière sur le dépôt bancaires.cette analyse se fait à partir d''un échantillon de sept pays de l''UEMOA sur la période allant de 1987 à 2017.l(''étude utilise les méthodes d''estimation DOLS et des régressions quantiles. comme mesure de libéralisation financière nous utilisons un indicateur de répression financière qui présente un effet négatif et significatif sur les dépôts bancaires.Les résultats sont donc favorables à l''application des politiques de libéralisation financière dans l''union.De plus, nos résultats dévoilent que la population en âge de travailler présente un effet positif sur la mobilisation des ressources. En revanche à long terme,l''approfondissement financiera une réaction négative sur l''accroissement des dépôt.', 'liberation financiere depot bancaires repression financiere dols regression quantile uemoa', '#1F4E79', 'memoire', 58, '2020-11-26 11:21:01', 'Economie', 'Master'),
(555, 'Qualité des institutions et pauvreté dans les pays de l''UEMOA', NULL, 'Youssouf DAGNOGO', NULL, 2019, 'Français', 'Mémoire', '330 DAG', 'Bibliothèque principale — Economie', 'Cette étude a pour objectif d''analyser l''impact de la qualité des institutions sur la pauvreté dans les pays de L''UEMOA durant la période 2000 à 2015.En effet avec un échantillon de huit (8)pays de l''UEMOA,nous utilisons 6 indicateurs de KAUFMAN censés expliquer le niveau de la qualité des institutions.Les données utilisées pour cette étude proviennent de la base de données de la banque mondiale (BM,2017)et la fondation Mo Ibrahim.En utilisant un model de panel,les résultats montrent que la pauvreté dans l''espace UEMOA au cours des années 2000 à 2015 a été significativement influencée par la qualité institutionnelle.Ainsi la qualité des institutions affecte négativement la pauvreté.', 'qualite institutions pauvrete uemoa', '#2E5E4E', 'memoire', 63, '2020-11-26 11:56:29', 'Economie', 'Master'),
(556, 'Intégration financière,développement financier et croissance économique en zone CEDEAO', NULL, 'Mahama KAMAGATE', NULL, 2019, 'Français', 'Mémoire', '330 KAM', 'Bibliothèque principale — Economie', 'L''objectif de cette étude est d''analyser l''effet du développement financier dans la relation entre l''intégration financière et la croissance économique au sein de la zone CEDEAO. Les données de l''étude couvre la période allant de 1987 à 2017. La réalisation de cette étude est faite à l''aide de modèle ARDL,basé sur les estimateurs Pool Mean Group(PMG)après spécification du test de Hausman. Les résultats de l''estimation de ce modèle révèlent qu''à court terme, le développement finacier et l''investissement ont un effet positif sur la croissance économique. Quant à l''intégration financière et l''inflation, ils influent négativement sur la croissance économique.L''étude montre également qu''à court terme, lorsque le système financier est développé cela favorise l''intégration et par ricochet,la croissance économique. Par ailleurs,l''étude montre aussi qu''à long terme,l''intégration financière à un effet positif sur la croissance économique.', 'integration financiere developpement financier croissance economique donnees panel', '#5B3A7A', 'memoire', 65, '2020-11-26 12:51:15', 'Economie', 'Master'),
(557, 'Identification des facteurs d''inefficacités liés à l''utilisation des cartes bancaires dans la commune de cocody', NULL, 'N''guetta Jacques-Axel AKA', NULL, 2017, 'Français', 'Mémoire', '657 AKA', 'Bibliothèque principale — Comptabilité', 'L''objectif général de notre étude est d''identifier les facteurs d’inefficacité liés à l''utilisation des cartes bancaires en CI. Pour le démontrer, nous avons procédé par une recherche documentaire, réalisé des entretiens et confectionné un questionnaire adressé à 1150 titulaires de carte bancaire lié à un compte prépayé. Cet échantillon a été constitué de manière aléatoire dans la commune de Cocody. Les résultats de notre étude ont montré que le taux d’efficacité de l''utilisation des cartes bancaire est de 27,18%, ce témoigne une inefficacité de l''utilisation des cartes bancaires. Les raisons essentielles sont la méconnaissance des possibilités liée à la carte bancaire et la perturbation du lien internet-carte bancaire.Nous avons fait quelques recommandations en vue d’optimiser l’utilisation des bancaires en CI', 'monetique carte bancaire banque', '#8A5A00', 'memoire', 75, '2020-11-26 13:24:06', 'Comptabilité', 'Master'),
(558, 'Marché boursier et croissance économique en Côte Ivoire', NULL, 'Houagah Kevin Armand DOGOU', NULL, 2017, 'Français', 'Mémoire', '330 DOG', 'Bibliothèque principale — Economie', 'La présente étude s''est fixée pour objectif de rechercher les effets de l''activité de la bourse sous régionale des valeurs mobilières sur la croissance économique ivoirienne.Pour cela, un indicateur de mesure des activités boursières des entreprises ivoirienne cotées à la bourse a été mise en place. Pour parvenir à cet objectif,une méthodologie dite Vectoriel Auto Régressif (VAR) a été utilisée afin de tenir compte de l’éventuelle interdépendance entre le marché boursier et la croissance économique ivoirienne.Les données utilisées par méthodologie proviennent essentiellement des institutions telles que la Bourse Régionale des Valeurs Mobilières (BRVM)et Banque Centrale des Etats de l''Afrique de l''Ouest (BCEAO).Elles ont servi d''une part à la construction de l''indicateur d’intérêt et d''autre part à la sélection de variables pouvant expliquer d''une matière ou d''une autre la croissance économique et / ou le développement du marché boursier.Il s''agit de la capitalisation boursière, du Produit Intérieur Brut et des variable de telles que l''Epargne, l''Investissement et le degré d''ouverture commerciale établi sur la base des importations,des exportations et du PIB.Les résultats ont révélé d''une part que la croissance est positivement impactée par le niveau d''activité des entreprises ivoiriennes cotées à la BRVM et d''autre part que la présence d''une causalité unidirectionnelle entre la croissance économique et la marché boursier.S''appuyant sur les résultats issus de la modélisation économétrique nous recommandons de prime abord de promouvoir la culture boursière,ensuite mettre en place une meilleure régulation des échanges économiques avec la reste du monde et enfin intensifier les dépenses d''investissement dans une perspective d’émergence.', 'marches boursiers brvm croissance economique indicateur var', '#3D4F5C', 'memoire', 45, '2020-11-26 13:45:06', 'Economie', 'Master'),
(559, 'Démocratie et développement social en Afrique Subsaharienne', NULL, 'Benjamin APINDANGOYE', NULL, 2020, 'Français', 'Mémoire', '330 API', 'Bibliothèque principale — Economie', 'Cette étude a pour objectif d''examiner la relation entre la démocratie et le développement social en Afrique Subsaharienne sur la période 1990-2018.La méthode est basée sur l''estimation d''un modèle à effets fixes,d''une part.Les résultats montrent que la démocratie a effet positif et statistiquement significatif sur le développement social en Afrique Subsaharienne. Toutefois,cet effet est faible.Par ailleurs,il apparaît une relation unidirectionnelle allant de la démocratie vers le développement social en Afrique Subsaharienne.', 'democratie developpement developpement social panel', '#6B2D5C', 'memoire', 70, '2020-12-10 08:49:47', 'Economie', 'Master'),
(560, 'SYCOA Révisé et la convergence vers les IFRS : Analyse et pratique', '978-99919-04-01-6', 'Abdel Raoul MADJIDI', 'Ram', 2015, 'Français', 'Ouvrage', '657 MAD', 'Bibliothèque principale — Comptabilité', 'Le monde comptable et financier de l''espace UEMOA,a découvert avec surprise l''apparition du règlement n°5/2013/CM/UEMOA du 28 juin 2013,réformant le SYSCOA. Les récents changements apportés par ce règlement soulèvent incontestablement chez comptable la préoccupation suivante: quel référentiel appliquer,sachant que le SYSCOHADA reste applicable dans la zone? Devant cette préoccupation,il est du devoir de tout professionnel,enseignant et spécialiste de la normalisation d''apporter les réponses qui aideront assurément à éclairer les consciences de tous les acteurs du domaine comptable financier.', 'comptabilite finance syscoa syscohada', '#101B33', 'livre', 301, '2020-12-22 09:12:55', NULL, NULL),
(561, 'La sécurité de l''action humanitaire en période de conflit armé : Essai de compréhension', '978-3-639-65087-7', 'Tandjama Adama COULIBALY', 'Editions ABC', 2017, 'Français', 'Ouvrage', '344.02 COU', 'Bibliothèque principale — Sciences Politiques', 'face à un contexte opérationnel des plus difficiles où ils sont régulièrement et directement pris pour cibles en dépit d''un cadre normatif protecteur prévu par les principales conventions du droit international humanitaire. Cette situation Appelés à porter assistance, secours et protection aux victimes des conflits armés, les acteurs humanitaires font désormais dramatique suscite des interrogations auxquelles l''auteur essaie de répondre (...) "La réflexion profonde que m''inspire l''ouvrage de docteur Tandjama Adama Coulibaly est que le droit international humanitaire, qualifié de "point de fuite du droit international" en raison de ses faiblesses presqu''insurmontables, m''apparaît actuellement comme une fusée échafaudée en trois étages.

Bibliogr.', 'securite action humanitaire conflit arme', '#1F4E79', 'livre', 270, '2021-01-20 09:57:40', NULL, NULL),
(562, 'Droit administratif général', NULL, 'Kouacou François N''DRI', 'Editions ABC', NULL, 'Français', 'Ouvrage', '342 NDR', 'Bibliothèque principale — Droit administratif', 'Ce cours permet aux apprenants de se familiariser avec le droit inégalitaire qu''est le droit administratif,une inégalité qui tranche de loin en faveur de l''administration,toute puissante.Ils comprendront aisément,voire à suffisance,que cet état de fait ne relève pas de l''arbitraire,loi s''en faut;l''administration devant réaliser l’intérêt général, les prérogatives de puissance publique qui lui sont reconnues, dont elle bénéficie et dont le revers s''exprime en termes de sujétions exorbitantes du droit commun le sont à l''effet de permettre à la puissance publique de réaliser sans entrave aucune sa finalité.

Bibliogr.', 'droit administratif inegalite interet regime', '#7A2E2E', 'livre', 224, '2021-01-20 10:33:54', NULL, NULL),
(563, 'OHADA : Droit des entreprises en difficulté', '978-2-8027-1568-9', 'Filiga Michel SAWADOGO', 'Bruylant', 2002, 'Français', 'Ouvrage', '346.11 SAW', 'Bibliothèque principale — Droit', 'Le droit des entreprises en difficulté pose deux principales catégories de questions qui méritent d''être analysées : d''une part la prévention des difficultés des entreprises afin d''éviter que ces difficultés ne conduisent à la cessation des paiements, ce qui est un pis-aller; d''autre part le traitement des difficultés des entreprises qui n''ont pas recouru à la prévention ou dont la prévention a échoué, les conduisant à la cessation des paiements.

Bibliogr.', 'ohada entreprise difficulte', '#2E5E4E', 'livre', 443, '2021-01-20 11:49:49', NULL, NULL),
(564, 'Les institutions coloniales de l’Afrique occidentale fançais', NULL, 'Séraphin NENE BI', 'Editions ABC', 2021, 'Français', 'Ouvrage', '340.09 NEN', 'Bibliothèque principale — Droit', 'Ses axes de recherches sont l''histoire des institutions,l''histoire des idées politiques,épistémologie juridique et droit comparé,droit foncier et rural.Outil de rénovation juridique et institutionnel,l''histoire se saisit comme les racines du droit positif et la pierre angulaire de l''édifice institutionnelle aujourd''hui.

Bibliogr.', 'institution histoire colonie afrique occident', '#5B3A7A', 'livre', 351, '2021-01-21 09:04:03', NULL, NULL),
(565, 'Droit administratif et fonction publique', NULL, 'Dassié Basile YAO', 'Les éditions d''Avenir', 2020, 'Français', 'Ouvrage', '342.06 YAO', 'Bibliothèque principale — Droit administratif', 'Selon l''auteur tout effort recule les limites de la fatalité pour sa contribution,il met à la disposition un instrument simplifié.', 'droit droit administratif fonction publique', '#8A5A00', 'livre', 225, '2021-01-21 09:27:24', NULL, NULL),
(566, 'Histoire du droit et des institutions méditerranéennes et Africaines : Des origines à la fin du moyen âge européen', '978-2-363-50053-3', 'Séraphin NENE BI', 'Editions ABC', 2021, 'Français', 'Ouvrage', '340.09 NEN', 'Bibliothèque principale — Droit', 'Ses axes de recherches sont l''histoire des institutions,l''histoire des idées politiques épistémologique juridique et droit comparé foncier et rural.L''histoire des institutions se saisit comme les racines du droit positif et la angulaire de l''édifice.

Bibliogr.', 'droit histoire droit institutions mediterrane afrique', '#3D4F5C', 'livre', 624, '2021-01-21 11:13:27', NULL, NULL),
(567, 'OHADA : Recouvrement des créance', '978-2-8027-1572-6', 'Anne-Marie Hortense ASSI-ESSO, Ndiaw DIOUF', 'Bruylant', 2002, 'Français', 'Ouvrage', '346.11 ASS', 'Bibliothèque principale — Droit', 'Les procédures simplifiées de recouvrement de créances sont des voies par lesquelles un créancier peut obtenir un titre exécutoire c''est à dire une décision judiciaire de condamnation de son débiteur au paiement de la créance. En dépit de l''appellation "procédure de recouvrement" qui est trompeuse, les procédures simplifiées se distinguent des voies d''exécution dont elles ne constituent que le prélude. Les voies d''exécution, par contre, sont de véritables procédures par lesquelles un créancier impayé saisit les biens de son débiteur afin de les faire vendre et se payer sur le prix de vente ou de se faire attribuer lesdits biens. Elles constituent des procédés d''exécution forcée portant sur les biens du débiteur saisi. L''acte uniforme sur les procédures simplifiées de recouvrement du 10 avril 1998 consacre un premier livre aux procédures simplifiées de recouvrement et un livre deux aux voies d''exécution et aux procédures de distribution des deniers de la vente.

Bibliogr.', 'ohada recouvrement creances', '#6B2D5C', 'livre', 253, '2021-01-21 11:43:42', NULL, NULL),
(568, 'Pratique facile des arrêts en droit administratif', '978-2-363-50037-3', 'B.Isidore BAGROU', 'Editions ABC', 2020, 'Français', 'Ouvrage', '342.06 BAG', 'Bibliothèque principale — Droit administratif', 'Le droit administratif,à l''opposé du droit civil n''est pas un droit codifié mais plutôt un droit jurisprudentiel progressivement élaboré par le juge.La jurisprudence étant ainsi la base principale de cette branche du droit public,la connaissance des décisions de justice s''avère indispensable pour l''étude de cette matière.Et cette connaissance ne peut s''acquérir que si l''on étudie les arrêts rendus par les juges administratifs à travers une analyse méthodique.', 'droit arret droit administratif', '#101B33', 'livre', 455, '2021-01-21 12:53:39', NULL, NULL),
(569, 'Droit administratif général : L’organisation administrative', '979-1-09-278506-7', 'René DEGNI-SEGUI', 'omniprésence', 2013, 'Français', 'Ouvrage', '342.06 DEG', 'Bibliothèque principale — Droit administratif', 'Le droit est en général appréhendé comme l''ensemble des règles qui régissent les rapports humains dans une société donnée,il en va ainsi des rapports entre l’intérêt des rapports entre commerçants et clients entre employeurs et salariés,entre propriétaire et locataires entre administrations et administrés.

Bibliogr.;Index', 'droit droit administratif organisation administrative', '#1F4E79', 'livre', 329, '2021-01-21 13:35:20', NULL, NULL),
(570, 'Droit administratif général : Le contrôle juridictionnel de l''adminitration', NULL, 'René DEGNI-SEGUI', 'NEI CEDA', NULL, 'Français', 'Ouvrage', '342.06 DEG', 'Bibliothèque principale — Droit administratif', 'le livre instruit sur les fondements du Droit administratif général. L''ex-Président de la LIDHO (Ligue ivoirienne des droits de l''Homme) définit, dans cette oeuvre, l''administration tant sur le plan sociologique que juridique. Mieux, il explique que le Droit administratif est un Droit spécial applicable à l''administration. De même, René Dégni-Séguy met en exergue l''autonomie du Droit administratif par rapport au Droit privé et surtout ventile ses caractéristiques propres qui, révèle l''auteur, sont en fait un droit essentiellement jurisprudentiel, par ses sources, et un droit exorbitant du droit commun par son contenu. Dans le Tome 1 intitulé L''organisation administrative, René Dégni-Séguy évoque trois titres : les principes de base, l''administration centrale et l''administration locale. Le premier traite des procédés techniques, égrène les notions, les modalités et les avantages de la centralisation, de la déconcentration et de la décentralisation. Le deuxième analyse, en quatre grands chapitres (la présidence de la République, la Primature, les ministères et les autorités administratives) les fonctions administratives de ces organes et les services qui les animent, entre autres, les Directeurs de cabinets, les Chefs de cabinets, les Secrétariats généraux et les Inspections générales. Le troisième analyse les structures tant anciennes que nouvelles.

Bibligr.Index', 'droit droit administratif controle juridictionnel administration', '#7A2E2E', 'livre', 863, '2021-01-21 15:31:22', NULL, NULL),
(571, 'Droit administratif général : L''action administrtive', '978-2-86394-496-7', 'René DEGNI-SEGUI', 'Editions CEDA', 2003, 'Français', 'Ouvrage', '342.06 DEG', 'Bibliothèque principale — Droit administratif', 'Scindé en trois tomes, le livre instruit sur les fondements du Droit administratif général. L''ex-Président de la LIDHO (Ligue ivoirienne des droits de l''Homme) définit, dans cette oeuvre, l''administration tant sur le plan sociologique que juridique. Mieux, il explique que le Droit administratif est un Droit spécial applicable à l''administration. De même, René Dégni-Séguy met en exergue l''autonomie du Droit administratif par rapport au Droit privé et surtout ventile ses caractéristiques propres qui, révèle l''auteur, sont en fait un droit essentiellement jurisprudentiel, par ses sources, et un droit exorbitant du droit commun par son contenu. Dans le Tome 1 intitulé L''organisation administrative, René Dégni-Séguy évoque trois titres : les principes de base, l''administration centrale et l''administration locale. Le premier traite des procédés techniques, égrène les notions, les modalités et les avantages de la centralisation, de la déconcentration et de la décentralisation. Le deuxième analyse, en quatre grands chapitres (la présidence de la République, la Primature, les ministères et les autorités administratives) les fonctions administratives de ces organes et les services qui les animent, entre autres, les Directeurs de cabinets, les Chefs de cabinets, les Secrétariats généraux et les Inspections générales. Le troisième analyse les structures tant anciennes que nouvelles.

Bibliogr.Index', 'droit droit administratif action administratif', '#2E5E4E', 'livre', 626, '2021-01-21 15:50:39', NULL, NULL),
(572, 'Comptabilité générale OHADA : Analyse,fonctionnement des comptes,applications', '978-2-353-08193-6', 'Augustin Mapapa MBANGALA, Robert WANDA', 'Editions Droit Afrique', 2019, 'Français', 'Ouvrage', '657 MBA', 'Bibliothèque principale — Comptabilité', 'Cet ouvrage présente de manière pédagogique et pratique les principes et techniques de comptabilisation. La démarche adoptée permet aux lecteurs d''assimiler aisément la comptabilisation des opérations courantes de l''entreprise, des opérations d''inventaire ainsi que des opérations post-clôture en vue de l''élaboration des états financiers de synthèse (bilan, compte de résultat, TAFIRE). L''analyse approfondie du fonctionnement des comptes est systématiquement appuyée par des exercices d''application, dont un cas de synthèse détaillé comparable à la gestion courante d''une entreprise. Fruit de plusieurs années d''expérience de l''enseignement de cette matière, l''ouvrage s''adresse tout autant aux étudiants et enseignants des sciences économiques, juridiques et de gestion, qu''aux professionnels de la comptabilité et dirigeants d''entreprise en répondant de manière simple et pratique à leurs principales préoccupations.

Bibliogr.', 'ohada compte syscohada comptabilite', '#5B3A7A', 'livre', 543, '2021-01-21 16:16:51', NULL, NULL),
(576, 'Comptabilité générale : Conforme aux dispositions de l''acte uniforme au droit comptable et à l''information financière du 26 janvier 2017', '978-2-353-08161-5', 'Mapapa MBANGALA, Robert WANDA', NULL, 2019, 'Français', 'Codes', '657 MBA', 'Bibliothèque principale — Comptabilité', 'Cet ouvrage présente de manière pédagogique et pratique les principes et techniques de comptabilisation. La démarche adoptée permet aux lecteurs d assimiler aisément la comptabilisation des opérations courantes de l entreprise, des opérations d inventaire ainsi que des opérations post-clôture en vue de l élaboration des états financiers de synthèse (bilan, compte de résultat, TAFIRE). L analyse approfondie du fonctionnement des comptes est systématiquement appuyée par des exercices d application, dont un cas de synthèse détaillé comparable à la gestion courante d une entreprise. Fruit de plusieurs années d expérience de l enseignement de cette matière, l ouvrage s adresse tout autant aux étudiants et enseignants des sciences économiques, juridiques et de gestion, qu aux professionnels de la comptabilité et dirigeants d entreprise en répondant de manière simple et pratique à leurs principales préoccupations. Cette nouvelle édition est enrichie et complétée de 65 cas pratiques ainsi que de nouvealles rubriques sur les questions spéciales de comptabilité que sont les opérations de groupe, les PPP, les marchés pluriexercices.

Annexe', 'ohada plan comptable comptabilite syscohada', '#101B33', 'livre', NULL, '2021-01-21 16:40:43', NULL, NULL),
(577, 'DSCG 6 : Manuel et applications', '978-2-216-11279-1', 'Alain BURLAND', 'Ellipses', 2007, 'Français', 'Ouvrage', '378.33 BUR', 'Bibliothèque principale — Comptabilité', 'Ce manuel d''économie prépare à l''épreuve n° 6 - Épreuve orale d''économie se déroulant partiellement en anglais du diplôme supérieur de comptabilité et gestion (DSCG), niveau Master(M). L''épreuve d''économie prend désormais la forme d''un grand oral qui se déroule partiellement en anglais. L''objectif principal est d''évaluer les candidat(e)s sur leur culture générale concernant les grands débats économiques contemporains, d''une part, et leur capacité d''expression en français et en anglais, d''autre part. Le manuel comprend 7 chapitres dont le libellé et le contenu correspondent exactement au nouveau programme. Chaque chapitre comporte deux parties, en français et en anglais successivement, ce qui correspond au déroulement de l''épreuve d''oral en économie, tel qu''il est défini par les nouveaux textes. Dans la première partie, en français, le thème du chapitre fait l''objet de trois types d''analyses complémentaires : une présentation du ou des thèmes du chapitre (par exemple, la définition, le contenu et les enjeux de l''économie de la connaissance), une synthèse des principales approches théoriques et des débats portant sur le domaine étudié, une analyse des politiques mises en oeuvre par les acteurs privés et publics (par exemple, les réformes des systèmes de protection sociale dans les principaux pays développés). Les développements sont accompagnés de données statistiques sous forme de tableaux et graphiques, de tableaux comparatifs et de synthèses, d''encadrés contenant un "focus" sur des points particuliers, etc. La seconde partie de chaque chapitre, qui prépare à l''oral en anglais, comporte : deux articles tirés de la presse anglo-saxonne ; du vocabulaire et des définitions ; des questions sur les textes et les éléments de réponse. Pour vous entraîner à l''épreuve d''examen : Dans le livre : À la fin de chaque chapitre, des éléments de bibliographie, une dizaine d''intitulés de sujets susceptibles d''être proposés lors de l''épreuve orale. Sur le site : des compléments au cours et de la documentation ; un lexique franco-anglais des termes économiques ; des exercices d''application progressifs (français, anglais) supplémentaires.

Bibliogr.', 'comptabilite expert economie', '#1F4E79', 'livre', 410, '2021-01-27 11:13:18', NULL, NULL),
(578, 'PREP@BAC : Les bases', '978-2-218-73192-1', 'Jean-Claude DROUIN', 'Paris:Hatier', 2000, 'Français', 'Ouvrage', '330 DRO', 'Bibliothèque principale — Economie', 'Cet ouvrage vous accompagnera tout au long de l''année et pendant vos révisions. Vous y trouverez, pour chaque notion du programme, l''essentiel du cours à mémoriser, les erreurs à éviter, les méthodes à appliquer et des tests pour vous évaluer.

Index', 'economie developpement science sociale', '#7A2E2E', 'livre', 143, '2021-01-27 11:38:53', NULL, NULL),
(579, 'Exercice corrigés de gestion financière et d''évaluation des entreprises', '978-2-905047-06-9', 'Patrice VIZZAVONA', 'ATOL Editions', 1987, 'Français', 'Ouvrage', '658.15 VIZ', 'Bibliothèque principale — Finance', 'Ce tome III est constitué essentiellement pr les énoncés et les corrigés des études de cas non corrigées apparaissant à la fin du tome I et tome II. Cet ouvrage est ainsi un complément utile pour les étudiant qui possèdent les anciennes éditons de gestion financière.', 'gestion finance entreprise', '#2E5E4E', 'livre', 220, '2021-01-27 13:08:51', NULL, NULL),
(580, 'Le guide du e-learning avec moodle', '978-2-7440-7339-7', 'H.rice IV WILLIAM', NULL, 2008, 'Français', 'Ouvrage', '005.13 WIL', 'Bibliothèque principale — Informatique', 'Le Master Veille Technologique & Innovation de l’Université Aix-Marseille est dispensé depuis plus de 15 ans en e-learning et a intégré les innovations technologiques pertinentes pour l’enseignement à distance. Avec le développement du Web 2.0, de très nombreux outils interactifs permettent des échanges via une plateforme spécifique ou directement sur Internet. La spécificité d’un tel diplôme réside dans le recrutement d’étudiants aux profils hétérogènes, étudiants dispersés géographiquement. Ainsi des modules spécifiques ont été mis en place pour que les étudiants s’enrichissent mutuellement de leur diversité culturelle. De plus, des travaux en équipe par projets sont demandés pour apprendre à mieux communiquer et augmenter le sentiment d’appartenance. Cependant, le problème majeur du e-learning est le sentiment d’isolement des étudiants, que ce soit par rapport aux professeurs qu’à l’ensemble de la promotion. Le but de cette communication est la mise en perspective des méthodes d’enseignement et les outils nouveaux afin de développer l’esprit de groupe et ce quel que soit les différences culturelles.

Index', 'integration etudiant plateforme e learning travail collaboratif', '#5B3A7A', 'livre', 367, '2021-01-27 15:34:57', NULL, NULL),
(581, 'SYSCOA Révisé et la convergence vers les IFRS', '978-99919-04-01-6', 'Raoul Abdel MADJIDI', 'Ram', 2015, 'Français', 'Ouvrage', '657 MAD', 'Bibliothèque principale — Comptabilité', 'L''ouvrage est destiné à tous les professionnels de comptabilité notamment,les institutions de normalisation dans notre zone,les experts comptables,les directeurs administratifs et financiers et les comptables des entités,les enseignants ainsi que les étudiants en expertise comptable,les étudiants des grandes écoles de commerce et des université en comptabilité en comptabilité et finance.

Annexe', 'syscoa ifrs syscohada', '#8A5A00', 'livre', 301, '2021-01-27 16:18:47', NULL, NULL),
(582, 'Stabilité politique et croissance économique en Côte d''Ivoire', NULL, 'Daho Ephraïm Maximilien ADOUBRYN', NULL, 2020, 'Français', 'Mémoire', '330 ADO', 'Bibliothèque principale — Economie', 'Cette étude analyse l''effet de la politique sur la croissance économique en Côte d''Ivoire en utilisant les données de la période 1996-2017.Elle a d''abord effectué un test de stationnarité qui décelé l''existence de séries intégrées en différence première.Pour cela,elle utilise un modèle auto régressif à retards échelonnés(ARDL)aux bornes de Pesaran et al (2001).Il ressort de nos estimations qu''en plus de la stabilité politique,toutes nos variables considérées(le travail,le capital,le commerce international,la démocratie,l’efficacité du gouvernement,les conditions socio économiques)sont des facteurs affectant positivement et significativement la croissance économique.Ainsi,nous recommandons aux autorités du pays de mener des politiques économiques durables tout en favorisant des stratégies d''incitation à l''investissement afin de profiter de l''interaction positive entre stabilité politique et la croissance économique.', 'stabilite politique croissance economique ardl', '#3D4F5C', 'memoire', 47, '2021-01-29 09:18:58', 'Economie', 'Master'),
(583, 'L''effet de l''activité des hommes et des femmes sur le développement bancaire dans l''union économique et monétaire Ouest-Africaine(UEMOA)', NULL, 'Kouamé Moya Alexandra Victoria NDIMINA', NULL, 2018, 'Français', 'Mémoire', '330 NDI', 'Bibliothèque principale — Economie', 'L''objectif général de ce présent travail est d''analyser l''effet de l''activité des hommes et des femmes sur le développement bancaire dans la zone de l''UEMOA. Notre étude couvre la période allant de 1990 à 2017 et nos données sont principalement extraites de WDI, et GFDD. Pour atteindre atteindre cet objectif, nous nous sommes appuyés sur un modèle de données de Panel spécifiquement la méthode des moindres carrés dynamiques. A long terme, le taux de participation des hommes et des femmes à la vie active et le taux d''ouverture commerciale entretiennent une relation positive avec le développement bancaire. Cependant, le taux de participation à la vie des hommes stimule une seule variable du développement bancaire à savoir le ratio Actif liqu/PIB mais quant aux taux de participation des femmes,toutes les variables du développement bancaire prise en compte dans l''étude sont affectées.Par contre,l''inflation entretient une relation négative avec ble développement bancaire.', 'developpement bancaire donnees panel activite hommes activites femmes', '#6B2D5C', 'memoire', 77, '2021-01-29 10:22:04', 'Economie', 'Master'),
(584, 'L''effet des dépôts bancaires sur l''investissement privé dans l''UEMOA', NULL, 'Sopie Axelle Marie-Antoinette ACHI', NULL, 2020, 'Français', 'Mémoire', '330 ACH', 'Bibliothèque principale — Economie', 'L''objectif de l''étude est d''analyser l''effet des dépôt sur l''investissement privé dans la zone UEMOA de 1980 à 2017. L''échantillon de l''étude est composé de huit pays(8).Les données utilisées pour sa réalisation sont issues des bases de données de la BCEAO et celles de la Banque Mondiale (2018)(World Développement Indicator), (WDI).La méthodologie de recherche s''appuie sur le modèle Pooled Mean Group (PMG).Au total,les résultats montrent qu''à court terme,les variables tels que le PIB,les dépôts à vue de l''Etat,le taux d''inflation et la croissance de la population favorisent l''investissement privé,tandis qu''à long terme,ce sont que les dépôts à terme des particuliers et entreprises,les dépôts à vue des particuliers et entreprises, le PIB,le taux d''intérêt et le taux d''inflation qui influencent l''investissement privé dans l''UEMOA .', 'depot terme investissement prive pib pooled mean group', '#101B33', 'memoire', 56, '2021-01-29 11:40:03', 'Economie', 'Master'),
(585, 'Analyse de l''effet des institutions politiques et économiques sur la performance des banques de l''UEMOA', NULL, 'Nadia Josiane KOUADIO', NULL, 2018, 'Français', 'Mémoire', '330 KOU', 'Bibliothèque principale — Economie', 'L''objectif principal de cette étude est analyser l''effet des institutions politiques et économiques sur la performance des banques des pays de l''UEMOA,hormis la Guinée Bissau.Ce travail utilise des données essentiellement extraites de la WGI et de la GFDD couvrent la période allant de 1996 à 2017.Le test de pedroni a permis de mettre en évidence la présence d''une relation de long terme.Les résultats obtenus après l''estimation de la méthode Fully Modified Ordinary Least Square (FMOLS)révèlent que les institutions politiques ont une incidence partiellement négative sur la performance des banque de l''UEMOA.En outre,le PIB et l''inflation ont un effet positif sur la performance des banques.Le dépôt a un impact partiellement positif sur la performance des banques.Quant au risque de crédit,il a un effet sur la performance des banques.', 'institution politique institution economique performance', '#1F4E79', 'memoire', 61, '2021-01-29 13:19:24', 'Economie', 'Master'),
(586, 'Exportations et croissance économique dans les pays de la CEDEAO : Le rôle du secteur fiancier', NULL, 'Tiakore Eudes Carmel ODJE', NULL, 2019, 'Français', 'Mémoire', '330 ODJ', 'Bibliothèque principale — Economie', 'L''objectif de cette étude est d''analyser le rôle du système financier dans la relation entre les exportations et la croissance économique dans les pays de la CEDEAO.Pour c faire,nous avons utilisé des données annuelles de 11 pays de la CEDEAO excepté le Cap-Vert,la Guinée,la Guinée-Bissau et le Liberia, couvrant la période de 1987-2017.A partir de la méthode d''estimation des moindres carrés ordinaires modifiés (FMOLS),les résultats ont montré que les exportations ont un effet négatif sur la croissance économique à long terme.Le système financier améliore donc la relation entre les exportations et la croissance économique en zone CEDEAO.', 'exportation systeme financier croissance economique fmols cedeao', '#7A2E2E', 'memoire', 67, '2021-02-01 09:43:02', 'Economie', 'Master'),
(587, 'Guide des certifications SI', '978-2-10-052941-4', 'Martine OTTER, Jacqueline SIDI', NULL, NULL, 'Français', 'Ouvrage', NULL, 'Bibliothèque principale', 'Ce guide des certifications appliquées aux systèmes d’information fournit une vision synthétique de 29 dispositifs utilisés en France. Les référentiels analysés couvrent l’ensemble des domaines soumis à certification : entreprises, services, produits, processus et personnes. Par sa forme pédagogique, cet ouvrage facilite la compréhension des différents dispositifs et constitue un véritable guide pratique. Au-delà des fiches individuelles et des nombreux retours d’expérience, il présente cartographies, analyses et tendances. Motivées par la bonne gouvernance du SI, l’excellence de l’entreprise ou la responsabilité sociale, les directions chargées des choix en matière de certification trouveront les éléments essentiels pour s’approprier les dispositifs existants ou construire leur propre système. Cette étude s’adresse principalement aux DSI et aux responsables des systèmes de management de la qualité ou de la sécurité. Les DRH du secteur informatique seront intéressés par les aspects de certification des personnes. Enfin, les consultants disposeront d’une abondante matière pour appuyer leurs recommandations.

Bibliogr.;Annexe;', 'comparatif analyse itil cobit iso207001 escm', '#2E5E4E', 'livre', 271, '2021-02-01 12:11:29', NULL, NULL),
(588, 'Guide des certifications SI', '978-2-10-052941-4', 'Martine OTTER, Jacqueline SIDI', NULL, NULL, 'Français', 'Ouvrage', '004 OTT', 'Bibliothèque principale — Informatique', 'Ce guide des certifications appliquées aux systèmes d’information fournit une vision synthétique de 29 dispositifs utilisés en France. Les référentiels analysés couvrent l’ensemble des domaines soumis à certification : entreprises, services, produits, processus et personnes. Par sa forme pédagogique, cet ouvrage facilite la compréhension des différents dispositifs et constitue un véritable guide pratique. Au-delà des fiches individuelles et des nombreux retours d’expérience, il présente cartographies, analyses et tendances. Motivées par la bonne gouvernance du SI, l’excellence de l’entreprise ou la responsabilité sociale, les directions chargées des choix en matière de certification trouveront les éléments essentiels pour s’approprier les dispositifs existants ou construire leur propre système. Cette étude s’adresse principalement aux DSI et aux responsables des systèmes de management de la qualité ou de la sécurité. Les DRH du secteur informatique seront intéressés par les aspects de certification des personnes. Enfin, les consultants disposeront d’une abondante matière pour appuyer leurs recommandations.

Bibliogr.;Annexe;', 'comparatif analyse itil cobit iso207001 escm', '#5B3A7A', 'livre', 271, '2021-02-01 14:46:20', NULL, NULL),
(589, 'Access 2003 : Tout de suite', '978-2-7429-3541-3', 'Alain MATHIEU, Dominique LEROND', 'Micro Application', 2004, 'Français', 'Ouvrage', '005.52 MAT', 'Bibliothèque principale — Informatique', 'Si les concepts qui régissent les bases de données sont d''une efficacité redoutable, leur compréhension peut se révéler fastidieuse, voire rébarbative s''ils sont déclinés trop théoriquement ou sur un nombre trop important d''exemples hétérogènes... En nous appuyant sur notre expérience en matière de pédagogie, acquise lors de nos formations, nous avons choisi de traiter Access 2003 de façon radicalement différente de la plupart des méthodes utilisées jusqu''à lors : en faisant voyager le lecteur dans une histoire imaginaire, celle d''un chef d''entreprise et de son associée qui vont, au fil de la narration et des problèmes rencontrés, construire une application Access 2003 complète et efficace, transposable sur d''innombrables cas de figure. Cet ouvrage permet de maîtriser Access 2003 par le biais d''un cas pratique, repris tout au long de l''ouvrage : la création d''une base de données. Le premier chapitre débute par les bases avec la création de tables et la saisie de données. Vous apprenez ensuite à exploiter vos informations sous forme de requêtes, à les analyser avec les graphiques et les tableaux. Enfin, une fois ces bases maîtrisées, vous aurez la possibilité de donner à votre base de données un aspect professionnel avec la création de macros et de barres d''outils... Une initiation pratique et utile pour maîtriser rapidement le logiciel ! Quelques sujets abordés dans ce livre : Conception d’une base de données : création de la structure de la table, manipulation des données… Extraction de données: mise en place de requêtes sélection et action, requêtes SQL avancées… Saisie de données : création de formulaires avec et sans les assistants Présentation des données : création d’états avec et sans les assistants Access® 2003 et le Web :réalisation de pages HTML, possibilités offertes par les ASP… Macros commandes et modules : automatisation des tâches sous Access® 2003 Finalisation de l’application : réalisation de menus et de barres d’outils, création de graphiques et de tableaux croisés dynamiques.

Index', 'conception base donnes access 2003', '#8A5A00', 'livre', 333, '2021-02-02 10:01:12', NULL, NULL),
(590, 'Entrpreneurship', '978-0-07-062017-9', 'Robert D HISRICH, Michaël P PPERTERS, Dean A SHEPHERED', 'Tata McGraw-Hill Edition', 2007, 'Français', 'Ouvrage', '658.11 HIS', 'Bibliothèque principale — Gestion de l''entreprise', 'The text is intended for the undergraduate and gratuate courses in entrepreneurship and has been disigned to instruct students on hoxw to formulate,plan,and implement a new venture.It maintains its well-known "from start fnish"approach.Actual case studies and entrepreneur profiles would help illustrating successful and not-so-successful ventures.

Index', 'creating starting financing managing growing', '#3D4F5C', 'livre', 591, '2021-02-02 11:13:15', NULL, NULL),
(591, 'Comptabité de gestion', '978-2-7440-7009-9', 'Anonyme', 'Pearson Education', 2003, 'Français', 'Ouvrage', '657.6 COM', 'Bibliothèque principale — Comptabilité', 'Dans cet ouvrage, l''auteur décrit toutes les techniques de comptabilité de gestion avec précision, en les illustrant systématiquement d''exemples significatifs. Et il met en relief leur fonction primordiale d''aide à la prise de décisions, essentielles pour le devenir des organisations. L''adaptation française comprend deux ouvrages. Ce premier livre est consacré à la comptabilité de gestion, et traite des coûts de production à la commande et en série, la relation coût, volume, profits et les décisions d''investissement, tout en faisant le lien avec l''évolution rapide des méthodes de gestion. Cliquez ici pour découvrir le deuxième volume consacré au contrôle de gestion et à la gestion budgétaire. Cette édition a par ailleurs fait l''objet d''une très forte adaptation aux spécificités européennes et françaises. Ressources pédagogiques : Réservé aux enseignants prescripteurs, le site compagnon de Comptabilité de gestion vous propose de nombreuses ressources pédagogiques : - Les objectifs pédagogiques et le plan détaillé pour chaque chapitre - Les corrigés des exercices de l''ouvrage aux formats Word et PDF - Les figures de l''ouvrage - Des liens vers des sites Internet spécialisés - Une bibliographie

Bibliogr.Indexe', 'comptabilite gestion organisation controle gestion', '#6B2D5C', 'livre', 455, '2021-02-02 11:37:22', NULL, NULL),
(592, 'DSCG 1 : Gestion juridique fiscale et sociale', '978-2-216-11035-3', 'Anonyme', 'Foucher', 2010, 'Français', 'Ouvrage', '378.68 DSC', 'Bibliothèque principale — Comptabilité', 'Cette édition prend en compte les dernières dispositions légales et réglementaires en vigueur au 1er janvier 2009, dont : la loi 2008-776 du 4 août 2008 dite loi " LME ", loi 2008-561 du 17 juin 2008 portant réforme de la prescription en matière civile. Elle propose une analyse de la législation illustrée de nombreux exemples jurisprudentiels ainsi que de nombreux renvois aux sources du droit. Diverses branches du droit sont concernées : le droit civil, le droit pénal, le droit des sociétés, le droit commercial, le droit social, le droit fiscal, et de plus en plus le droit communautaire et international. Un ouvrage complet, rédigé par un collectif d''auteurs spécialistes des différents domaines traités. Pour vous entraîner à l''épreuve d''examen : Dans le livre : un cours structuré et riche d''illustrations et d''exemples. Sur le site, téléchargez gratuitement : des applications, des exercices avec documents, ainsi que des tests et des QCM ; tous les corrigés d''applications largement commentés, des mises à jour (en cours d''année) en fonction de l''actualité.

Bibliogr.Index', 'gestion gestion juridique fiscalite sociale', '#101B33', 'livre', 773, '2021-02-02 12:14:01', NULL, NULL),
(593, 'DSCG 5 : Management des systèmes d''information', '978-2-216-11278-4', 'Alain BURLAUD, Philippe GERMAK, Jean-Pierre MARCA', 'Foucher', 2009, 'Français', 'Ouvrage', '658.14 BUR', 'Bibliothèque principale — Management', 'Comme l''exige le programme de l''épreuve, cette nouvelle édition contient : une présentation du concept de gouvernance informatique ; une description approfondie des architectures matérielles et logicielles en usage aujourdhui ; un exposé des fondamentaux de la conduite de projets S.I. et un recensement des exigences de pilotage de tels projets ; un développement sur les problématiques d''intégration et les progiciels de type P.G.I./E.R.P. ; un retour sur la gouvernance informatique mettant l''accent sur les indicateurs de la performance informatique et sur la dimension économique des systèmes d''information (coûts, bénéfices attendus, rentabilité, création de valeur) ; un exposé complémentaire sur les trois aspects (matériel, logiciel et humain) de la sécurité des systèmes d''information ; une initiation à la démarche de l''auditeur en environnement informatique. L''exposé est illustré par de nombreuses références au monde de l''industrie et de la finance. Pour s''entraîner à l''épreuve d''examen : Dans le livre : des études de cas complètes, inspirées de situations d''entreprises réelles. Sur le site : tous les corrigés de cas, des fiches de synthèse, des QCM..., mis à jour (en cours d''année).

Index.', 'management systeme information comptabilite', '#1F4E79', 'livre', 491, '2021-02-03 09:03:17', NULL, NULL),
(594, 'Management des systèmes d''information', '978-2-7440-7545-2', 'Anonyme', 'Pearson Education', 2011, 'Français', 'Ouvrage', NULL, 'Bibliothèque principale', 'Bibliogr.;Index', NULL, '#7A2E2E', 'livre', 630, '2021-02-03 09:22:57', NULL, NULL),
(595, 'Management des systèmes d''information', '978-2-7440-7545-2', 'Anonyme', 'Pearson Education', 2011, 'Français', 'Ouvrage', '658.14 MAN', 'Bibliothèque principale — Management', 'nternationalement connu pour sa rigueur et sa complétude, ce manuel propose une approche pluridisciplinaire des systèmes d''information (SI). Il explique comment les SI peuvent améliorer les prises de décision et accroître la rentabilité, permettant ainsi aux managers de tirer profit des systèmes d''information sur le plan tant stratégique qu''opérationnel. Toutes les composantes sont détaillées et analysées : le rôle des SI et les changements liés à Internet et aux outils informatiques ; les plateformes matérielles et logicielles ; les questions de stratégie et d''éthique ; les technologies de gestion des données et des communications : réseaux sans fil, sécurité, etc. ; les processus de décision : systèmes d''aide à la décision, systèmes de gestion de la chaîne logistique, de la relation client, des connaissances, etc. L''édition francophone est remarquable notamment pour son adaptation minutieuse aux spécificités françaises et plus généralement européennes : les éléments culturels, réglementaires et économiques américains ont été remplacés ou complétés par des équivalents européens. Chaque chapitre commence par une étude de cas réelle qui introduit les notions développées par la suite. Le résumé à la fin de chaque chapitre, les nombreux exercices variés, l''étude de cas de fin de chapitre et la bibliographie générale font de ce livre un manuel hautement pédagogique. Cette nouvelle édition met l''accent sur le web 2.0, notamment l''essor des réseaux sociaux tels que Facebook et YouTube, ainsi que sur les possibilités commerciales qui en résultent. De nouveaux développements portent par ailleurs sur les tendances récentes, dont les applications mobiles (le m-commerce : iPhone, VOD, etc.), ainsi que sur les risques et la sécurisation des données et des usages. Enfin, toutes les études de cas ont été soit mises à jour, soit remplacées : PriceMinister, Accor, BNP-Paribas, Yves Rocher, etc.

Bibliogr.;Index', 'management systeme information', '#2E5E4E', 'livre', 630, '2021-02-03 09:28:21', NULL, NULL),
(596, 'Gestion des ressources humaines : Pratique et éléments de théorie', '978-2-10-048774-5', 'Loïc CADIN, Francis GUERIN, Frédérique PIGEYRE', 'Dunod', 2004, 'Français', 'Ouvrage', '658.3 CAD', 'Bibliothèque principale — Gestion des ressources humaines', 'Présentant les techniques de gestion des ressources humaines (rémunérations, recrutement, appréciation, gestion de carrières, formation professionnelle continue), l''ouvrage propose à la fois un regard critique des méthodes et une introduction aux disciplines fondamentales sur lesquelles s''appuie la GRH. Sommaire Introduction. Qu''est-ce que la GRH? Les choix fondamentaux de politique sociale de l''organisation. Les relations professionnelles . Gestion de l''emploi et application en GRH. La flexibilité des ressources humaines. Le socle de la relation emploi. Classification et rémunérations. Le recrutement. L''appréciation. Le développement du potentiel humain. Mobilité et gestion de carrières. La formation professionnelle continue.

Bibliogr.;Index', 'gestion ressources personnel', '#5B3A7A', 'livre', 434, '2021-02-03 09:49:52', NULL, NULL),
(597, 'Contrôle de gestion budgétaire', '978-2-7440-7366-3', 'Anonyme', 'Pearson Education', 2009, 'Français', 'Ouvrage', '657.6 con', 'Bibliothèque principale — Comptabilité', 'ncontournable, l’ouvrage de Charles Horngren est le standard international pour l’enseignement de la comptabilité et du contrôle de gestion. Dans cette 4e édition, les exemples ont été renouvelés et actualisés pour expliciter l’importance du contrôle de gestion dans la vie des affaires

Bibliogr.;Index', 'controle gestion budget', '#8A5A00', 'livre', 459, '2021-02-03 10:10:26', NULL, NULL),
(598, 'Stratéque', '978-2-7440-7276-5', 'Anonyme', 'Pearson Education', 2008, 'Français', 'Ouvrage', '658.14 STR', 'Bibliothèque principale — Management', 'Les petites entreprises sont elles plus innovantes que les grandes ? Quel est l''impact de l''histoire et de la culture d''entreprise sur la stratégie ? En quoi consiste exactement le métier de stratège ? Pour explorer toutes les questions clés et comprendre les enjeux actuels, pour maîtriser les concepts fondamentaux et les outils de la stratégie, Stratégique est la référence la plus complète et la plus à jour de la discipline. Profondément révisée, cette nouvelle édition se distingue par : Quatre nouveaux chapitres consacrés à l''innovation et à l''entrepreneuriat, à l''impact de la culture et de l''histoire sur la stratégie, aux stratégies internationales, à la pratique de la stratégie. Une riche sélection de nouveaux exemples et études de cas (Microsoft, Myspace et Facebook, TomTom, l''industrie du jeu vidéo...), en s''attachant toujours à l''adapter au public francophone : Alstom, Total, EADS, Nature et Découvertes, Trace TV, ClubMed, etc. Une actualisation minutieuse de toutes les données, qui prend en compte les événements les plus récents (le succès de la Wii ou de l''iPhone, le plan de relance de Renault, le remplacement de Meg Whitman chez eBay, l''effondrement de Smoby...) et intègre les références bibliographiques les plus actuelles. Extrêmement complet et d''une grande rigueur, l''ouvrage met en lumière les liens entre diagnostic, choix et déploiement stratégique. Il expose clairement les recherches et les pratiques de la stratégie, tant dans les entreprises que dans le secteur public ou les organisations à but non lucratif. Chaque chapitre est complété d''illustrations suivies de questions, d''une série de travaux pratiques et d''un cas qui sont autant d''exercices permettant de vérifier l''acquisition des connaissances. Des définitions et des lectures complémentaires sont systématiquement proposées. Enfin, une très belle maquette en couleurs achève de faire de cet ouvrage un formidable support pédagogique.

Bibliogr.;Index', 'strategie innovation entrepreneuriat', '#3D4F5C', 'livre', 720, '2021-02-03 10:26:06', NULL, NULL),
(599, 'Comptabilité générale : Système comptable OHADA', '978-2-86394-534-6', 'Diakariya DOUMBIA', 'NEI CEDA', 2006, 'Français', 'Ouvrage', '657 DOU', 'Bibliothèque principale — Comptabilité', 'Cet ouvrage est une contribution à la vulgarisation de la comptabilité générale dans le milieu universitaire. Vingt-six chapitres abordent successivement les fondements de la comptabilité générale, le traitement des opérations courantes, les travaux d''inventaire, l''étude de quelques opérations spécifiques et l''élaboration des états financiers. La simplicité des approches et du langage permet à un public très large de faire ses premiers pas et de maîtriser les rouages de la matière importante tant pour les entreprises que pour les études en comptabilité.

Annexe', 'comptabilite ohada syscoa', '#6B2D5C', 'livre', 467, '2021-02-03 10:44:01', NULL, NULL),
(600, 'Management : L''essentiel des concepts et des pratiques', NULL, 'Stephen ROBBINS, David DECENZO, Philippe GABILLIET', 'Pearson Education', 2006, 'Français', 'Ouvrage', NULL, 'Bibliothèque principale', 'Un ouvrage très actuel qui présente les dernières évolutions en matière de management et qui propose également une approche globale de toutes les disciplines managériales nécessaires à un opérationnel de l''encadrement ; il est à ce titre parfaitement adapté à une initiation générale au management.

Index', 'management planification organisation controle', '#101B33', 'livre', 523, '2021-02-03 10:59:48', NULL, NULL),
(601, 'Management : L''essentiel des concepts et des pratiques', NULL, 'Stephen ROBBINS, David DECENZO, Philippe GABILLIET', NULL, 2004, 'Français', 'Ouvrage', '658.14ROB', 'Bibliothèque principale — Management', 'Un ouvrage très actuel qui présente les dernières évolutions en matière de management et qui propose également une approche globale de toutes les disciplines managériales nécessaires à un opérationnel de l''encadrement ; il est à ce titre parfaitement adapté à une initiation générale au management.Organisé autour des quatre fonctions traditionnelles du management : la planification, l''organisation, la direction et le contrôle, cet ouvrage est une introduction globale et efficace. L''un de ses principaux atouts est de proposer un large éventail de domaines d''application, des multinationales et hautes sphères des entreprises aux responsables terrain, PME ou organisations à but non lucratif. Chaque chapitre se prolonge en une série d''ateliers afin d''aider l''étudiant à développer des capacités d''analyse, de diagnostic, de travail en équipe, de recherche et de rédaction. L''ouvrage prend également résolument en compte les dernières évolutions. Il traite des récents événements ayant bouleversé le monde des affaires et du management : attentats du 11 septembre, scandale Enron... Il explique également les concepts et nouvelles pratiques développés autour de la technologie, de l''esprit d''entreprise, de l''empowerment, de la diversité culturelle ou des améliorations continues. Enfin, l''ensemble du texte a été enrichi d''exemples, de témoignages et de cas d''entreprises tirés du contexte culturel franco-européen.

Index', 'management planification organisation controle', '#1F4E79', 'livre', 523, '2021-02-03 11:01:31', NULL, NULL),
(602, 'Gérer l''entreprise en Afrique : Initiation comptable', '978-2-216-03375-1', 'Anonyme', 'Foucher', 1997, 'Français', 'Ouvrage', '657.6 GER', 'Bibliothèque principale — Comptabilité', 'Cet ouvrage s''organise en dossiers. A partir d''une approche très synthétique et de nombreux exemples issus des entreprises africaines, les connaissances sont exposées de façon simple et visuelle. Pour un accès facile à l''information, deux niveaux de lecture sont proposés : dans un corps courant, l''essentiel des contenus ; dans un corps plus petit, l''approfondissement des notions pour ceux qui souhaitent "aller plus loin". Les dossiers sont accompagnés d''exercices et études de cas et de leurs corrigés. Maniable, léger et pratique grâce au format de poche, cet ouvrage peut être consulté en toute occasion.

Index', 'gestion administration comptabilite', '#7A2E2E', 'livre', 191, '2021-02-03 11:35:18', NULL, NULL),
(603, 'Valation : Analyzing,Global,Investment,Oppotunities', '978-0-321-33609-5', 'Sheridan TITMAN, John D. MARTIN, V. ravi ANSHUMAN', 'Pearson international édition', 2008, 'Français', 'Ouvrage', '658.22 TIT', 'Bibliothèque principale — Finance', 'Index', 'analyzing global investment opportunities', '#2E5E4E', 'livre', 556, '2021-02-03 12:18:49', NULL, NULL),
(604, 'Le tout en poche : Le langage C', '978-2-7440-1422-2', 'Tony ZHANG', 'Pearson Education', 2002, 'Français', 'Ouvrage', '005.1 ZHA', 'Bibliothèque principale — Informatique', 'Grâce à son approche progressive et pédagogique, Le Tout en Poche Le Langage C s''adresse aux programmeurs, débutants ou non, qui souhaitent faire rapidement l''apprentissage du langage C. En lisant attentivement cet ouvrage, vous maîtriserez le langage C dans un cadre professionnel et pourrez, le cas échéant, évoluer vers des langages proches, comme Java, le C++ ou Perl. A l''aide d''explications illustrées de nombreux exemples de programmes réutilisables largement commentés, ce petit guide très pratique vous donne toutes les bases du langage C. Des variables aux structures de contrôle, tous les concepts fondamentaux de la programmation en C sont passés en revue. Les opérateurs, les fonctions et les pointeurs n''auront plus de secrets pour vous. Vous découvrirez ce que sont les fichiers et les flots. Enfin, vous saurez quel rôle joue exactement le préprocesseur C.

Index', 'programme conception fonction', '#5B3A7A', 'livre', 455, '2021-02-03 12:40:13', NULL, NULL),
(605, 'Services marketing : Integrating customer focus across the firm', '978-0-07-066007-6', 'Anonyme', NULL, 2006, 'Français', 'Ouvrage', '658.8 SER', 'Bibliothèque principale — Marketing', 'Index', 'marketing integrating customer firm', '#8A5A00', 'livre', 743, '2021-02-03 14:23:08', NULL, NULL),
(606, 'L''analyse de efficience du marché financier régional de l''UEMOA (BRVM)', NULL, 'Kinn-iz Laïbam Marvin PAPA NOUVEAU', NULL, 2020, 'Français', 'Mémoire', '330 PAP', 'Bibliothèque principale — Economie', 'La récente crise financière a amené plusieurs questionnement sur la structure architecturale de la théorie financière des critiques ses ont mises à prendre pour la cible la théorie de l''efficience des marchés financiers.Considérée comme le pire crise financière que le monde a connue depuis la grande dépression,la crise financière a fourni des arguments de taille à ceux considérant la théorie de l''efficience comme dépassé.', 'efficience marche grach asymerique', '#3D4F5C', 'memoire', 69, '2021-02-24 10:20:42', 'Economie', 'Master'),
(607, 'L''Effet de la gestion des impayes sur la performance financière des institutions de microfinance en côte d''IVOIRE', NULL, 'Kouamé Elisée KOUAKOU', NULL, 2020, 'Français', 'Mémoire', '658 KOU', 'Bibliothèque principale — Finance', 'L''objectif de cette recherche est d’analyser l''effet de la gestion des impayés sur la performance financière des institutions de microfinances ivoiriennes. Pour atteindre cet objectif,cette étude s''est basée sur des données de panel cylindré avec la méthode des moindres carrés généralisés dont les résultats indiquent que le portefeuille à risque et le recouvrement exercent une influence positive sur la performance financière de microfinances tandis que le ratio des paiements en retard impacte négativement la performance financière.Quant à l''abandon de créances, cette variable n''est significativement pas associée à la performance financière des microfinances ivoiriennes étudiées.', 'gestion impaye finance microfinance', '#6B2D5C', 'memoire', 80, '2021-03-30 15:32:49', 'Finance', 'Master'),
(608, 'Pénétration bancaire étrangère,structure du marché et profitabilité bancaire dans l''union économique et monétaire ouest africaine(UEMOA)', NULL, 'Koffi Henri Joël ALLA', NULL, 2020, 'Français', 'Mémoire', '330 ALL', 'Bibliothèque principale — Economie', 'L''objectif de ce mémoire est d''analyser le rôle de la structure du marché dans la relation entre la pénétration bancaire étrangère et la profitabilité des banques de la zone UEMOA. Cette étude est réalisée sur sept(7) pays de l''UEMOA à l''exception de la Guinée-Bissau pour manque de données. L''étude couvre la période de 1996 à 2018. Au plan méthodologique, l''étude utilise un modèle ARDL sur les données panel. Après les différents tests la spécification,l''estimateur Pooled Mean Group (PMG) a été retenu suivant le test de Hausman(1978).Les résultats issus de ce modèle relèvent que la concentration atténue l''effet négatif de la pénétration bancaire étrangère sur la profitabilité des banques, la corruption;l''inflation et PIB ont un impact positif sur la profitabilité. En revanche, le crédit accordé à l''économie influence négativement la profitabilité bancaire.', 'penetration bancaire profitabilite concentration structure pmg', '#101B33', 'memoire', 72, '2021-03-30 16:10:11', 'Economie', 'Master'),
(609, 'Droits maritimes', '978-2-910992-10-1', 'J. P. BEURIER, P. CHAUMETTE, G. PROUTIERE-MAULION', 'Juris-Service', 1998, 'Français', 'Ouvrage', '341.45 BEU', 'Bibliothèque principale — Droit', 'Droits Maritimes regroupe en 3 tomes l''étude des régimes juridiques des différentes disciplines du droit et de la mer. Cette approche transversale correspond à la pluridisciplinarité du monde océanique et vise à doter les étudiants, les juristes, les gens de mer, les professionnels du littoral et leurs administrations d''un précis des sciences juridiques de la mer et du littoral. Le tome I " Mer, navire et marins " porte sur l''histoire des sources du droit maritime, sur le droit de la mer, le droit des transports maritimes, des marins et de leur navire. Le tome II " Littoral et ports " porte sur la planification, la gestion et la conservation du littoral ainsi que sur les sources du droit portuaire, les régimes d''aministration et de gestion des ports, d''utilisation des ouvrages enfin sur la manutention et la fiscalité portuaire. Le tome III " Exploitation et protection de l''océan " porte sur le droit international, communautaire et national des pêches maritimes et de l''aquaculture, sur le droit de l''extraction des ressources minérales et fossiles du sous-sol océanique et sur le droit de la protection de l''environnement marin. Enfin une conclusion générale aborde l''évolution de ces droits maritimes à l''aube du XXIe siècle. Placés sous la direction de Jean-Pierre Beurier, les auteurs, professeurs de droit, auxquels s''est joint Gwenaëlle Proutière-Maulion, maître de conférences, sont tous membres du Centre de droit maritime et océanique de l''Université de Nantes où ils enseignent (DEA de sciences juridiques de la mer). Patrick Chaumette est également l''auteur de l''ouvrage " Le contrat d''engagement martime " (CNRS 1993) et dirige l''UPRES-ACNRS 6028. Jean-Pierre Beurier, directeur du Centre de droit maritime et océanique, enseigne également au DEA de droit de l''environnement de Nantes.

Index', 'mer navire port ocean', '#1F4E79', 'livre', 310, '2021-04-12 10:12:08', NULL, NULL),
(610, 'De la statistique descriptive aux mesures des inégalités', '978-2-87209-694-7', 'Christophe VANDESCHRICK, Jean-Marie WAUTELET', 'Brulyant-Academie', NULL, 'Français', 'Ouvrage', '519 VAN', 'Bibliothèque principale — Statistique', 'L''analyse démographique se déroule principalement dans un cadre de référence défini par des variables temporelles ; ce faisant, elle débouche sur des résultats mettant en évidence des régularités remarquables. Cette constatation pourrait laisser croire automatiquement à une valeur explicative substantielle des variables en cause. En fait, généralement, l''âge, la date ou le moment de naissance, par exemple, n''ont en eux-mêmes aucune vertu explicative, si ce n''est à travers des phénomènes physiologiques ou sociologiques, par exemple. En prenant le cas de la mortalité des personnes âgées, l''âge peut être, au moins en partie, considéré comme un proxy du processus physiologique du vieillissement. L''objectif principal de cette thèse est de voir si les méthodes des démographes pourraient se transposer en optant pour un cadre de référence non temporel qui serait régi par une variable éventuellement plus proche de causes en rapport avec un phénomène étudié. La réponse à cette question est affirmative. Sur un plan purement mathématique, tout cadre de référence composé de trois variables formant une combinaison linéaire et dont une est invariable individu par individu peut remplacer le cadre de référence temporel le plus classique où l''âge correspond au temps moins le moment de naissance et où le moment de naissance est invariant tout au long de la vie d''un individu. Ainsi, en va-t-il, par exemple, de la taille (ou du poids) des nourrissons, de leur taille (ou poids) à la naissance et de leur gain de taille (ou de poids) depuis la nai...

Bibliogr.;', 'statistique descriptive indice concentration analyse donnees regression correlation', '#7A2E2E', 'livre', 242, '2021-04-12 11:00:00', NULL, NULL),
(611, 'Le guide juridique de la Côte d''Ivoire', NULL, 'Anonyme', 'Prat Europa', NULL, 'Français', 'Ouvrage', '344.01 GUI', 'Bibliothèque principale — Droit', 'Ce guide juridique nous parle du code de travail et des textes salariés.', 'code travail textes salaries', '#2E5E4E', 'livre', 16, '2021-04-12 16:12:27', NULL, NULL),
(612, 'Etude économiques et financières : Un changement de cap s''impose', '978-1-484-30984-1', 'Anonyme', NULL, 2016, 'Français', 'Ouvrage', '332 ETU', 'Bibliothèque principale — Economie', 'Ce document nous explique les statistiques de l''économie financière en Afrique subsaharienne.

Bibliogr.;', 'economie finance afrique subsaharienne', '#5B3A7A', 'livre', 127, '2021-04-13 10:23:51', NULL, NULL),
(613, 'D''Une décennie de l''autre : Alassane ouattara et le défi de gouvernance', '978-2-924817-08-7', 'Kouamé Rémi OUSSOU', 'Editions pour tous', 2017, 'Français', 'Ouvrage', '320 OUS', 'Bibliothèque principale — Sciences Politiques', 'À la suite d’une contestation électorale qui vint couron-ner une décennie de crise politique et militaire, Alassane Ouattara, aidé de la communauté internationale, prit les rênes du pouvoir dans un pays laissé exsangue par plus d’une décennie de guerre.Pour autant, si la priorité du nouveau président est la re-construction du tissu économique, il en va autrement pour la population qui, vivant la &#57344;n de cette crise comme une délivrance, sera impatiente de pro&#57344;ter des dividendes de la paix. Alors, comment ménager son impatience ? Telle est la problématique fondamentale à laquelle l’adminis-tration du président Alassane Ouattara est confrontée. Ce livre passe en revue les nombreux dé&#57344;s auxquels la mandature du président Alassane Ouattara doit constam-ment faire face et établit, du coup, un lien de similarité entre les deux contextes historiques, en dépit de la diffé-rence de période.

Bibliogr.;', 'defi gouverner cote ivoire', '#8A5A00', 'livre', 161, '2021-04-13 11:11:46', NULL, NULL),
(614, 'Les effets de la réglementation bancaire sur la structure du marché bancaire dans l''union économique et monétaire Ouest-Africaine (UEMOA)', NULL, 'Assoh Anna Mariette NANDO', NULL, 2020, 'Français', 'Mémoire', '330 NAN', 'Bibliothèque principale — Economie', 'L''objectif de ce mémoire d''analyser l''effet de la réglementation bancaire sur la structure du marché bancaire dans l''UEMOA sur la période 1996-2017. Notre étude porte sur 7 pays de l''UEMOA à l''exception de la Guinée-Bissau du fait de l''absence de séries suffisamment longues.L''étude utilise un panel à effet individuel.Les résultats obtenus avec les estimateurs FMOLS révèlent que le capital réglementaire n''influence pas la concentration bancaire mais influence négativement le pouvoir de marché bancaire. En outre,une hausse de la pénétration des banques étrangères réduit la concentration bancaire augmente le pouvoir de marché bancaire.Par ailleurs, les résultats obtenus avec régression quantile montrent que le capital réglementaire agit positivement sur la concentration bancaire et négativement sur le pouvoir de marché à partir de la médiane.', 'marche banque pouvoir uemoa fmols', '#3D4F5C', 'memoire', 72, '2021-05-03 10:47:06', 'Economie', 'Master'),
(615, 'International journal of refugée law', '09538186', 'Anonyme', 'Oxford University Press', 1996, 'Français', 'Non classé', NULL, 'Bibliothèque principale', 'Book review;Abbreviations;', NULL, '#6B2D5C', 'livre', NULL, '2021-05-03 12:48:22', NULL, NULL),
(616, 'Le contrat d''engagement maritime : Droit social des gens de mer', '978-2-271-05075-5', 'Patrick CHAUMETTE', 'CNRS éditions', 2002, 'Français', 'Ouvrage', '343.096 CHA', 'Bibliothèque principale — Droit', 'En France, le statut du marin a été codifié pour la première fois par les ordonnances de Louis XIV, bien avant l''apparition de la législation sociale terrestre. Depuis, le droit des relations de travail entre armateurs et marins a connu d''importants bouleversements, en particulier au cours des dernières décennies. Alors que le secteur de la pêche voit ses archaïsmes sociaux remis en cause et que le secteur des transports maritimes est soumis aux effets d''une internationalisation accentuée, Patrick Chaumette examine les sources historiques du droit social maritime, les répercussions de la construction communautaire sur le droit maritime français, ainsi que les rapports entre le droit commun du travail et les particularismes maritimes. Cet ouvrage de recherche, qui peut être également utilisé comme un manuel, traite plus particulièrement du contrat d''engagement maritime et des spécificités du travail à bord d''un navire.

Index', 'contrat maritime social mer', '#101B33', 'livre', 314, '2021-05-06 08:46:42', NULL, NULL),
(618, 'Mathématique et finances personnelles', '978-2-89461-906-3', 'Anonyme', 'Cenelière/McGraw-Hill', 2003, 'Français', 'Ouvrage', '378.51 MAT', 'Bibliothèque principale — Finance', NULL, 'mathematique finance personne', '#7A2E2E', 'livre', 458, '2021-05-11 10:40:10', NULL, NULL),
(619, 'Population and development review', '00987921', 'Anonyme', NULL, 2021, 'Anglais', 'Ouvrage', NULL, 'Bibliothèque principale', 'Population and Development Review is essential reading to keep abreast of population studies, research on the interrelationships between population and socioeconomic change, and related thinking on public policy. Its interests span both developed and developing countries, theoretical advances as well as empirical analyses and case studies, a broad range of disciplinary approaches, and concern with historical as well as present-day problems. It maintains a high level of readability, not sacrificing scholarship but focusing on ideas and insights rather than analytical technicalities. Through its commentaries, review essays, book reviews, and excerpts of prescient writings from the past, it contributes to the liveliness and critical depth of its field. An appreciative readership and strong citation counts attest to its value.

Book Review;shot review;document;', 'population development review', '#2E5E4E', 'livre', NULL, '2021-06-08 09:50:35', NULL, NULL),
(620, '1', NULL, 'Anonyme', NULL, 2021, 'Anglais', 'Ouvrage', NULL, 'Bibliothèque principale', 'Population and Development Review is essential reading to keep abreast of population studies, research on the interrelationships between population and socioeconomic change, and related thinking on public policy. Its interests span both developed and developing countries, theoretical advances as well as empirical analyses and case studies, a broad range of disciplinary approaches, and concern with historical as well as present-day problems. It maintains a high level of readability, not sacrificing scholarship but focusing on ideas and insights rather than analytical technicalities. Through its commentaries, review essays, book reviews, and excerpts of prescient writings from the past, it contributes to the liveliness and critical depth of its field. An appreciative readership and strong citation counts attest to its value.

Book review;short reviews;', 'population review development', '#5B3A7A', 'livre', NULL, '2021-06-08 09:58:00', NULL, NULL),
(621, 'Actualités juridiques : Revue ivoirienne d''information juridiques et judiciaires', '2414889X', 'Anonyme', NULL, 2020, 'Français', 'Ouvrage', NULL, 'Bibliothèque principale', 'Ce document est une revue juridique qui nous donne l''actualité juridique et judiciaire.', 'actualite justice judiciaire', '#8A5A00', 'livre', NULL, '2021-06-08 10:51:06', NULL, NULL),
(622, 'Recueil de textes : la loi relative au domaine foncier rural de Côte d''Ivoire et ses textes d''application', '978-2-918466-89-5', 'Léon Désiré ZALO', 'CNRS éditions', 2020, 'Français', 'Ouvrage', '349 ZAL', 'Bibliothèque principale — Droit', 'Depuis l’année 1998, la Côte d’Ivoire s’est dotée d’une loi spécialement dédiée à la sécurisation des terres rurales. Cette loi a été votée le 18 décembre 1998. Elle a été promulguée le 23 décembre de la même année par le Président de la République. Elle a été publiée au Journal Officiel le 14 janvier 1999. Il s’agit de la loi n° 98-750 du 23 décembre 1998 relative au domaine foncier rural. Trois (03) décrets portant application de cette loi ont été pris le 13 octobre 1999 auxquels s’est ajouté un décret pris en 2013 portant définition de la procédure de délimitation des territoires des villages. Le Gouvernement ne s’est pas arrêté en si bon chemin, car dans notre pays, plusieurs lois ont été votées dont les décrets d’application n’ont jamais été pris. Pour compléter le dispositif juridique réglementant le domaine foncier rural, quinze (15) arrêtés ont été pris au cours des années 2000 à 2005. Ce travail très riche qui offre les outils de la sécurisation des terres rurales est resté largement méconnu par les populations. A telle enseigne que les Gouvernements qui se sont succédés après l’année 1999 avaient décidé soit de dépoussiérer la loi relative au domaine foncier rural, soit d’en faire une relecture. Finalement, ces initiatives gouvernementales ont abouti à la modification de cette loi par l’adoption de la loi n° 2019-868 du 14 octobre 2019 et la prise de nouveaux décrets en 2019 en remplacement de ceux pris en 1999. Entre temps, un décret a été pris le 03 août 2016 portant création, attribution, organisation et fonctionnement de l’Agence Foncière Rurale dénommée AFOR. La loi n° 98-750 du 23 décembre 1998, les cinq (5) décrets et les quinze (15) arrêtés pris pour son application constituent la règlementation foncière rurale. Cette réglementation mérite d’être appliquée sur le terrain en raison des nombreux avantages qu’elle apporte aux populations surtout rurales. Toutefois, pour cela, elle doit être connue des populations. Aussi, avons-nous ressenti le besoin de réunir l’ensemble de ces textes dans un recueil. Ce recueil de textes est le complément indispensable de l’ouvrage intitulé « la sécurisation des terres rurales en Côte d’Ivoire » que nous venons de publier. Ces deux ouvrages, qui vont donc de paire, paraissent au même moment en vue de fournir aux populations de la Côte d’Ivoire les moyens qui doivent leur permettre de sécuriser leurs droits fonciers ruraux.', 'foncier rural texte domaine loi', '#3D4F5C', 'livre', 144, '2021-08-02 09:06:10', NULL, NULL),
(623, 'La sécurisation des terres rurales en Côte d''Ivoire', '978-2-918466-88-8', 'Léon Désiré ZALO', 'CNDJ', 2020, 'Français', 'Ouvrage', '349 ZAL', 'Bibliothèque principale — Droit', 'Le présent ouvrage, qui est un usuel sur le domaine foncier rural, présente l’état des lieux de cette matière sur la base d’un diagnostic effectué à travers les opérations expérimentales du Plan Foncier Rural et de la délimitation des terroirs villageois. Le domaine foncier rural est régi par des textes juridiques qui en présente la définition, la composition, les modalités d’accès, les modalités de sa mise en valeur et les procédures de délivrance des titres d’occupation et des titres de propriété. L’ouvrage présente, également, les Comités Sous-préfectoraux de Gestion Foncière Rurale et les Comités Villageois de Gestion Foncière Rurale qui sont des organes locaux de gestion des terres rurales. Par ailleurs, il présente la procédure de délimitation des territoires des villages qui est une opération inédite. Ainsi, cet ouvrage permettra à tous ceux qui désirent acquérir une parcelle de terrain rural d’être mieux informés afin de limiter au maximum les litiges ou autres conflits pouvant naitre de l’acquisition ou de l’occupation d’une terre du domaine foncier rural. Enfin, cet ouvrage est fortement recommandé aux autorités judiciaires, administratives et politiques ainsi qu’aux détenteurs de droits fonciers ruraux coutumiers, aux agriculteurs, aux autorités coutumières, aux investisseurs sur les terres rurales, aux bailleurs de fonds, aux organisations non gouvernementales, aux universitaires, aux juristes, aux sociologues, aux économistes et à toutes les personnes intéressées, aussi bien en Côte d’Ivoire que hors de la Côte d’Ivoire.', 'terre foncier rural securisation', '#6B2D5C', 'livre', 305, '2021-08-02 09:28:38', NULL, NULL),
(624, 'Management des systèmes d''information', '978-2-357-45226-8', 'Anonyme', NULL, 2016, 'Français', 'Ouvrage', '658.14 MAN', 'Bibliothèque principale — Management', 'Internationalement connu pour sa rigueur et son exhausivité, ce manuel propose une approche pluridisciplinaire des systèmes d''information (SI). Il explique comment les SI peuvent améliorer les prises de décision et accroître la rentabilité, permettant ainsi aux managers de tirer profit des systèmes d''information sur le plan tant stratégique qu''opérationnel. Toutes les composantes sont détaillées et analysées : le rôle des SI et les changements liés à Internet et aux outils informatiques ; les plateformes matérielles et logicielles ; les questions de stratégie et d''éthique ; les technologies de gestion des données et des communications : réseaux sans fil, sécurité, etc ; les processus de décision : systèmes d''aide à la décision, systèmes de gestion de la chaîne logistique, de la relation client, des connaissances, etc. Chaque chapitre commence par une étude de cas réelle qui introduit les notions développées par la suite. Le résumé à la fin de chaque chapitre, les exercices variés (questions de révision, exercices de synthèse, questions de réflexion, projets de commerce électronique), l''étude de cas de fin de chapitre et la bibliographie générale font de ce livre un manuel hautement pédagogique. L''adaptation francophone de la 13e édition se caractérise par : plus des deux-tiers des cas européens nouveau. ; une prise en compte des avancées technologiques et de leurs effets cloud computing, m-commerce (mobile-commerce) avec les smart-phones et les tablettes, applications en mode "client léger", Big Data, réseaux sociaux grand public (tels que Facebook) et professionnels (comme LinkedIn) ; des compléments originaux sur la continuité opérationnelle et les plans de secours, l''alignement stratégique, les formes d''externalisation, etc ; la dimension "globalisation", notamment dans les articulations dites de "glocalisation" (tensions entre le niveau global et le niveau local) ; l''analyse des réalités européennes et françaises en matière de conformité (compliance) des SI vis-à-vis des lois, normes et règles nationales et internationales, y compris en termes éthiques et sociétaux (CNIL, par exemple) ; une substitution des statistiques américaines par des statistiques françaises, européennes ou mondiales ; un glossaire et une bibliographie des terminologies et publications européennes et francophones, remis à jour.

Bibliogr.;Index;', 'management systeme information', '#101B33', 'livre', 666, '2021-08-02 09:48:59', NULL, NULL),
(625, 'La boite à outils du marketing digital', '978-2-10-080596-9', 'Sthéphane TRUPHEME, Philippe GAUSTAUD', 'Dunod', 2020, 'Français', 'Ouvrage', '658.8 TRU', 'Bibliothèque principale — Marketing', 'Soixante outils pour saisir toutes les opportunités du marketing digital : choisir la meilleure plate-forme pour un site Internet, collecter des données et cibler la publicité, être présent sur le mobile, utiliser les réseaux sociaux ou encore gérer une réputation et répondre aux clients.', 'marketing digital outils data', '#1F4E79', 'livre', 191, '2021-08-02 10:16:19', NULL, NULL),
(626, 'La boite à outils du leadership', '978-2-10-075894-4', 'Jean-Pierre TESTA, Jérôme LAFARGUE, Virginie TILHET-COARTET', NULL, 2017, 'Français', 'Ouvrage', '658.11 TES', 'Bibliothèque principale — Management', 'Management et leadership. Faire la différence entre managers et leaders. Autodiagnostic. Développer son leadeship personnel. Clarifier son rôle de leader. Réussir ses premiers pas. La boussole de la légitimité du leader. Se focaliser sur son cercle d''influence. Être proactif face à une figure d''autorité. La matrice des coefficients multiplicateurs. La structuration du temps. Nettoyer les filtres de perception. Développer l''estime de soi. Connaître son style d''affirmation de soi. Savoir dire non. Savoir recevoir une critique.Définir une vision, un projet. Le cône des objectifs. Passer de la vision au plan d''action. Communiquer sa vision. La méthode 3D pour structurer sa présentation. La méthode 3P pour réussir son introduction. Etablir la connivence avec l''auditoire. Développer sa présence. Augmenter son impact par la communication non verbale. Utiliser des effets non persuasifs. Fédérer autour de la vision. Les 3 leviers d''influence. Les leviers d''influence de Burke. La dynamique de création de l''équipe. Connaître les préférences cérébrales de ses interlocuteurs. Le contrat triangulaire. La méthode des intérêts. Avoir une conviction,une passion. La cartographie des acteurs. Créer une dynamique de changement. Développer son charisme en s''inspirant des modèles. Remettre en cause les paradigmes. Techniques de recadrage. Mettre en pouvoir. L''Empowerment. Développer la maturité relationnelle. Créer un climat propice. Contractualiser le coaching. Les niveaux d''écoute. Encourager. Le signe de reconnaissance. Donner du feedback.', 'leadership methode approfondissement', '#7A2E2E', 'livre', 189, '2021-08-02 10:50:07', NULL, NULL),
(627, 'Revue juridique et politique des états francophones', '17662516', 'Anonyme', NULL, 2020, 'Français', 'Ouvrage', NULL, 'Bibliothèque principale', 'Ce document nous parle de la juridiction politique des états francophones.', 'justice politique doctrine', '#2E5E4E', 'livre', NULL, '2021-08-02 11:52:44', NULL, NULL),
(628, 'Penant', '0336-1551', 'Anonyme', NULL, 2020, 'Français', 'Ouvrage', NULL, 'Bibliothèque principale', 'Ce document nous parle de l''arbitrage et des modes alternatifs de règlement de différends.', 'arbitrage mode alternatif differends', '#5B3A7A', 'livre', NULL, '2021-08-02 12:16:45', NULL, NULL),
(629, 'Aménagement,décentralisation et développement local en Afrique Subsaharienne', '978-2-343-21277-7', 'Moustapha SOUMAHORO', 'Harmattan', 2020, 'Français', 'Ouvrage', '361 SOU', 'Bibliothèque principale — Etude de développement', 'Le développement local implique la participation maximale des personnes ou des groupes sociaux à la définition du bien-être auquel ils aspirent et à l''élaboration des stratégies permettant d''atteindre cet objectif. L''aménagement correspond à une volonté collective de corriger les déséquilibres d''un espace tant local que régional ou national. Cet ouvrage collectif souhaite contribuer au débat sur les conditions favorables à l''élaboration d''une dynamique locale de développement en Afrique pour améliorer les conditions de vie des populations

Bibliogr.;', 'developpement decentralisation local afrique', '#8A5A00', 'livre', 446, '2022-02-18 11:31:06', NULL, NULL),
(630, 'Agriculture,Pêche et développement local en Afrique subsaharienne', '978-2-343-22495-4', 'Moustapha SOUMAHORO', 'Editions L''Harmattan', 2021, 'Français', 'Ouvrage', '361 SOU', 'Bibliothèque principale — Etude de développement', 'Agriculture, pêche et développement local en Afrique subsaharienne Le développement local est un processus dans lequel les acteurs locaux participent au façonnement de leur milieu avec un but : améliorer leur qualité de vie en tenant compte des dimensions socioéconomiques, culturelles, politiques et environnementales. La matérialisation de l''initiative de développement local repose sur la mobilisation des ressources locales à travers les activités comme l''agriculture ou la pêche. Même si, en Afrique subsaharienne, l''agriculture et la pèche répondent à la satisfaction des besoins alimentaires, la mobilisation des excédents agricoles et halieutiques destinés aux marchés permet de générer des ressources financières susceptibles d''être investies dans l''amélioration des conditions de vie des populations. Là réside toute la pertinence de l''agriculture et de la pêche dans un contexte de développement local. Cet ouvrage a pour objectif de contribuer au débat sur les conditions favorables à l''élaboration d''une dynamique locale de développement en Afrique par la convocation des synergies susceptibles de porter les aspirations locales à leurs matérialisations concrètes. Par conséquent, l''agriculture et la pêche constituent non seulement les moteurs économiques et sociaux mais aussi des véhicules de transformations du territoire et du cadre de vie de nombreuses populations rurales et citadines en Afrique. Les performances de l''agriculture et de la pêche constituent des indicateurs de la vitalité des communautés et le socle de leur capacité à se doter d''un ensemble de moyens pour améliorer leur condition de vie à travers un processus d''autonomisation et de prise en charge d''initiatives individuelles ou collectives. Un ouvrage pour comprendre les réalités en cours en Afrique subsaharienne.

Bibliogr.;', 'agriculture peche developpement local afrique subsaharienne', '#3D4F5C', 'livre', 312, '2022-02-18 12:26:29', NULL, NULL),
(631, 'Population and development review', NULL, 'Anonyme', NULL, 2021, 'Français', 'Ouvrage', NULL, 'Bibliothèque principale', NULL, 'population development review', '#6B2D5C', 'livre', NULL, '2022-02-18 12:50:30', NULL, NULL),
(632, 'Droit des affaires : Business law', '978-2-924710-35-7', 'Anonyme', 'Edition Wilson &Lafleur-Martel Iée', 2021, 'Français', 'Codes', '346.07 DRO', 'Bibliothèque principale — Droit', 'Loi canadienne sur les sociétés par actions Loi sur la liquidation des compagnies Loi sur les compagnies et les règlements applicables Loi sur les valeurs mobilières Règlement d’application de la Loi sur la publicité légale des entreprises Règlement sur les sociétés par actions de régime fédéral Loi sur les sociétés par actions Loi sur la publicité légale des entreprises

Bibiliogr.;Annexe;', 'droit business commerce', '#101B33', 'livre', 2088, '2022-02-21 09:19:38', NULL, NULL),
(633, 'Code criminel : Criminal code', '978-2-89689-556-4', 'Simon REID, Lise SAINTONGE-POITEVIN', 'Edition Wilson &Lafleur-Martel Iée', 2021, 'Français', 'Codes', '345.05 REI', 'Bibliothèque principale — Droit', 'Comprend les textes suivants incluant ceux exigés par l’École du Barreau : Code criminel Loi réglementant certaines drogues et autres substances Loi sur l’identification des criminels Loi sur la preuve au Canada Loi sur le casier judiciaire Règlement de la Cour du Québec Règles de procédure de la Cour supérieure du Québec, Chambre criminelle Règles de la Cour d’appel du Québec en matière criminelle', 'crime terrorisme', '#1F4E79', 'livre', 2256, '2022-02-21 09:52:47', NULL, NULL),
(634, 'Le droit maritime dans la zone CEMAC', '978-2-343-14948-6', 'Eric DIBAS-FRANCK', 'Editions L''Harmattan', 2018, 'Français', 'Ouvrage', '341.45 DIB', 'Bibliothèque principale — Droit', 'Volontairement limité au Droit maritime dans la Communauté économique et monétaire de l''Afrique centrale (CEMAC), cet ouvrage a pour ambition de faire le point sur la construction du Droit maritime dans cette zone en scrutant, régulièrement, le Code communautaire de la marine marchande. Les grands problèmes contemporains du Droit maritime comparé ou international y trouvent des réponses précises. Le livre est également enrichi d''une jurisprudence inédite ainsi que de la doctrine la plus prestigieuse. Il contribuera à ce que le Droit maritime communautaire puisse jouer le rôle d''un Droit au service du développement dans la zone CEMAC. Passant en revue le Code CEMAC de la marine marchande, l''ouvrage est divisé en cinq titres : le premier est consacré au navire, le second aux évènements de mer, le troisième est relatif aux professions maritimes et aux professions auxiliaires du transport maritime, le quatrième à l''exploitation commerciale du navire, enfin le titre cinq est consacré à la pollution marine. Éric Dibas-Franck est docteur en Droit privé. Titulaire d''un DEA en Droit privé de l''économie et d''un DEA en Droit public de La faculté de Droit et de Science politique de Reims, il est chargé de cours en Droit maritime à la faculté de Droit de l''Université Marien-Ngouabi de Brazzaville. Président de l''Association congolaise du Droit maritime, l''auteur est arbitre OELADA et au centre de médiation et d''arbitrage du Congo (CEMACO). Il est par ailleurs codirecteur de publication de la Revue africaine des affaires maritimes et des transports et ancien président des experts du Congo pour la révision du Code de la marine marchande de la Communauté économique et monétaire de l''Afrique centrale.

Index', 'droit maritime zone cemac port', '#7A2E2E', 'livre', 252, '2022-10-05 10:10:00', NULL, NULL),
(635, 'Dictionnaire de droit maritime', '978-2-7535-0015-0', 'Alain LE BOYON', 'PUR', 2004, 'Français', 'Dictionnaire', '341.45 LEB', 'Bibliothèque principale — Droit', 'La circulation des marchandises se réalise, pour une part importante, par voie de mer. Cependant, le droit qui réglemente cette activité demeure encore largement méconnu. Ce Dictionnaire de droit maritime se propose ainsi d''initier le lecteur, sous une forme originale, à l''essentiel de cette discipline : navire, affrètement et transport, assurances, événements de mer, ventes maritimes, auxiliaires... Les textes nationaux et internationaux applicables sont systématiquement rappelés. L''ouvrage s''adresse à un large public : étudiants des seconds et troisièmes cycles des facultés de droit ou instituts spécialisés, praticiens du droit, opérateurs maritimes, importateurs ou exportateurs... Alain Le Bayon, agrégé de droit privé et de sciences criminelles, a successivement enseigné aux facultés de droit de Tunis et de Brest. Il a dirigé le Diplôme d''études supérieures spécialisées de droit des activités maritimes.', 'droit maritime port mer', '#2E5E4E', 'livre', 280, '2022-10-05 10:45:53', NULL, NULL),
(636, 'Le droit de l''urbanisme littoral', '978-2-86847-722-4', 'Jean-Marie BECET', 'PUR', 2002, 'Français', 'Ouvrage', '341.45 BEC', 'Bibliothèque principale — Droit', 'En un quart de siècle, le littoral est devenu un espace essentiel et suroccupé, sur lequel se nouent des conflits forts importants d''occupation de l''espace. Les intérêts des uns et des autres, gestionnaires, utilisateurs divers, défenseurs de l''environnement, touristes, apparaissent opposés. Les pouvoirs publics eux mêmes sont souvent en désaccord : les élus locaux considèrent fréquemment, en effet, que les autorités d''État qui, au nom de l''intérêt général, élaborent et tentent de faire appliquer des règles générales, les empêchent de répondre correctement à la modification de l''ampleur et des modes de la consommation touristique et de l''activité économique. Ce livre a pour ambition de présenter, le plus complètement mais le plus simplement possible, les réponses aujourd''hui fournies par le droit à la question fondamentale : où et comment est-il encore possible de construire sur le littoral ? À ce titre, sont d''abord étudiés dans le détail les règles et principes fixés par la loi n° 86-2 du 3 janvier 1986 relative à l''aménagement, à la protection et à la mise en valeur du littoral. Mais le législateur retient parfois des notions imprécises : espaces proches du rivage, espaces remarquables, coupures d''urbanisation, etc., il faut donc que le juge administratif, espèce après espèce, donne leur sens pratique aux expressions législatives plus ou moins floues, ce qu''il fait en étendant au maximum l''aspect " protection " au détriment de l''aspect " développement ". Les principales décisions rendues seront analysées. Là où il est encore possible d''urbaniser, la gestion intégrée du littoral doit comprendre les différents paramètres des projets d''aménagement. Seront ainsi présentés, ensuite, les différents schémas de planification stratégique qui fixent ces divers éléments. Le livre de Jean-Marie Bécet intéressera donc un public très diversifié : élus et responsables des collectivités locales, représentants des organismes professionnels ou des mouvements associatifs, universitaires, promoteurs immobiliers et, d''une manière générale, tous ceux qui se sentent concernés par le littoral. La manière dont est conçu l''ouvrage le rend accessible à tous ces lecteurs potentiels.

Bibliogr.;', 'droit urbanisme littoral mer', '#5B3A7A', 'livre', 254, '2022-10-05 11:07:07', NULL, NULL),
(637, 'L''Evolution des transports maritimes en Afrique de l''Ouest et du Centre (1968-2018)', '978-2-343-15611-8', 'Me. Serigne Thiam DIOP', 'L''Harmattan', 2018, 'Français', 'Ouvrage', '341.45 DIO', 'Bibliothèque principale — Droit', 'Le fait marquant jusqu''en 1974 a été la suprématie des armements européens membres des conférences maritimes qui transportaient la quasi-totalité des cargaisons générées par le commerce extérieur des pays africains en appliquant d''une façon unilatérale et abusive des taux de fret. Pour instaurer un nouvel ordre maritime international, la CNUCED a adopté en 1974 le code de conduite des conférences maritimes, chargé de réguler le système. Les pays de Afrique de l''Ouest et du Centre ont adopté à leur tour en 1975, la "Charte d''Abidjan" dont l''objectif était de mettre en application ledit code. Voyant leurs intérêts menacés, certains armements et opérateurs maritimes européens ont réagi à partir de 1992 pour remettre en cause les acquis découlant de ces différentes initiatives. D''où le combat que les pays africains continuent de mener depuis, 1968 à armes inégales, d''une façon souvent désordonnée, face à leurs partenaires maritimes européens. Ce livre retrace l''histoire des transports maritimes en Afrique de l''Ouest et du Centre de 1968 à 2018. De manière exhaustive, l''auteur revient sur les combats victorieux, les échecs et les compromis menés par les acteurs gouvernementaux et associatifs en Afrique. Il étudie également le fonctionnement des organismes africains du secteur des transports maritimes, les difficultés qu''ils rencontrent, les défis qu''ils ont permis de relever et les perspectives qui s''ouvrent aux pays africains, dans un secteur en pleine mutation.

Annexe', 'transport mer port afrique ouest', '#8A5A00', 'livre', 394, '2022-10-05 11:54:53', NULL, NULL),
(638, 'Le contrat d''assurance maritime à Rouen dans l''Ancien droit', '978-2-370-32155-8', 'Alix RODET-PROFIT', 'Institut Universitaire Varenne', 2018, 'Français', 'Ouvrage', '341.45 ROD', 'Bibliothèque principale — Droit', 'L''assurance maritime, première forme d''assurance connue, s''est développée à la fin du Moyen-Âge et a gagné l''ensemble de l''Europe au XVIe siècle. En France, Rouen fut la seule ville à être dotée d''un greffe des assurances, dès 1556, ce qui en fait un lieu de choix pour l''étude de ce contrat. Le caractère aléatoire de l''assurance a posé très tôt le problème de l''équilibre des intérêts des parties. D''une part, l''assuré devait pouvoir bénéficier de garanties suffisantes pour recourir à l''assurance. Il s''agissait, d''autre part, de protéger l''assureur qui supportait les risques de l''expédition et se trouvait particulièrement dépendant de la bonne foi de son assuré. Aux côtés de leur « commis aux assurances », les marchands rouennais ont alors élaboré diverses solutions. L''ordonnance de la Marine de 1681 a également proposé différentes mesures pour promouvoir ce contrat tant auprès des assurés que des assureurs. L''assurance maritime a alors évolué sous l''influence conjuguée des juges et des marchands, toujours soucieux de trouver un équilibre contractuel.', 'contrat assurance droit maritime', '#3D4F5C', 'livre', 528, '2022-10-05 12:21:44', NULL, NULL),
(639, 'Les réfugiés dans le monde : Cinquante ans d''action humanitaire', '978-2-7467-0046-8', 'Anonyme', 'Haut Commissariat des Nations Unies pour les réfugiés', NULL, 'Français', 'Ouvrage', '341.67 REF', 'Bibliothèque principale — Droit', 'Réfugiés ou déplacés, ils sont aujourd''hui plus de 20 millions, contraints à l''exil, victimes de persécutions, de conflits armés, et d''autres formes de violation des droits de l''homme. Confronté à leur détresse le Haut Commissariat des Nations Unies pour les réfugiés tente, depuis 50 ans, de leur porter secours. De la fuite des réfugiés hongrois en 1956 aux déplacements forcés de millions de personnes dans la région des Grands Lacs en Afrique, au Kosovo, en Tchétchénie ou au Timor-Oriental en 1999, cet ouvrage rappelle cas par cas, territoire par territoire, ces situations extrêmes. Il examine le rôle de la communauté internationale, la genèse des institutions consacrées à la protection des réfugiés et l''évolution du droit international. Il aborde, enfin, les grands défis du XXIe siècle, comme les migrations de population en ex-Union soviétique ou les politiques d''asile de plus en plus restrictives adoptées en Europe et en Amérique du Nord. Pour la première fois le HCR porte un regard global sur l''action menée depuis sa création dans le monde entier, et met en lumière l''urgence de trouver, demain, une solution aux problèmes des déplacements forcés.

Index', 'immigrant guerre action humanitaire monde', '#6B2D5C', 'livre', 337, '2022-10-10 11:19:20', NULL, NULL),
(640, 'Droit maritime', '978-2-275-03876-6', 'Pierre BONASSIES, Chritian SCAPEL', 'LGDJ,Lestenso éditions', 2016, 'Français', 'Ouvrage', '341.45 BON', 'Bibliothèque principale — Droit', 'Ce qui caractérise le présent ouvrage, c''est d''abord l''ampleur des perspectives qui l''encadrent, les auteurs ayant accordé une large place tant au droit international (droit de la mer) qu''au droit européen. C''est aussi son caractère concret. Sans fuir aucunement les analyses théoriques, comme en matière de statut du capitaine ou de clauses d''arbitrage, les auteurs ont enrichi leur texte de très nombreuses références jurisprudentielles. Ils ont conduit leur réflexion non seulement à partir des textes et de leur appréhension par la doctrine, mais surtout à partir des décisions des tribunaux : juridictions de l''ordre judiciaire et, si nécessaire, comme en matière d''affrètement, juridictions arbitrales ; juridictions françaises et de common law. Ils ont cependant su garder leurs distances par rapport à la jurisprudence, critiquée quand ils l''ont jugé pertinent. C''est le même souci du concret qui les a conduits à accorder une grande place aux problèmes de contentieux, en particulier en matière de contrat de transport de marchandises et plus spécialement à l''action en responsabilité contre le transporteur. Par là, cet ouvrage sera utile aux étudiants, en particulier à ceux de troisième cycle (master 2) et aux praticiens français et internationaux qui y trouveront une source précieuse de références. Cette troisième édition prend en compte en particulier les évolutions du droit de la mer (apport de la décision Erika, développement de la répression de la piraterie), comme la renumérotation des textes du droit maritime français par le Code des transports. Elle informe aussi le lecteur des nombreuses modifications apportées depuis 2010 au droit français en maints domaines (nationalité du capitaine, régime de la commission de transport, régime de l''action en responsabilité contre le transporteur de marchandises, régime du transport maritime de passagers et contrats de croisière). Elle précise enfin l''apport des Règles de Rotterdam.', 'droit droit transports', '#101B33', 'livre', 1056, '2022-10-17 12:04:09', NULL, NULL),
(641, 'Le contrat de transport routier de marchandises sous bannière de l''OHADA et à la lumière de la CMR européenne', '978-2-343-05440-7', 'Gaston NGAMKAN', 'L''HARMATTAN', 2015, 'Français', 'Ouvrage', '343.094 NGA', 'Bibliothèque principale — Logistique', 'Largement inspiré de la convention adoptée à Genève le 19 mai 1956, l''Acte uniforme relatif aux contrats de transport routier de marchandises règne, sans partage, dans l''espace OHADA depuis le 1er janvier 2004. Il régente aussi bien les transports domestiques que les transports inter-Etats, voire les transports internationaux. Le contrat de transport est donc examiné sous tous les aspects importants, depuis la prise en charge jusqu''à la livraison.', 'transport routier ohada cmr', '#1F4E79', 'livre', 422, '2022-10-17 12:54:13', NULL, NULL),
(642, 'L''Exécution du contrat de transport maritime de marchandises endroit marocian et en droit Français', '978-2-7111-3365-9', 'Abdellah ABOUSSOROR', 'LexisNexis', 2001, 'Français', 'Ouvrage', '387.5 ABO', 'Bibliothèque principale — Droit', 'Pourquoi l''exécution du contrat ? C''est le but de tout accord, dans la mesure où c''est grâce à sa bonne exécution que les parties vont se libérer définitivement de leurs obligations contractuelles, voire professionnelles. Pourquoi en droit comparé ? Le droit comparé n''est-il pas un facteur de richesse et de rapprochement entre les peuples ? Le droit des transports est certainement une des branches de la science du droit qui se prête le mieux aux études de droit comparé et où le besoin de cette méthode se fait particulièrement sentir. L''intérêt de ce livre provient donc du fait que le problème précis de l''exécution du contrat de transport maritime de marchandises n''avait jamais été, à ce jour, analysé d''une manière synthétique et exclusive. Mais l''intérêt du travail provient de l''approche propre de l''auteur, qui prend le lecteur par la main pour l''aider à franchir les passages et chenaux, souvent mal balisés, de l''exécution du contrat de transport maritime de marchandises : la loi applicable à l''exécution du contrat, le contenu de l''exécution par le transporteur, le contenu de l''exécution par les ayants droit à la marchandise. Le caractère original de ce livre est l''importance que l''auteur donne aux données concrètes et pratiques, approche très appréciable et rare pour un tel sujet. De surcroît, l''auteur a su utiliser son expérience pour enrichir ses analyses. Ce livre présente un exposé complet systématique et précis du droit de l''exécution du contrat de transport maritime de marchandises. Il sera d''un grand intérêt pour tous ceux qui s''intéressent au droit maritime : juristes, marins, assureurs, professionnels du transport maritime et enseignants. Par sa double culture juridique marocaine et française et par sa qualité de praticien, l''auteur a montré en quoi les solutions ainsi analysées sont aptes à répondre aux besoins de la pratique et aux intérêts des armateurs, des chargeurs et réceptionnaires, des collectivités portuaires, etc. La bonne exécution du contrat restera toujours l''élément crucial de l''image de marque et de la compétitivité de toute entreprise.', 'contrat transport maritime marchandise', '#7A2E2E', 'livre', 548, '2022-10-17 13:47:00', NULL, NULL),
(643, 'Transport logistique', '978-2-381-97156-8', 'Patrick MIANI, Nadine VENTURELLI', 'Le Génie', 2021, 'Français', 'Ouvrage', '355.41 MIA', 'Bibliothèque principale — Logistique', '81 fiches pour tout savoir sur le transport et la logistique : routier, ferroviaire, fluvial, maritime, aérien, gestion des entrepôts, passage en plateforme, commerce international, douane. Cette 10e édition intègre de nombreuses mises à jour concernant entre autres : la modification de la réglementation sociale européenne (règlement UE 2020/1054 du 15/07/2020), le quatrième paquet ferroviaire, les règles Incoterms® 2020, le BREXIT... Conforme au référentiel du "BTS Gestion des transports et logistique associée (GTLA)", cet ouvrage a été conçu pour préparer les examens du BTS GTLA, DUT Gestion Logistique et Transport, "Bac pro Organisation de transport de marchandises" (OTM), "Transport routier de marchandises" et capacité "Commission de transport". Il reprend l''ensemble des programmes sous forme de fiches de synthèse qui présentent toutes les notions clés à retenir. Complet et facile d''accès, il permet d''aborder les examens en toute sérénité.', 'transport logistique transport routier', '#2E5E4E', 'livre', 253, '2022-10-17 16:40:33', NULL, NULL),
(644, 'Le transport maritime', '978-2-375-63155-3', 'Nadine VENTURELLI, Hugo PONS', 'Le Génie', 2018, 'Français', 'Ouvrage', '343.096 VEN', 'Bibliothèque principale — Droit', 'Cet ouvrage traite du transport maritime de marchandises et aborde l''essentiel des points suivants : - Les moyens matériels et humains mis en oeuvre : du navire aux différents intervenants en passant par les océans et les ports ; - Les techniques d''exploitation : du cadre réglementaire à l''offre commerciale en passant par la construction de cette offre ; - Les relations contractuelles : du contrat de transport ou d''affrètement au contrat d''assurance. L''ouvrage est complété par des exercices après chaque chapitre et par un lexique.', 'transport maritime navire port', '#5B3A7A', 'livre', 162, '2022-10-17 16:56:09', NULL, NULL),
(645, 'Sous-traitance et transport', '978-2-7111-3366-6', 'Laurent GUIGNARD', 'LITEC', 2001, 'Français', 'Ouvrage', '343.093 GUI', 'Bibliothèque principale — Logique', 'La sous-traitance est omniprésente en matière de transport dans chacun des modes. Elle y reste cependant une réalité mai connue, voire insaisissable. Il est vrai que l''approche doctrinale traditionnelle ne porte guère à l''étudier. Dans cette approche, en effet tout transporteur qui sous-traite est ipso facto commissionnaire de transport ; or le commissionnaire ne sous-traite pas lorsqu''il s''adresse à un transporteur, il exécute sa mission. Le présent ouvrage - le premier sur le sujet - part du postulat inverse : la commission de transport n''est rien d''autre qu''un statut spécial du "sous-traiteur", et le transporteur peut sous-traiter en tant que tel au regard du droit privé. La grille de lecture ainsi proposée permet d''éclaircir la question des rapports entre transport et commission de transport, qui est l''une des plus anciennes et difficiles du droit des transports. Elle permet également de rapprocher les solutions du droit français de celles retenues dans les conventions internationales en matière de transport, qui pourtant ignorent le contrat de commission. Ces enseignements n''intéressent pas seulement les spécialistes de la matière. Dans tous les cas, en effet la solution consiste à refouler l''application entre extrêmes du droit commun de la responsabilité civile délictuelle. La sous-traitance des opérations de transport est juridiquement neutre en ce sens que le régime de responsabilité de l''opérateur est toujours le même, qu''il traite en direct avec le client - comme commissionnaire ou comme transporteur - ou qu''il intervienne comme sous-traitant. Il y a là un exemple de solution alternative à celle retenue en droit commun. Ce particularisme ne doit pas faire illusion. Si le droit des transports règle depuis longtemps le problème de la responsabilité, il a attendu 1998 pour s''attaquer - en transport routier de marchandises, où les problèmes sont les plus aigus - à celui du paiement du sous-traitant, et 2001 pour y doter la sous-traitance d''un contrat type. Il reste agité aujourd''hui par des requalifications judiciaires périodiques de faux contrats de sous-traitance en contrats de travail ou de location avec délit de marchandage. La sous-traitance n''est donc pas encore maîtrisée dans le domaine des transports. Au moins sa théorie générale est-elle désormais faite.', 'transport sous traitance garantie', '#8A5A00', 'livre', 700, '2022-10-17 17:19:26', NULL, NULL),
(646, 'La piraterie maritime : Droit,pratique et enjeux', '978-2-311-01056-5', 'Philippe CHAPLEAU, Jean-Paul PANCRACIO', 'Vuibert', 2014, 'Français', 'Ouvrage', '341.45 CHA', 'Bibliothèque principale — Droit', 'Après avoir sévi dans l’océan Indien, les pirates font désormais des ravages dans les mers et détroits d’Asie et dans le golfe de Guinée. Décider de combattre le phénomène, c’est accepter de mettre en œuvre un arsenal juridique, technologique et humain cohérent. Lutter efficacement contre le phénomène, c’est accepter de déployer, dans la durée, des moyens financiers et matériels au profit des États côtiers et des navigateurs. C’est aussi reconnaître les limites des actions multilatérales de prévention, qu’elles soient politiques ou tactiques. Les actions multilatérales n’ayant que modérément réussi à enrayer le développement du phénomène, le recours à des solutions privées s’est développé : fortification des navires, installation d’équipements de dissuasion non létale et, surtout, embarquement d’équipes armées fournies par des sociétés spécialisées. Cette dernière mesure, efficace comme en témoignent les chiffres et désormais acceptée par de nombreux États, est-elle juridiquement viable et en harmonie avec le droit de la mer ? Doit-elle s’effectuer en dehors du cadre d’intervention de l’État ou bien, à l’inverse, s’inscrire dans une délégation multilatérale de services de protection armée, la sécurité des mers restant une fonction en partage et du ressort exclusif des États ? Des États qui, comme d’autres acteurs (compagnies d’assurances, sociétés de sécurité), semblent trouver un intérêt individuel à lutter contre la piraterie. « La qualité de cet ouvrage, fait de rigueur et de hauteur de vue, préfigure ce que doit devenir l’analyse des problématiques de sûreté des entreprises, c’est-à-dire une tâche rassemblant toutes les compétences par-delà des clivages usés et inaptes à offrir un discours crédible dans le siècle d’une mondialisation aux multiples visages, tantôt enthousiasmants, tantôt inquiétants. » (Extrait de la préface d’Éric Delbecque)

Annexe', 'mer droit maritime port piraterie', '#3D4F5C', 'livre', 224, '2022-10-18 09:05:32', NULL, NULL),
(647, 'Piraterie maritime d''aujourd''hui : Afrique et indo-pacifique', '978-2-360-93115-6', 'Olivier D''AUZON', 'VA presse', 2021, 'Français', 'Ouvrage', '341.45 DAU', 'Bibliothèque principale — Droit', 'C''est par la mer, assurait Jules Michelet, qu''il convient de commencer toute géographie.?» L''actualité des menaces maritimes pesant sur nos économies globalisées, plus que jamais tributaires de la maritimisation des échanges et de nos modes de vie. Terrorisme, piraterie, cybercrime, trafic organisé d''êtres humains, narcotrafic international, trafic illicite de déchets, d''armes ou encore de biens contrefaits, fraudes, pêche illégale, pollution expriment les multiples facettes d''une activité criminelle. En Afrique, comme dans le reste du monde, le domaine maritime est l''élément vital de l''économie et, dans de nombreux cas, un élément central de la sécurité et de la souveraineté alimentaires. La piraterie demeure un problème grave à l''échelle du continent. Alors que beaucoup pensent que la piraterie se poursuit au large des côtes somaliennes et beaucoup pensent qu''elle a été vaincue. Les deux assertions sont fausses. La piraterie est un problème terrestre présentant des symptômes maritimes et, même si les symptômes ont changé, les problèmes persistent. Qu''il s''agisse de contrebande de charbon de bois, de trafic d''armes ou d''attaques contre des navires engagés dans d''autres activités illicites, de nombreux acteurs qui ont commis des actes de piraterie il y a dix ans continuent de commettre des crimes maritimes. Il existe un lien inextricable entre la sécurité maritime, la gouvernance maritime et l''économie maritime. L''insécurité maritime a un coût stratégique et économique (vulnérabilité du commerce mondial, prolifération des réseaux criminels, augmentation des assurances pour les armateurs), mais aussi un coût humain (équipages menacés, populations locales empêchées de vivre du commerce de leur pêche). La coopération dans le domaine de la sécurité maritime constitue donc un élément essentiel du partenariat qu''entretient la France avec les pays riverains du golfe de Guinée, de l''océan Indien comme de l''Indo-Pacifique.', 'piraterie mer navire afrique', '#6B2D5C', 'livre', 222, '2022-10-18 09:27:41', NULL, NULL),
(648, 'Contribution à l''étude juridique des concessions portuaires', '978-2-343-04834-5', 'Seka Clément ABA', 'L''Harmattan', 2015, 'Français', 'Ouvrage', '341.45 ABA', 'Bibliothèque principale — Droit', 'L''adaptation des ports maritimes aux nouvelles donnes du commerce international, ne peut se réaliser sans une implication des opérateurs privés dans la gestion des activités portuaires. Cette participation exige que les activités industrielles et commerciales des ports leur soient confiées par le biais de montages juridiques efficients. Parmi ceux-ci, les concessions portuaires apparaissent comme les outils juridiques offrant un cadre d''accueil, en termes de performance et de rentabilité des activités économiques dans les ports maritimes. Or, aujourd''hui, le problème de la qualification juridique de ces concessions portuaires semble se poser dans la mesure où règne un désordre juridique en droit administratif. Cet ouvrage vise, ainsi, à apporter un éclairage à la question. Son introduction générale expose, d''abord, la notion de concession portuaire et aborde ensuite l''objectif de cette étude en mettant l''accent sur sa problématique : le contrat de concession dans les ports peut-il être classé dans une famille juridique préétablie et être rattaché à une catégorie juridique préexistante ? Pour répondre à cette question, la première partie de cette thèse s''est attachée à mettre en relief la diversité des éléments caractéristiques des concessions portuaires. Cette opération d''identification a mis l''accent sur les éléments essentiels et ceux qui sont non essentiels permettant la qualification juridique des concessions portuaires. Mais, cette qualification théorique ne peut être judicieuse et cohérente que si elle est confrontée à la constante évolution de la pratique des montages concessifs réalisés par les opérateurs économiques dans les ports. C''est à cette grille d''analyse que s''est livrée la seconde partie de cette thèse. Elle a, ainsi, porté sur la diversité de la pratique concessive dans les ports maritimes français et africains. Aussi, ont été examinés les montages concessifs dans les ports français en comparaison avec ceux utilisés dans les ports Européens (Anvers, Rotterdam, Hambourg) et dans les ports de l''Afrique notamment en Côte d''Ivoire, au Sénégal, au Cameroun, en Algérie et au Maroc.

Bibliogr.;Annexe;', 'droit maritime port mer navire', '#101B33', 'livre', 692, '2022-10-18 09:52:41', NULL, NULL);
INSERT INTO _xl_notices (pmb_id, titre, isbn, auteur, editeur, annee, langue, categorie, cote, localisation, resume, mots_cles, couleur, type_document, nb_pages, date_ajout, filiere, cycle) VALUES
(649, 'Le droit maritime comparé', '978-2-275-02894-1', 'Hassania CHERKAOUI', 'A.M.D.M.A', 2014, 'Français', 'Ouvrage', '341.45 CHE', 'Bibliothèque principale — Droit', 'Le premier ouvrage qui rassemble différents droits maritimes de 19 pays, apportant une richesse à celui-ci par une réflexion juridique, doctrinale et jurisprudentielle sur les différentes questions qui ont été traitées et analysées en droit maritime marocain. Le fruit de huit ans de travail universitaire. L''ouvrage prend en compte les données nouvelles dans tous les domaines du droit maritime tout en restant fidèle à l''approche classique consacrée par les plus éminents auteurs. Hassan/a CHERKAOUI, Docteur d''Etat en Droit et Professeur Universitaire, forte d''une expérience de 35 années d''enseignement du droit, est une juriste reconnue à l''échelle international par ses interventions et ses publications qui, aujourd''hui, font autorité dans des pays à vocation maritime, comme la Grande Bretagne, la France, les Etats-Unis d''Amérique ou encore la Chine Avec la contribution de : Pr. Andrew Tulloch d''Australie, Pr. Fatima Boukhatmi d''Algérie, Me..Gaston Ngamkan du Cameroun, Pr. Si Yuzhuo de Chine, Pr. Pierre Bonassies de France, Me. Kyriki Noussia de Germany, Me. Christina Zournatzi de Grèce, Pr. Francesco Berlingieri d''Italie, Pr. Souixhieou Koruka du Japon, Me. Ignacio LMelo du Mexique, Me. Gaute Gjelsten de Norvège, Me. Chan Leng Sun de Singapour, Pr. José Manuel Martin Osente d''Espagne, Dr. Syrine Ismaili pour la Tunisie, Pr. KerimAtamerde Turquie, Me. Arthur Nitsevych et Alex Chebota-renko d''Ukraine, Me. Chris Quennell et Simon Cartwright de UAM, Pr. Richard Shaw de UK, Me. Dennis Minichello des USA.', 'droit droit maritime port droit maritime compare', '#1F4E79', 'livre', 672, '2022-10-18 10:22:40', NULL, NULL),
(650, 'Droits maritimes', '978-2-247-16110-2', 'Patrick CHAUMETTE', 'Dalloz', 2021, 'Français', 'Ouvrage', '341.45 CHA', 'Bibliothèque principale — Droit', 'n ouvrage unique qui couvre l''ensemble des disciplines du droit et de la mer Un ouvrage unique qui couvre l''ensemble des disciplines du droit et de la mer Une synthèse de l''ensemble de disciplines du droit et de la mer dans une approche transversale qui correspond à la pluridisciplinarité du monde océanique tout à la fois milieu physique, producteur de ressources et vecteur du commerce. L''océan étant un espace à polyrégimes et à pluriactivités, les auteurs répondent à un ensemble de questions issues de cette nature...', 'mer maritime navire transport littoral', '#7A2E2E', 'livre', 1900, '2022-10-18 10:42:22', NULL, NULL),
(651, 'L''entreprise de manutention portuaire en droit ivoirien', '978-2-7539-0462-0', 'Vincent BILE', 'Connaissances et Savoirs', 2017, 'Français', 'Ouvrage', '341.45 BIL', 'Bibliothèque principale — Droit', 'L''entreprise de manutention portuaire, qui s''était substituée dans la deuxième moitié du XIXe siècle aux portefaix, s''est, au fil du temps, imposée comme un auxiliaire terrestre incontournable du transporteur maritime, sans lequel aucun transport maritime ne saurait s''achever. Ses activités sont aujourd''hui très diversifiées, allant de la simple opération de déchargement et d''entreposage aux opérations complexes de gestion de terminaux, et faisant appel à l''application des règles à la fois de droit privé et de droit public. Pourtant, aucune réglementation tant nationale, communautaire qu''internationale en vigueur, n''est intervenue pour préciser clairement son statut juridique et lui assigner un régime adéquat de responsabilité.', 'mer port navire manutention portuaire', '#2E5E4E', 'livre', 338, '2022-10-18 11:01:57', NULL, NULL),
(652, 'Organisation du trafic maritime en Afrique : Usages du bordereau de suivi de la cargaison', '978-2-343-07062-9', 'Richard BALLET', 'L''Harmattan', 2015, 'Français', 'Ouvrage', '343.096 BAL', 'Bibliothèque principale — Droit', 'La République du Congo comme certains pays côtiers africains s''est imposée sur l''échiquier international grâce au Bordereau Electronique de Suivi de la Cargaison (BESC). Ce dispositif qui s''inscrit dans la technologie de communication permettant la modernisation apparaît comme un moyen de résistance à l''hégémonie des puissances maritimes européennes dont l''influence se voit réduite. Il permet au Congo et à l''Afrique de reprendre le contrôle sur leurs activités.', 'organisation trafique mer navire port cargaison', '#5B3A7A', 'livre', 210, '2022-10-18 11:26:32', NULL, NULL),
(653, 'Contrats civils et commerciaux', '978-2-247-18168-1', 'François Collart DUTILLEUL, Philippe DELEBECQUE', NULL, 2019, 'Français', 'Ouvrage', '346.02 DUT', 'Bibliothèque principale — Droit civil', 'Une multitude de contrats se nouent et se dénouent tous les jours. En connaît-on toujours les règles ? Quels sont, par exemple, les droits et les obligations du vendeur, du locataire, du prêteur, du mandataire, du dépositaire, du transporteur, de l''ingénieur-conseil, du sous-traitant, du garagiste, du concessionnaire ou du franchisé ? Ce précis répond à ces questions en analysant les principaux contrats civils et commerciaux, internes et internationaux, simples et complexes que passent quotidiennement les chefs d''entreprise ou les ménages, les professionnels ou les consommateurs. Il montre que le droit des contrats s''est fortement spécialisé et diversifié au cours de ces dernières décennies et que, s''il relève encore de la théorie générale des obligations, il s''affirme chaque jour avec plus d''intensité et de relief dans des dispositions particulières et concrètes. Cette nouvelle édition est à jour des dernières réformes importantes, notamment, de la loi ELAN du 23 novembre 2018, de la loi sur la lutte contre la fraude du 23 octobre 2018, et de la loi Egalim du 30 octobre 2018 sur l''agriculture et l''alimentation.', 'droit contrat droit commercial droit civil', '#8A5A00', 'livre', 1084, '2022-10-18 12:04:52', NULL, NULL),
(654, 'Introduction au droit maritime', '978-2-7298-3587-3', 'Cécile DE CET BERTIN', 'Ellipses', 2008, 'Français', 'Ouvrage', '341.45 DEC', 'Bibliothèque principale — Droit', 'Cette introduction au droit maritime rend compte de l''existence de ce corps de règles dédié au navire et à sa navigation; précise les relations juridiques qui se nouent entre les nombreux acteurs de l''expédition maritime et présente, finalement, l''essentiel des institutions actuelles de ce droit en constante évolution. Ce manuel s''adresse à tous ceux que les questions posées par la circulation et l''exploitation de navires intéressent : étudiants en droit, principalement, mais aussi professionnels du droit et du monde maritime ou citoyens curieux. Il répond à des questions fondamentales et essentielles telles que : Qu''est-ce que le droit maritime ? Quels sont ses fondements réels ? Quel est son objet ? Quel est le niveau pertinent de son élaboration du point de vue de son utilité et/ou de son efficacité ? Quelles évolutions majeures a-t-il connues ? Doit-il s''appliquer aux nouveaux engins marins utilisés en mer, tels que les robots marins ou sous-marins ?', 'mer port navire droit maritime', '#3D4F5C', 'livre', 159, '2022-10-18 12:35:18', NULL, NULL),
(655, 'Droit des transports', '978-2-7110-2946-4', 'Stéphane PIEDELIEVRE, Dominique GENCY-TANDONNET', 'LexisNexis', 2019, 'Français', 'Ouvrage', NULL, 'Bibliothèque principale', 'L''objet de ce manuel est de présenter l''ensemble du droit des transports, aussi bien terrestres, qu''aériens et maritimes. Le développement des transports, lié à l''essor des échanges internationaux de marchandises et des personnes, est l''un des aspects les plus caractéristiques de la mondialisation et de l''économie moderne. Compte tenu des enjeux notamment politiques, économiques, environnementaux, d''aménagement du territoire, de défense, et en particulier désormais, de l''essor de ceux de la mobilité (aux multiples facettes), que présentent les transports, leur organisation devait d''abord être envisagée. Ensuite, il est nécessaire d''examiner les opérations de transport qui s''insèrent souvent dans un cadre complexe, en raison de leur caractère international ou de l''existence d''autres prestations, comme l''hébergement ou la restauration, l''enlèvement des marchandises, leur chargement ou leur déchargement. Ces opérations successives sont parfois effectuées par des professionnels différents. Ce manuel s''adresse principalement aux étudiants de masters 1 et 2, mais aussi à tous ceux qui, professionnellement, sont amenés à côtoyer cette matière. L''ouvrage est à jour des dernières évolutions législatives internes, européennes ou internationales ; et, en raison du caractère mobile de la réglementation, les chantiers en cours sur tous les fronts sont mentionnés. Vous trouverez dans cet ouvrage toutes les réponses è vos questions sur : > L''organisation des transports : L''organisation des transports terrestres • L''organisation des transports aériens • L''organisation des transports maritimes > Le contrat de transport : La notion de contrat de transport • Les règles particulières aux types de transports', 'droit transport transport routier transport aerien', '#6B2D5C', 'livre', 734, '2022-10-19 09:40:58', NULL, NULL),
(656, 'Droit des transports', '978-2-7110-2946-4', 'Stéphane PIEDELIEVRE, Dominique GENCY-TANDONNET', NULL, 2019, 'Français', 'Ouvrage', NULL, 'Bibliothèque principale', 'L''objet de ce manuel est de présenter l''ensemble du droit des transports, aussi bien terrestres, qu''aériens et maritimes. Le développement des transports, lié à l''essor des échanges internationaux de marchandises et des personnes, est l''un des aspects les plus caractéristiques de la mondialisation et de l''économie moderne. Compte tenu des enjeux notamment politiques, économiques, environnementaux, d''aménagement du territoire, de défense, et en particulier désormais, de l''essor de ceux de la mobilité (aux multiples facettes), que présentent les transports, leur organisation devait d''abord être envisagée. Ensuite, il est nécessaire d''examiner les opérations de transport qui s''insèrent souvent dans un cadre complexe, en raison de leur caractère international ou de l''existence d''autres prestations, comme l''hébergement ou la restauration, l''enlèvement des marchandises, leur chargement ou leur déchargement. Ces opérations successives sont parfois effectuées par des professionnels différents. Ce manuel s''adresse principalement aux étudiants de masters 1 et 2, mais aussi à tous ceux qui, professionnellement, sont amenés à côtoyer cette matière. L''ouvrage est à jour des dernières évolutions législatives internes, européennes ou internationales ; et, en raison du caractère mobile de la réglementation, les chantiers en cours sur tous les fronts sont mentionnés.', 'droit transport transport routier transport aerien', '#101B33', 'livre', 734, '2022-10-19 09:43:57', NULL, NULL),
(657, 'Droit des transports', '978-2-7110-2946-4', 'Stéphane PIEDELIEVRE, Dominique GENCY-TANDONNET', NULL, 2019, 'Français', 'Ouvrage', NULL, 'Bibliothèque principale', 'L''objet de ce manuel est de présenter l''ensemble du droit des transports, aussi bien terrestres, qu''aériens et maritimes. Le développement des transports, lié à l''essor des échanges internationaux de marchandises et des personnes, est l''un des aspects les plus caractéristiques de la mondialisation et de l''économie moderne. Compte tenu des enjeux notamment politiques, économiques, environnementaux, d''aménagement du territoire, de défense, et en particulier désormais, de l''essor de ceux de la mobilité (aux multiples facettes), que présentent les transports, leur organisation devait d''abord être envisagée. Ensuite, il est nécessaire d''examiner les opérations de transport qui s''insèrent souvent dans un cadre complexe, en raison de leur caractère international ou de l''existence d''autres prestations, comme l''hébergement ou la restauration, l''enlèvement des marchandises, leur chargement ou leur déchargement. Ces opérations successives sont parfois effectuées par des professionnels différents. Ce manuel s''adresse principalement aux étudiants de masters 1 et 2, mais aussi à tous ceux qui, professionnellement, sont amenés à côtoyer cette matière. L''ouvrage est à jour des dernières évolutions législatives internes, européennes ou internationales ; et, en raison du caractère mobile de la réglementation, les chantiers en cours sur tous les fronts sont mentionnés.', 'droit transport transport routier transport aerien', '#1F4E79', 'livre', 734, '2022-10-19 09:44:20', NULL, NULL),
(658, 'Droit des transports', '978-2-7110-2946-4', 'Stéphane PIEDELIEVRE, Dominique GENCY-TANDONNET', NULL, 2019, 'Français', 'Ouvrage', '343.093 PIE', 'Bibliothèque principale — Droit', 'L''objet de ce manuel est de présenter l''ensemble du droit des transports, aussi bien terrestres, qu''aériens et maritimes. Le développement des transports, lié à l''essor des échanges internationaux de marchandises et des personnes, est l''un des aspects les plus caractéristiques de la mondialisation et de l''économie moderne. Compte tenu des enjeux notamment politiques, économiques, environnementaux, d''aménagement du territoire, de défense, et en particulier désormais, de l''essor de ceux de la mobilité (aux multiples facettes), que présentent les transports, leur organisation devait d''abord être envisagée. Ensuite, il est nécessaire d''examiner les opérations de transport qui s''insèrent souvent dans un cadre complexe, en raison de leur caractère international ou de l''existence d''autres prestations, comme l''hébergement ou la restauration, l''enlèvement des marchandises, leur chargement ou leur déchargement. Ces opérations successives sont parfois effectuées par des professionnels différents. Ce manuel s''adresse principalement aux étudiants de masters 1 et 2, mais aussi à tous ceux qui, professionnellement, sont amenés à côtoyer cette matière. L''ouvrage est à jour des dernières évolutions législatives internes, européennes ou internationales ; et, en raison du caractère mobile de la réglementation, les chantiers en cours sur tous les fronts sont mentionnés.', 'droit transport transport routier transport aerien transport marchandise', '#7A2E2E', 'livre', 734, '2022-10-19 09:47:10', NULL, NULL),
(659, 'Droit portuaire en Afrique : Aspects juridiques de la gestion et de l''exploitation portuaires au sénégal', '978-2-296-56032-1', 'Khalifa Ababacar KANE, Robert REZENTHEL', 'L''Harmattan', 2012, 'Français', 'Ouvrage', '341.45 KAN', 'Bibliothèque principale — Droit', 'Le mouvement irréversible de la mondialisation pose des exigences fortes sur les ports africains, comme ceux du Sénégal, en termes de volumes et de qualité des infrastructures, de fréquence des opérations de dragage et d''efficacité des ports. Cela est aisément compréhensible, du fait qu''une bonne politique de gestion portuaire est importante pour assurer l''efficacité du transport maritime d''un pays, l''objectif étant le gain de compétitivité des ports. Seulement, au Sénégal, cet objectif n''est pas toujours facile à atteindre à cause de la difficile cohabitation entre service public et développement économique. En effet, la plupart des règlements régissant la gestion des ports fait référence au service public, instaurant du coup un mode de gestion étatique. Or, le développement économique fait plutôt intervenir des principes du droit privé. En outre, ces textes datant du lendemain de l''indépendance, se pose un problème de compatibilité entre les besoins réels et actuels du pays et l''efficacité de ces textes. Aussi peut-on s''interroger sur la rentabilité de ce mode de gestion : le Sénégal est-il capable de protéger son domaine public portuaire tout en le rentabilisant (au vu de ce qu''il se passe dans la majorité des ports du pays) ? Ou devrait-il y avoir un autre mode de gestion qui, bien sûr, conserverait les points forts du système actuel ?', 'mer port navire droit portuaire', '#2E5E4E', 'livre', 320, '2022-10-19 10:11:39', NULL, NULL),
(660, 'Code du travail', '978-2-918466-16-1', 'Anonyme', 'CNDJ', 2022, 'Français', 'Codes', '344 COD', 'Bibliothèque principale — Droit', NULL, NULL, '#5B3A7A', 'livre', 653, '2022-10-19 10:25:26', NULL, NULL),
(661, 'Droit des transports', '978-2-247-17918-3', 'Isabelle BON-GARCIN, Maurice BERNADET, Philippe DELEBECQUE', 'Paris:Dalloz', 2018, 'Français', 'Ouvrage', '343.093 BON', 'Bibliothèque principale — Droit', 'Les transports ont depuis toujours joué un rôle essentiel dans le développement de nos sociétés. Porté par l''interaction entre nécessités économiques et progrès techniques, le droit des transports est devenu une véritable discipline faite de droit public (organisation des marchés par les pouvoirs publics) et de droit privé (relations entre opérateurs de transports, et entre opérateurs et utilisateurs). La diversité des infrastructures, des techniques et des organisations professionnelles nécessaires au fonctionnement de chaque mode de transports (terrestre, aérien, multimodal...), mais également la distinction essentielle entre transports de passagers et de marchandises, font de ce droit une matière complexe. L''ambition de ce Précis est de dresser un panorama le plus complet possible de l''organisation des transports (Partie 1), du contrat de transport (Partie 2) et des conventions périphériques (Partie 3), ainsi que des responsabilités qui peuvent en résulter. Exception faite du droit maritime, faisant l''objet d''une matière distincte, le présent ouvrage a pour but de présenter de manière claire et synthétique, les différents aspects du droit des transports afin de constituer un outil de référence pour les étudiants (Master 1 et 2) et les professionnels.', 'droit droit transports transport terrestre transport aerien', '#8A5A00', 'livre', 726, '2022-10-19 10:53:19', NULL, NULL),
(662, 'Droit maritime', '97823114088201', 'Arnaud MONTAS, Frédéric DEBOVE', 'Vuibert', 2021, 'Français', 'Ouvrage', NULL, 'Bibliothèque principale', 'Vaste comme l’océan, le droit maritime contient les règles juridiques applicables à la navigation maritime et aux activités humaines en mer. Cette matière originale s’appuie aujourd’hui sur un large ensemble de sources internationales, européennes et nationales qui illustrent le mouvement perpétuel qui l’anime. Cet ouvrage, organisé en cinq parties (le navire ; les accidents ; les menaces ; le commerce ; les pollutions), explore tous les aspects juridiques de l’aventure humaine en mer en mettant l’accent sur les textes les plus récents et les évolutions marquantes de la jurisprudence. Fortement revue et parfaitement à jour, cette troisième édition apporte les réponses théoriques et pratiques aux questionnements contemporains du droit maritime, des objectifs de sécurité et de sûreté maritimes aux responsabilités en cas d’accident, des pavillons de complaisance au droit des gens de mer, de la piraterie maritime au transport, en passant par la protection de l’environnement marin. Cet ouvrage s’adresse : • aux étudiants en droit ; • aux élèves des instituts et écoles pluridisciplinaires spécialisés ; • aux professionnels et praticiens (avocats, magistrats, compagnies maritimes, sociétés d’assurances, etc.).', 'mer port navire droit maritime', '#3D4F5C', 'livre', 304, '2022-10-19 11:20:19', NULL, NULL),
(663, 'Droit maritime', '97823114088201', 'Arnaud MONTAS, Frédéric DEBOVE', NULL, 2021, 'Français', 'Ouvrage', NULL, 'Bibliothèque principale', 'Tout le droit maritime en 300 pages : droit privé, droit international public, droit du travail... Vaste comme l’océan, le droit maritime contient les règles juridiques applicables à la navigation maritime et aux activités humaines en mer. Cette matière originale s’appuie aujourd’hui sur un large ensemble de sources internationales, européennes et nationales qui illustrent le mouvement perpétuel qui l’anime.Cet ouvrage, organisé en cinq parties (le navire ; les accidents ; les menaces ; le commerce ; les pollutions),...', 'mer port navire droit maritime', '#6B2D5C', 'livre', 304, '2022-10-19 11:22:43', NULL, NULL),
(664, 'Droit maritime', '97823114088201', 'Arnaud MONTAS', NULL, 2021, 'Français', 'Ouvrage', NULL, 'Bibliothèque principale', 'Tout le droit maritime en 300 pages : droit privé, droit international public, droit du travail... Vaste comme l’océan, le droit maritime contient les règles juridiques applicables à la navigation maritime et aux activités humaines en mer. Cette matière originale s’appuie aujourd’hui sur un large ensemble de sources internationales, européennes et nationales qui illustrent le mouvement perpétuel qui l’anime.Cet ouvrage, organisé en cinq parties (le navire ; les accidents ; les menaces ; le commerce ; les pollutions),...', 'mer port navire droit maritime', '#101B33', 'livre', 304, '2022-10-19 11:26:55', NULL, NULL),
(665, 'Droit maritime', '97823114088201', 'Arnaud MONTAS', NULL, 2021, 'Français', 'Ouvrage', '341.45 MON', 'Bibliothèque principale — Droit', 'Vaste comme l’océan, le droit maritime contient les règles juridiques applicables à la navigation maritime et aux activités humaines en mer. Cette matière originale s’appuie aujourd’hui sur un large ensemble de sources internationales, européennes et nationales qui illustrent le mouvement perpétuel qui l’anime. Cet ouvrage, organisé en cinq parties (le navire ; les accidents ; les menaces ; le commerce ; les pollutions), explore tous les aspects juridiques de l’aventure humaine en mer en mettant l’accent sur les textes les plus récents et les évolutions marquantes de la jurisprudence. Fortement revue et parfaitement à jour, cette troisième édition apporte les réponses théoriques et pratiques aux questionnements contemporains du droit maritime, des objectifs de sécurité et de sûreté maritimes aux responsabilités en cas d’accident, des pavillons de complaisance au droit des gens de mer, de la piraterie maritime au transport, en passant par la protection de l’environnement marin. Cet ouvrage s’adresse : • aux étudiants en droit ; • aux élèves des instituts et écoles pluridisciplinaires spécialisés ; • aux professionnels et praticiens (avocats, magistrats, compagnies maritimes, sociétés d’assurances, etc.).', 'mer port navire droit maritime', '#1F4E79', 'livre', 304, '2022-10-19 11:28:31', NULL, NULL),
(666, 'Code de la famille', '978-2-918466-10-9', 'Anonyme', 'CNDJ', 2022, 'Français', 'Ouvrage', '346.015 COD', 'Bibliothèque principale — Sciences Politiques', NULL, NULL, '#7A2E2E', 'livre', 558, '2022-10-19 11:56:45', NULL, NULL),
(667, 'Code des biens et des obligations', '978-2-918466-03-1', 'Anonyme', 'CNDJ', 2022, 'Français', 'Ouvrage', '346 COD', 'Bibliothèque principale — Droit civil', NULL, NULL, '#2E5E4E', 'livre', 288, '2022-10-19 12:29:53', NULL, NULL),
(668, 'Droit des transports maritimes', '978-2-343-04868-0', 'Jean-Claude DAKOURI', 'L''Harmattan', 2014, 'Français', 'Ouvrage', '343.096 DAK', 'Bibliothèque principale — Droit', 'Droit des transports maritimes offre au lecteur un panorama très large de cette branche du droit, à la fois internationale quant à son origine, et nationale quant aux dispositions particulières. Cet ouvrage inclut les plus récentes dispositions du droit maritime ivoirien et des conventions internationales. Il présente les Conventions internationales qui régissent la navigation sur la mer, les dispositions qui favorisent le financement des navires et la garantie des investisseurs, les dispositions qui décrivent les relations entre assureurs, armateurs, et autres opérateurs intervenant dans l''exploitation des bâtiments de mer marchands. Il est aussi pratique ; il intéresse les armateurs, capitaines au long cours, les personnels embarqués et leurs représentants, les affréteurs, les chargeurs, les shipchandlers, etc.', 'droit droit transports transport maritime', '#5B3A7A', 'livre', 284, '2022-10-19 13:11:03', NULL, NULL),
(669, 'Géopolitique maritime du golfe de guinée au xxi ème siècle', '978-2-336-00897-4', 'Samuel Sylvin NDUTUMU', 'L''Harmattan', 2012, 'Français', 'Ouvrage', '341.45 NDU', 'Bibliothèque principale — Droit', 'De la course aux ressources énergétiques au développement de politiques de sécurité, en passant par les mutations liées à l''explosion-révolution du trafic maritime conteneurisé, cet ouvrage tente de rendre compte des interactions maritimes désormais en marche dans le système sous-régional. Il propose des solutions allant dans le sens d''un développement harmonieux et durable des États du golfe de Guinée.', 'mer geopolitique maritime golfe navire', '#8A5A00', 'livre', 156, '2022-10-19 13:31:59', NULL, NULL),
(670, 'Droit maritime', '978-2-247-20142-6', 'Philippe DELEBECQUE', NULL, 2020, 'Français', 'Ouvrage', '341.45DEL', 'Bibliothèque principale — Droit', 'Ce Précis, à jour des dernières lois (sur l''économie bleue ; sur l''orientation des mobilités) et des récentes jurisprudences, regroupe le droit maritime commercial et le droit de la navigation, sans oublier le droit de la mer. Les règles juridiques sont développées et analysées dans le souci constant de leur application concrète. L''exposé de chaque question est accompagné des références doctrinales et jurisprudentielles les plus pertinentes, en laissant une place aux droits étrangers. Le droit maritime est par essence international et les solutions qui ont cours en dehors de la France sont considérées avec attention par les parties, leurs juges et les arbitres, notamment ceux de la Chambre arbitrale maritime de Paris. Une place particulière est réservée au transport et à l''affrètement compte tenu de l''importance de ces opérations dans le commerce international. Le droit maritime est, du reste, plus qu''une simple branche du droit du commerce international. L''ouvrage est divisé en cinq parties. La première concerne le navire et le crédit fondé sur celui-ci ; la deuxième, le personnel du navire, ainsi que les administrations concernées ; la troisième, l''exploitation du navire dont l''affrètement, le transport et les diverses intermédiations ; la quatrième partie est consacrée aux événements et accidents de mer (abordage, assistance, avaries communes...) ; la cinquième, aux assurances et aux ventes maritimes.

Idex', 'mer port droit maritime navire', '#3D4F5C', 'livre', NULL, '2022-10-19 14:46:04', NULL, NULL),
(671, 'Travail maritime : Droit du travail', '978-2-86739-638-0', 'Laurence DENIS', 'Puits Fleuri(éditions du)', 2019, 'Français', 'Ouvrage', '341.45 DEN', 'Bibliothèque principale — Droit', 'La profession de marin et, désormais, les activités professionnelles des gens de mer non marins, sont réglementées. Elles sont soumises à des conditions et à des règles sans équivalent dans d''autres secteurs d''activités. Le navire, lieu de travail et lieu de vie, fait également l''objet d''une réglementation spécifique. La relation de travail à bord est encadrée par le droit du travail général prévu par le code du travail et par des dispositions d''adaptation plus ou moins importantes pour tenir compte des spécificités du travail embarqué. L''ensemble de ces textes constituent le droit du travail maritime, qui a profondément évolué depuis 2010. En effet, les dispositions législatives, pour la plupart antérieurement prévues par le code du travail maritime, ont été regroupées en 2010 dans la partie législative du code des transports. Par la suite, les règles ont été modernisées et enrichies de dispositions législatives dans le code des transports et de dispositions prises par décrets, codifiées dans le code des transports ou dans des textes épars, sous l''influence de la convention du travail maritime, 2006 et de la convention (n°188) sur le travail dans la pêche de l''Organisation intemationale du travail, reprises par le droit communautaire. Elles sont également impactées par les évolutions récentes du droit du travail général. Le marin est également soumis à un régime spécial de sécurité sociale, autonome mais en interaction avec le droit du travail maritime. Dans ce contexte de forte évolution normative, ce nouvel outil de travail synthétise et regroupe le droit du travail maritime (code des transports et textes d''application) sous forme de fiches thématiques accessibles. Destiné aux différents professionnels de ce secteur mais également aux étudiants et à toute personne intéressée par cette matière dense et complexe, il se présente en deux livres autonomes l''un de l''autre.', 'droit travail port mer travail maritime droit maritime', '#6B2D5C', 'livre', 588, '2022-10-20 09:35:04', NULL, NULL),
(672, 'Mémento droit commercial 2022', '978-2-368-93600-9', 'Anonyme', 'Francis Lefebvre', 2022, 'Français', 'Ouvrage', '346.07 MEM', 'Bibliothèque principale — Droit', 'D’une richesse sans pareil, le Mémento Droit commercial explore de très nombreux sujets répondant aux préoccupations de l’entreprise et de ses conseils : droit des obligations, contrats d’affaires, commerçants et fonds de commerce, droit des biens, propriété intellectuelle, crédit, sûretés, effets de commerce, entreprises en difficulté, arbitrage, etc. Il est à jour des réformes d''ampleur de 2021 et 2022 : création du statut unique de l''entrepreneur individuel avec patrimoines professionnel et personnel séparés, réforme des sûretés, réforme des procédures collectives, renforcement du statut du conjoint collaborateur, mise en place du registre national des entreprises, dévolution des droits de propriété intellectuelle aux inventeurs non-salariés, évolution de la sanction d’une clause d’indexation illicite d’un bail commercial… Cette édition tire les conséquences pratiques de ces importants changements et, comme tous les ans, elle s’enrichit de très nombreuses solutions de jurisprudence, ce qui fait du Mémento Droit commercial une indispensable base de données. Mémento mis à jour en continu sur le site de l''éditeur. Cet ouvrage a pour auteur M. Barthélémy Mercadal, Agrégé des Facultés de droit, Professeur émérite du Conservatoire national des arts et métiers, Couronné par l''Académie des Sciences Morales et Politiques, Prix Charles Aubert 2003.', 'droit commerce droit commercial', '#101B33', 'livre', 1839, '2022-10-20 09:57:32', NULL, NULL),
(674, 'Entreprendre en milieu éducatif africain:Les leviers du succès : Exemple inspiré du contexte malien', '978-2-343-20017-0', 'Ibrahima Théo LAM', 'L''Harmattan', 2020, 'Français', 'Ouvrage', '001 LAM', 'Bibliothèque principale — Littérature', 'A partir de l''exemple de la région de Sikasso, au Mali, l''ouvrage montre qu''il est possible d''envisager une pédagogie active dans les écoles, universités et centres de formation pour favoriser l''engagement des jeunes Africains dans l''entrepreneuriat. Il est présenté sous forme de guide méthodologique pour permettre aux acteurs du système éducatif africain d''accompagner les apprenants dans des ateliers interactifs de réflexion sur des cas concrets tirés de leur environnement. A travers une série de questionnaires prédéfinis, équivalents à un bilan de compétences, chaque apprenant pourra cerner vers quel type d''activité il est porté.', 'education succes entreprendre reussite', '#7A2E2E', 'livre', 156, '2022-10-20 11:02:46', NULL, NULL),
(675, 'Droit romain:De la représentation dans les obligations: Du contrat de commission:thèse (éd.1882)', '978-2-01-451577-0', 'Georges PHILIPPE', 'Hachette BnF', 2017, 'Français', 'Thèse', '346.02 PHI', 'Bibliothèque principale — Droit', 'Le présent ouvrage s''inscrit dans une politique de conservation patrimoniale des ouvrages de la littérature Française mise en place avec la BNF. HACHETTE LIVRE et la BNF proposent ainsi un catalogue de titres indisponibles, la BNF ayant numérisé ces œuvres et HACHETTE LIVRE les imprimant à la demande. Certains de ces ouvrages reflètent des courants de pensée caractéristiques de leur époque, mais qui seraient aujourd''hui jugés condamnables. Ils n''en appartiennent pas moins à l''histoire des idées en France et sont susceptibles de présenter un intérêt scientifique ou historique. Le sens de notre démarche éditoriale consiste ainsi à permettre l''accès à ces œuvres sans pour autant que nous en cautionnions en aucune façon le contenu. Pour plus d''informations, rendez-vous sur www.hachettebnf.fr', 'droit contrat obligation', '#2E5E4E', 'these', 252, '2022-10-20 11:37:56', 'Droit', 'Doctorat'),
(676, 'Code de procédure civile : Code of civil procedure', '978-2-89689-554-0', 'Lise SAINTONGE-POITEVIN, Simon REID', 'Wilson & Lafleur', 2021, 'Français', 'Codes', '345.05 SAI', 'Bibliothèque principale — Droit', NULL, NULL, '#5B3A7A', 'livre', 1656, '2022-10-20 12:10:19', NULL, NULL),
(677, 'Le plan Sénégal émergent : Prospective territoriales,opportunités d''auto-emploi pour les femmes et les jeunes', '978-2-343-06356-0', 'Ibrahima Théo LAM', 'L''Harmattan', 2015, 'Français', 'Ouvrage', '338.9 LAM', 'Bibliothèque principale — Sciences Politiques', 'Avec ses différents projets, le Plan Sénégal Emergent s''inscrit dans la mouvance planétaire du développement de l''employabilité des femmes et des jeunes au Sénégal, à travers l''auto-emploi. Ainsi, le Sénégal s''engage définitivement dans la responsabilité globale de développement de niches et clusters à forte valeur ajoutée pour une employabilité effective des populations dans tous les secteurs porteurs des économies locales. Ce livre vient retracer et replacer le Plan Sénégal Emergent dans les systèmes de planification territoriale ascendants qui impliquent une prise en compte des préoccupations des populations dans la définition des priorités de développement. Le Plan Sénégal Emergent est une prospective territoriale bien pensée. Ce livre reste une contribution à ces efforts de fortification et de renaissance de l''économie endogène par la création d''emplois soutenus chez les femmes et les jeunes dans tous les secteurs pour une réduction réelle de la pauvreté.', 'emergence territoire emploi', '#8A5A00', 'livre', 128, '2022-11-04 09:55:32', NULL, NULL),
(678, 'Entreprendre en Afrique : Les clefs de la réussite', '978-2-336-30465-6', 'Ibrahima Théo LAM', 'L''Harmattan', 2013, 'Français', 'Ouvrage', '658.11 LAM', 'Bibliothèque principale — Sciences Politiques', 'Ce livre a pour objectif de conduire le lecteur dans une réflexion sur le profil du candidat à la création de richesses. Il présente le parcours de jeunes entrepreneurs du continent, diplômés ou autodidactes. A travers le cas particulier du Sénégal, il donne un aperçu des dispositifs d''aide à la création d''entreprise accessibles aux jeunes.', 'entreprendre activite motivation reussite', '#3D4F5C', 'livre', 92, '2022-11-04 10:15:12', NULL, NULL),
(679, 'Lettres à la jeunesse africaine : Développement personnel', '978-2-343-11427-9', 'Ibrahima Théo LAM', 'L''Harmattan', 2017, 'Français', 'Ouvrage', '158.1 LAM', 'Bibliothèque principale — Sciences Politiques', 'la manière d''un dialogue informel, ce livre se veut un recueil que l''auteur adresse aux jeunes Africains pour leur prodiguer quelques conseils, en fonction de leur situation. C''est un outil de prise de conscience qui oeuvre pour le développement des talents des jeunes Africains car, dans un style simple et direct, il vous donne confiance en votre valeur. De l''étudiant au créateur d''entreprise, tout jeune peut y trouver des outils utiles à son parcours scolaire et professionnel.', 'developpement personnel caractere motivation', '#6B2D5C', 'livre', 182, '2022-11-04 10:37:34', NULL, NULL),
(680, 'L''entrepreneuriat féminin en Afrique,<<Une mine d''or inexploitée !', '978-2-343-19497-4', 'Ibrahima Théo LAM', 'L''Harmattan', 2020, 'Français', 'Ouvrage', '658.11 LAM', 'Bibliothèque principale — Sciences Politiques', 'La place qui est attribuée aux femmes africaines est négligeable au vu de leurs contributions au bien-être de toute une génération. Mises au ban de la société dans un environnement phallocrate, elles bataillent fermement dans le silence pour exister. Leurs potentialités entrepreneuriales sont sous-estimées et cette situation se traduit par un manque à gagner pour les économies africaines. Ce livre veut sensibiliser les acteurs aux nouvelles pratiques à prendre en considération pour permettre à la femme africaine de jouer pleinement son rôle de soutien dans les initiatives de développement économique.', 'entreprendre mine or afrique', '#101B33', 'livre', 231, '2022-11-04 10:56:47', NULL, NULL),
(681, 'Comment entreprendre en Afrique? : Balises du porteur de projet de création d''entreprise', '978-2-343-05783-5', 'Ibrahima Théo LAM', 'L''Harmattan', 2015, 'Français', 'Ouvrage', '658.11 LAM', 'Bibliothèque principale — Sciences Politiques', 'Ce précis basé sur une étude de cas d''entreprise durable et inclusive donne le ton pour la valorisation des ressources locales, la promotion de l''entrepreneuriat chez les jeunes, l''empowerment surtout des femmes pour leur autonomisation continue, des solutions adaptées aux réalités africaines et surtout une création de valeur collective sûre. Il montre qu''en Afrique, il y a des jeunes et des femmes de tous les âges, capables et compétents pour s''investir durablement dans les chaînes de valeur agricoles, industrielles et de services pour une réduction drastique de la pauvreté et une amélioration du bien-être des populations. Il s''agira d''efforts de formalisation de circuits informels du marché local pour une émergence de petites entreprises à même de pourvoir des revenus et des emplois soutenus pour les populations. Nancy Abeiderrahmane, avec l''entreprise Tiviski en Mauritanie, n''est qu''un prétexte dans ce livre pour signaler le rôle et la place prépondérante des femmes dans les tissus économiques endogènes du continent africain. J''invite les jeunes Africains à s''inspirer davantage de son modèle économique. D''Est en Ouest, du Nord au Sud du Continent, des jeunes courageux et des femmes infatigables s''organisent en groupements divers dans le secteur non structuré et investissent tous les secteurs d''activités des économies locales à des niveaux remarquables. Leurs initiatives cumulées et valorisées représentent une force économique indéniable pour le décollage du continent africain. Nous louons leur courage, leur ténacité, leur responsabilité familiale mais surtout leur organisation sociale.', 'projet entreprendre motivation reussite', '#1F4E79', 'livre', 142, '2022-11-04 11:17:35', NULL, NULL),
(682, 'Espace,territoires,sociétés et santé', '978-2-355-65063-5', 'Kouassi Paul ANOH, Péga TUO, Maïmouna YMBA', 'EDUCI', 2019, 'Français', 'Ouvrage', '361 ANO', 'Bibliothèque principale — Medecine', 'Cet ouvrage participe à la compréhension et à la résolution des faits de santé au regard de leurs complexités qui nécessitent une pluridisciplinarité.', 'espace territoire societe sante', '#7A2E2E', 'livre', 350, '2022-11-17 11:40:09', NULL, NULL),
(683, 'Dégradation de l''environnement et santé de la population dans les villes ivoiriennes', '978-2-355-65077-2', 'Kouassi Paul ANOH, Péga TUO, Bakary KONE', 'EDUCI', 2021, 'Français', 'Ouvrage', '361 ANO', 'Bibliothèque principale — Medecine', 'Cet ouvrage rassemble des travaux de recherche sur les villes de Côte d''Ivoire et constitue une contribution des sciences sociales à la compréhension des problèmes de santé en rapport avec l''environnement.En considérant la dégradation de l''environnement comme une relation entre l''appropriation et la gestion de l''espace par la société d''une part et la santé de la population d''autre part,il affirme la dimension étiologique de l''espace urbain.', 'degradation environnement sante population ville ivoirienne', '#2E5E4E', 'livre', 318, '2022-11-17 12:09:28', NULL, NULL),
(684, 'Changement climatique et santé en Afrique:état de connaissances et mesures d''adaptations', '9791093066', 'Kouassi Paul ANOH, Maïmouna YMBA', 'PASRES', 2022, 'Français', 'Ouvrage', '361ANO', 'Bibliothèque principale — Medecine', NULL, 'climat sante afrique', '#5B3A7A', 'livre', 271, '2022-11-17 12:24:37', NULL, NULL),
(685, 'Milieu urbain et développement local en Afrique subsaharienne', '978-2-981631-16-9', 'Moustapha SOUMAHORO', NULL, 2021, 'Français', 'Ouvrage', '361 SOU', 'Bibliothèque principale — Etude de développement', 'Le présent ouvrage,à travers une série d''articles,s''est donné pour but de contribuer au débat sur les condition favorables à l''élaboration d''une dynamique locale de développement en Afrique par la convocation des synergies susceptibles de porter les aspirations locales à leurs matérialisations concrètes(Soumahoro 2020).', 'developpement afrique territoires', '#8A5A00', 'livre', 250, '2022-11-17 13:02:15', NULL, NULL),
(686, 'Population and development review', NULL, 'Anonyme', 'POULATION COUNCIL', 2021, 'Français', 'Review', '307.1 POP', 'Bibliothèque principale — Etude de développement', NULL, NULL, '#3D4F5C', 'livre', 1233, '2022-11-22 09:42:16', NULL, NULL),
(687, 'Code civil du québec : Civil code of quebec', '978-2-89730-696-0', 'Jean-Maurice BRISSON, Nicholas KASIRER', 'Yvon Blais', 2021, 'Français', 'Codes', '346 BRI', 'Bibliothèque principale — Droit civil', NULL, NULL, '#6B2D5C', 'livre', 2391, '2022-11-22 10:47:19', NULL, NULL),
(688, 'Economie manageriale : Marchés soutien à la décision concurrence', '978-2-7605-0671-8', 'Jean-Pierre LE GOFF', 'Presse de l''université du Québec', 2000, 'Français', 'Ouvrage', '330 LEG', 'Bibliothèque principale — Economie', '• Le fonctionnement des marchés • La demande • La production et les coûts • Le fonctionnement des marchés : le modèle de concurrence • Le support à la décision • Analyse de la demande au sein de l''entreprise • Méthodes de prévision de la demande • Coûts et prise de décision • Estimation des coûts de production • Les modèles économiques et la concurrence • La concurrence et les formes de marché • Différenciation de produit et publicité • Les barrières à l''entrée • Les situations de petit nombre : le monopole • Les situations de petit nombre : l''oligopole • Entrée et interdépendance • La fixation de prix • La concurrence, un cadre d''intégration • L''analyse du contexte concurrentiel

Idex', NULL, '#101B33', 'livre', 445, '2023-05-09 15:07:24', NULL, NULL),
(689, 'Droit commercial : Sociétés commerciales', '978-2-247-01167-4', 'Philippe MERLE', NULL, 1990, 'Français', 'Ouvrage', NULL, 'Bibliothèque principale', 'Ce Précis est consacré aux sociétés commerciales et aux groupes de sociétés. Les règles applicables sont présentées avec clarté, dans le souci constant de leur application concrète, illustrées de nombreux exemples pratiques. Une place particulière est réservée, dans cette nouvelle édition, aux développements de l''actualité la plus récente: l''introduction de l''euro, le gouvernement d''entreprise, le rapport Marini sur la modernisation du droit des sociétés, les nouveaux instruments financiers, la jurisprudence sur les abus de biens sociaux, l''annulation de cessions de contrôle, les O.P.A... L''ouvrage est divisé en trois parties: - la première partie dégage les règles communes à toutes les sociétés commerciales; - la deuxième partie présente les dispositions propres à chaque type de sociétés et aux groupements d''intérêt économique (GIE). Une place privilégiée est réservée à l''étude des deux sociétés les plus importantes dans la vie économique française : la société à responsabilité limitée (SARL, EURL) et la société anonyme (SA); - la troisième partie est consacrée aux groupes de sociétés. Un index alphabétique très détaillé permet une consultation fructueuse du Précis.', 'doit commerce societes', '#1F4E79', 'livre', 625, '2023-05-09 15:25:17', NULL, NULL),
(690, 'Droit commercial : Sociétés commerciales', '978-2-247-01167-4', 'Philippe MERLE', NULL, 1998, 'Français', 'Ouvrage', NULL, 'Bibliothèque principale', 'Ce Précis est consacré aux sociétés commerciales et aux groupes de sociétés. Les règles applicables sont présentées avec clarté, dans le souci constant de leur application concrète, illustrées de nombreux exemples pratiques. Une place particulière est réservée, dans cette nouvelle édition, aux développements de l''actualité la plus récente: l''introduction de l''euro, le gouvernement d''entreprise, le rapport Marini sur la modernisation du droit des sociétés, les nouveaux instruments financiers, la jurisprudence sur les abus de biens sociaux, l''annulation de cessions de contrôle, les O.P.A... L''ouvrage est divisé en trois parties: - la première partie dégage les règles communes à toutes les sociétés commerciales; - la deuxième partie présente les dispositions propres à chaque type de sociétés et aux groupements d''intérêt économique (GIE). Une place privilégiée est réservée à l''étude des deux sociétés les plus importantes dans la vie économique française : la société à responsabilité limitée (SARL, EURL) et la société anonyme (SA); - la troisième partie est consacrée aux groupes de sociétés. Un index alphabétique très détaillé permet une consultation fructueuse du Précis.', 'doit commerce societes', '#7A2E2E', 'livre', 843, '2023-05-09 15:28:46', NULL, NULL),
(691, 'Droit commercial : Sociétés commerciales', '978-2-247-01167-4', 'Philippe MERLE', NULL, 1998, 'Français', 'Ouvrage', NULL, 'Bibliothèque principale', 'Ce Précis est consacré aux sociétés commerciales et aux groupes de sociétés. Les règles applicables sont présentées avec clarté, dans le souci constant de leur application concrète, illustrées de nombreux exemples pratiques. Une place particulière est réservée, dans cette nouvelle édition, aux développements de l''actualité la plus récente: l''introduction de l''euro, le gouvernement d''entreprise, le rapport Marini sur la modernisation du droit des sociétés, les nouveaux instruments financiers, la jurisprudence sur les abus de biens sociaux, l''annulation de cessions de contrôle, les O.P.A... L''ouvrage est divisé en trois parties: - la première partie dégage les règles communes à toutes les sociétés commerciales; - la deuxième partie présente les dispositions propres à chaque type de sociétés et aux groupements d''intérêt économique (GIE). Une place privilégiée est réservée à l''étude des deux sociétés les plus importantes dans la vie économique française : la société à responsabilité limitée (SARL, EURL) et la société anonyme (SA); - la troisième partie est consacrée aux groupes de sociétés. Un index alphabétique très détaillé permet une consultation fructueuse du Précis.', 'doit commerce societes', '#2E5E4E', 'livre', 843, '2023-05-09 15:28:47', NULL, NULL),
(692, 'Droit commercial : Sociétés commerciales', '978-2-247-01167-4', 'Philippe MERLE', 'Dalloz', 1998, 'Français', 'Ouvrage', '346.07 MER', 'Bibliothèque principale — Droit', 'Ce Précis est consacré aux sociétés commerciales et aux groupes de sociétés. Les règles applicables sont présentées avec clarté, dans le souci constant de leur application concrète, illustrées de nombreux exemples pratiques. Une place particulière est réservée, dans cette nouvelle édition, aux développements de l''actualité la plus récente: l''introduction de l''euro, le gouvernement d''entreprise, le rapport Marini sur la modernisation du droit des sociétés, les nouveaux instruments financiers, la jurisprudence sur les abus de biens sociaux, l''annulation de cessions de contrôle, les O.P.A... L''ouvrage est divisé en trois parties: - la première partie dégage les règles communes à toutes les sociétés commerciales; - la deuxième partie présente les dispositions propres à chaque type de sociétés et aux groupements d''intérêt économique (GIE). Une place privilégiée est réservée à l''étude des deux sociétés les plus importantes dans la vie économique française : la société à responsabilité limitée (SARL, EURL) et la société anonyme (SA); - la troisième partie est consacrée aux groupes de sociétés. Un index alphabétique très détaillé permet une consultation fructueuse du Précis.', 'doit commerce societes', '#5B3A7A', 'livre', 843, '2023-05-09 15:28:48', NULL, NULL),
(693, 'Statistique desciptive', '978-2-10-000035-7', 'Bernard GRAIS', 'Dunod', 1991, 'Français', 'Ouvrage', '523 GRA', 'Bibliothèque principale — Statistique', NULL, NULL, '#8A5A00', 'livre', 285, '2023-05-09 16:18:59', NULL, NULL),
(694, 'Economie internationale', NULL, 'Peter H. LINDERT', 'ECONOMICA', 1986, 'Français', 'Ouvrage', '337 LIN', 'Bibliothèque principale — Economie', 'Annexe;Bibliogr.;', NULL, '#3D4F5C', 'livre', 881, '2023-05-10 09:57:37', NULL, NULL),
(695, 'Droit constitutionnel et science politique', '978-2-200-30012-8', 'Bernard CHANTEBOUT', 'Armand colin', 1991, 'Français', 'Ouvrage', NULL, 'Bibliothèque principale', NULL, NULL, '#6B2D5C', 'livre', 624, '2023-05-10 10:22:07', NULL, NULL),
(696, 'Droit constitutionnel et science politique', '978-2-200-30012-8', 'Bernard CHANTEBOUT', 'Armand colin', 1991, 'Français', 'Ouvrage', '342 CHA', 'Bibliothèque principale — Droit constitutionnel', NULL, NULL, '#101B33', 'livre', 624, '2023-05-10 10:22:08', NULL, NULL),
(697, 'L''ONU', '978-2-7071-2314-5', 'Maurice BERTRAND', 'La découverte', 1994, 'Français', 'Ouvrage', '341 BER', 'Bibliothèque principale — Droit', NULL, NULL, '#1F4E79', 'livre', 130, '2023-05-10 11:03:36', NULL, NULL),
(698, 'Gestion financière', '978-2-89461-512-6', 'Anonyme', 'Chenelière McGraw-Hill', 2001, 'Français', 'Ouvrage', NULL, 'Bibliothèque principale', 'INDEX', NULL, '#7A2E2E', 'livre', 616, '2023-05-10 13:13:41', NULL, NULL),
(699, 'Gestion financière', '978-2-89461-512-6', 'Anonyme', 'Chenelière McGraw-Hill', 2001, 'Français', 'Ouvrage', NULL, 'Bibliothèque principale', 'INDEX', NULL, '#2E5E4E', 'livre', 616, '2023-05-10 13:13:42', NULL, NULL),
(700, 'Gestion financière', '978-2-89461-512-6', 'Anonyme', 'Chenelière McGraw-Hill', 2001, 'Français', 'Ouvrage', '658.15 GES', 'Bibliothèque principale — Finance', 'INDEX', NULL, '#5B3A7A', 'livre', 616, '2023-05-10 13:13:42', NULL, NULL),
(701, 'Technique de l''expression écrite et orale', '978-2-247-01401-9', 'Denis BARIL, Jean GUILLET', 'Sirey', 1992, 'Français', 'Ouvrage', '372.62 BAR', 'Bibliothèque principale — Littérature', NULL, NULL, '#8A5A00', 'livre', 190, '2023-05-10 13:38:49', NULL, NULL),
(702, 'Annales de contrôle de gestion', '978-2-7111-2424-4', 'Bernard MOISY', 'LITEC', 1995, 'Français', 'Ouvrage', '657.6 MOI', 'Bibliothèque principale — Comptabilité', NULL, NULL, '#3D4F5C', 'livre', 285, '2023-05-10 14:17:40', NULL, NULL),
(703, 'Annales de gestion financière', '978-2-7111-2466-4', 'Gérard CHARREAUX', 'LITEC', 1995, 'Français', 'Ouvrage', '658.15 CHA', 'Bibliothèque principale — Finance', NULL, NULL, '#6B2D5C', 'livre', 152, '2023-05-10 14:25:47', NULL, NULL),
(704, 'La comptabilité de magement : Prise de décision et gestion', '978-2-7613-1055-0', 'Hugues BOISVERT', 'ERPI', 1999, 'Français', 'Ouvrage', '657 BOI', 'Bibliothèque principale — Comptabilité', NULL, NULL, '#101B33', 'livre', 648, '2023-05-10 14:43:24', NULL, NULL),
(705, 'Comptabilité et gestion', '978-2-04-018968-6', 'CHRISTIAN, Christiane RAULET', 'Dunod', 1993, 'Français', 'Ouvrage', '657.6 CHR', 'Bibliothèque principale — Comptabilité', NULL, NULL, '#1F4E79', 'livre', 271, '2023-05-10 15:03:52', NULL, NULL),
(706, 'la gestion des opérations : Guide de l''étudiant', '978-2-89461-559-1', 'William J. STEVENSON, Hocine BOURENANE, Paul Van NESS', 'Chenelière McGraw-Hill', 2002, 'Français', 'Ouvrage', '658.5 STE', 'Bibliothèque principale — Logique', NULL, NULL, '#7A2E2E', 'livre', 310, '2023-05-10 15:24:04', NULL, NULL),
(707, 'Code général des impôts : Livre des procédures fiscales et textes fiscaux 2019', NULL, 'Anonyme', 'Fidafrica', 2019, 'Français', 'Codes', '343 COD', 'Bibliothèque principale — Droit fiscal', NULL, NULL, '#2E5E4E', 'livre', 928, '2023-05-16 10:25:58', NULL, NULL),
(708, 'Code général des impôts : Livre des procédures fiscales et textes fiscaux 2018', NULL, 'Anonyme', 'Fidafrica', 2018, 'Français', 'Codes', '343 COD', 'Bibliothèque principale — Droit fiscal', NULL, NULL, '#5B3A7A', 'livre', 904, '2023-05-16 10:49:02', NULL, NULL),
(709, 'Code général des impôts : Livre des procédures fiscales et textes fiscaux 2020', NULL, 'Anonyme', NULL, 2020, 'Français', 'Codes', NULL, 'Bibliothèque principale', NULL, NULL, '#8A5A00', 'livre', 1050, '2023-05-16 11:02:12', NULL, NULL),
(710, 'Code général des impôts : Livre des procédures fiscales et textes fiscaux 2020', NULL, 'Anonyme', NULL, 2020, 'Français', 'Codes', NULL, 'Bibliothèque principale', NULL, NULL, '#3D4F5C', 'livre', 1050, '2023-05-16 11:02:13', NULL, NULL),
(711, 'Code général des impôts : Livre des procédures fiscales et textes fiscaux 2020', NULL, 'Anonyme', NULL, 2020, 'Français', 'Codes', NULL, 'Bibliothèque principale', NULL, NULL, '#6B2D5C', 'livre', 1050, '2023-05-16 11:02:13', NULL, NULL),
(712, 'Code général des impôts : Livre des procédures fiscales et textes fiscaux 2020', NULL, 'Anonyme', NULL, 2020, 'Français', 'Codes', '343 COD', 'Bibliothèque principale — Droit fiscal', NULL, NULL, '#101B33', 'livre', 1050, '2023-05-16 11:02:14', NULL, NULL),
(713, 'Code général des impôts : Livre des procédures fiscales et textes fiscaux 2021', NULL, 'Anonyme', 'Fidafrica', 2021, 'Français', 'Codes', '343 COD', 'Bibliothèque principale — Droit fiscal', NULL, NULL, '#1F4E79', 'livre', 1074, '2023-05-16 11:19:14', NULL, NULL),
(714, 'Mémento fiscal 2018', NULL, 'Anonyme', 'Fidafrica', 2018, 'Français', 'Mémento fiscal', '343 MEM', 'Bibliothèque principale — Droit fiscal', NULL, NULL, '#7A2E2E', 'livre', 934, '2023-05-16 11:28:39', NULL, NULL),
(715, 'Mémento fiscal', NULL, 'Anonyme', 'Fidafrica', 2021, 'Français', 'Mémento fiscal', NULL, 'Bibliothèque principale', NULL, NULL, '#2E5E4E', 'livre', NULL, '2023-05-16 11:40:56', NULL, NULL),
(716, 'Mémento fiscal', NULL, 'Anonyme', 'Fidafrica', 2021, 'Français', 'Mémento fiscal', '343 MEM', 'Bibliothèque principale — Droit fiscal', NULL, NULL, '#5B3A7A', 'livre', NULL, '2023-05-16 11:40:56', NULL, NULL),
(717, 'Mémento fiscal', NULL, 'Anonyme', 'Fidafrica', 2020, 'Français', 'Mémento fiscal', '343 MEM', 'Bibliothèque principale — Droit fiscal', NULL, NULL, '#8A5A00', 'livre', 990, '2023-05-16 12:01:37', NULL, NULL),
(718, 'Discours de la méthode', '978-2-04-016024-1', 'J.M. FATAUD', 'Bordas', 1994, 'Français', 'Ouvrage', '150 FAT', 'Bibliothèque principale — Psychologie', NULL, 'reflexion science homme', '#3D4F5C', 'livre', 192, '2023-05-16 12:59:28', NULL, NULL),
(719, 'Traité du gouvernement civil', '978-2-08-070408-5', 'John LOCKE', 'GF-Flammarion', 1992, 'Français', 'Ouvrage', '320', 'Bibliothèque principale — Sciences Politiques', NULL, NULL, '#6B2D5C', 'livre', 384, '2023-05-16 13:32:43', NULL, NULL),
(720, 'Les systèmes électoraux', '978-2-01-291453-7', 'Frédéric SAINT-GIRONS', 'Hachette Livre', 1995, 'Français', 'Ouvrage', '320 SAI', 'Bibliothèque principale — Sciences Politiques', NULL, NULL, '#101B33', 'livre', 80, '2023-05-16 13:46:17', NULL, NULL),
(721, 'Troisième vague : Les démocratisations de la fin du xxè siècle', NULL, 'Samuel P. HUNTINGTON', 'Nouveaux Horizons', 1991, 'Français', 'Ouvrage', '320 HUN', 'Bibliothèque principale — Sciences Politiques', NULL, NULL, '#1F4E79', 'livre', 340, '2023-05-16 13:59:08', NULL, NULL),
(722, 'Le management entre tradition et renouvellement édition révisée', '978-2-89105-323-5', 'Omar AKTOUF', 'Gaëtan morin', 1989, 'Français', 'Ouvrage', NULL, 'Bibliothèque principale', NULL, NULL, '#7A2E2E', 'livre', 492, '2023-05-16 14:18:38', NULL, NULL),
(723, 'Le management entre tradition et renouvellement édition révisée', '978-2-89105-323-5', 'Omar AKTOUF', 'Gaëtan morin', 1989, 'Français', 'Ouvrage', NULL, 'Bibliothèque principale', NULL, NULL, '#2E5E4E', 'livre', 492, '2023-05-16 14:18:39', NULL, NULL),
(724, 'Le management entre tradition et renouvellement édition révisée', '978-2-89105-323-5', 'Omar AKTOUF', 'Gaëtan morin', 1989, 'Français', 'Ouvrage', '658 AKT', 'Bibliothèque principale — Management', NULL, NULL, '#5B3A7A', 'livre', 492, '2023-05-16 14:18:39', NULL, NULL),
(725, 'La philosophie américaine', '978-2-8041-1003-1', 'Gerard DELEDALLE', 'Nouveaux Horizons', 1987, 'Français', 'Ouvrage', '100 DEL', 'Bibliothèque principale — Psychologie', NULL, NULL, '#8A5A00', 'livre', 292, '2023-05-16 14:29:37', NULL, NULL),
(726, 'Le développement de systèmes d''information : Une méthode intégrée à la transformation des processus', '978-2-7605-0963-4', 'Suzanne RIVARD, Jean TALBOT', NULL, 1998, 'Français', 'Ouvrage', '003.54 RIV', 'Bibliothèque principale — Informatique', NULL, NULL, '#3D4F5C', 'livre', 540, '2023-05-16 15:08:13', NULL, NULL),
(727, 'La théorie de justice', '978-2-02-014601-2', 'John RAWLS', 'Nouveaux Horizons Seuil', 1987, 'Français', 'Ouvrage', '340 RAW', 'Bibliothèque principale — Droit', NULL, NULL, '#6B2D5C', 'livre', 668, '2023-05-16 15:18:10', NULL, NULL),
(728, 'La science des systèmes dans le domaine de la santé : L''information dans les systèmes de santé', '978-2-225-81546-1', 'Anonyme', 'MASSON', 1988, 'Français', 'Ouvrage', '613 SCI', 'Bibliothèque principale — Medecine', NULL, NULL, '#101B33', 'livre', 456, '2023-05-24 09:06:58', NULL, NULL),
(729, 'Exercices et problème résolus de recherche opérationnelle : graphes;leurs usages,leurs algorithmes', '978-2-903607-17-3', 'ROSEAUX', 'MASSON', 1983, 'Français', 'Ouvrage', '003 ROS', 'Bibliothèque principale — Généralité', NULL, NULL, '#1F4E79', 'livre', 300, '2023-05-24 09:20:12', NULL, NULL),
(730, 'Décision et inférence statistique en affaires', '978-0-7746-6683-1', 'Jean-Marc MARTEL', 'Les presses de l''université de Laval', 1973, 'Français', 'Ouvrage', '530.13 MAR', 'Bibliothèque principale — Statistique', NULL, NULL, '#7A2E2E', 'livre', 420, '2023-05-24 09:31:37', NULL, NULL),
(731, 'Exercice et problèmes résolus de récherche opérationnelle : T.2. phénomènes aléatoires en recherches opérationnelles', '978-2-903607-18-0', 'ROSEAUX', 'MASSON', 1983, 'Français', 'Ouvrage', '003 ROS', 'Bibliothèque principale — Généralité', NULL, NULL, '#2E5E4E', 'livre', 201, '2023-05-24 09:44:10', NULL, NULL),
(732, 'Pratique de la sécurité dans l''entreprise : Organisation de la fonction de sécurité', '978-2-7081-0351-1', 'Jackie BOISSELIER, Gérard BOUE', 'Les éditions d''organisation', NULL, 'Français', 'Ouvrage', '005.8 BOI', 'Bibliothèque principale — Généralité', NULL, NULL, '#5B3A7A', 'livre', 320, '2023-05-24 09:57:42', NULL, NULL),
(733, 'Systemes asservis 2 : Cours et problèmes', NULL, 'J.J. DISTEFANO, A.R. STUBBERUS, I.J WILLIAMS', 'Cenelière/McGraw-Hill', 1975, 'Français', 'Ouvrage', '378.51 DIS', 'Bibliothèque principale — Mathématiques', NULL, NULL, '#8A5A00', 'livre', 370, '2023-05-24 10:26:18', NULL, NULL),
(734, 'Mécanique des fluides et hydraulique : Cours et problèmes', '978-0-07-082100-2', 'Ranald V. GILES', 'Cenelière/McGraw-Hill', 1977, 'Français', 'Ouvrage', '378.51 GIL', 'Bibliothèque principale — Mathématiques', 'Index', NULL, '#3D4F5C', 'livre', 272, '2023-05-24 10:33:55', NULL, NULL),
(735, 'OHADA : Traité et actes uniformes commentés et annotés', '978-2-913556-32-4', 'Anonyme', 'Juriscope', 2022, 'Français', 'Codes', '346.11 OHA', 'Bibliothèque principale — Droit', NULL, NULL, '#6B2D5C', 'livre', 2063, '2023-11-06 10:00:22', NULL, NULL),
(736, 'Répenser la politique sociale en Côte D''Ivoire : Réflexions sur les interventions politique pour un développement équitable', NULL, 'Judicël Keadakan SAYE, Ulrich DJE', 'FRIEDRICH EBERT STIFTUNG', 2023, 'Français', 'Ouvrage', '320 SAY', 'Bibliothèque principale — Sciences Politiques', NULL, NULL, '#101B33', 'livre', 79, '2023-11-29 17:29:48', NULL, NULL),
(737, 'Des élections libres et transparentes? : Normes,Curiosités,Manipulations', NULL, 'Michaël KRENNERICH', 'FRIEDRICH EBERT STIFTUNG', 2023, 'Français', 'Ouvrage', '320 KRE', 'Bibliothèque principale — Sciences Politiques', NULL, NULL, '#1F4E79', 'livre', 364, '2023-11-29 17:39:57', NULL, NULL),
(738, 'Lhomme aux chaussettes rouges', '979-1-06-999609-0', 'Stanislas ZEZE', NULL, 2022, 'Français', 'Non classé', 'ZEZ', 'Bibliothèque principale — Généralité', NULL, 'biographie zeze stanislas generation', '#7A2E2E', 'livre', NULL, '2024-04-02 10:41:40', NULL, NULL),
(739, 'Le médiateur de la République de Côte d''Ivoire : défis et perspective d''une institution peu connue', '978-2-918466-49-9', 'Issa TOURE', 'CNDJ', NULL, 'Français', 'Non classé', 'TOU', 'Bibliothèque principale — Droit', NULL, 'mediateur cote ivoire institution', '#2E5E4E', 'livre', NULL, '2024-04-02 12:31:08', NULL, NULL),
(740, 'L’EFFET DE LA STRUCTURE DU MARCHE BANCAIRE SUR LA PROFITABILITÉ EN ZONE (UEMOA)', NULL, 'Anonyme', 'IUA', 2023, 'Français', 'Non classé', '330 EFF', 'Bibliothèque principale — Economie', NULL, 'marche structure banque uemoa', '#5B3A7A', 'livre', 83, '2024-04-03 11:38:11', NULL, NULL),
(741, 'Adéquation du capital et offre de crédit dans la communauté économique des états de l''Afrique de l''ouest (CEDEAO) : le rôle des régimes de change', NULL, 'Nana CISSE', 'IUA', NULL, 'Français', 'Non classé', 'CIS', 'Bibliothèque principale — Economie', NULL, 'credit economie adequation capital afrique ouest', '#8A5A00', 'livre', NULL, '2024-04-03 12:44:39', NULL, NULL),
(744, 'Revue de gouvernance éthique et société', '29586283', 'Anonyme', 'CERAP', NULL, 'Français', 'Science politique', NULL, 'Bibliothèque principale', NULL, 'gouvernance ethique societe', '#101B33', 'livre', NULL, '2024-04-04 10:48:13', NULL, NULL),
(745, 'vol1/n°2 - Revue de gouvernance éthique et société', NULL, 'CERAP', NULL, 2023, 'Français', 'Non classé', NULL, 'Bibliothèque principale', NULL, NULL, '#1F4E79', 'livre', NULL, '2024-04-04 10:57:24', NULL, NULL),
(746, 'Modes de construction et dynamisme des conflits autour du foncier rural dans la région du Tonkpi en Côte D''Ivoire', NULL, 'Roméo BIE', NULL, 2023, 'Français', 'Non classé', NULL, 'Bibliothèque principale', 'La stabilité en milieu rural ivoirien mais principalement dans la région du Tonkpi est beaucoup approuvée par de nombreux conflits autour du foncier. examinant les causes de ce phénomène, cette étude a spécifiquement analysée de constructions et son dynamisme.', 'conflits foncier rural construction dynamisme region tonkpi cote ivoire', '#7A2E2E', 'livre', 31, '2024-04-04 11:17:47', NULL, NULL),
(747, 'Migrations internationales et développement locale au Niger : Cas des communes a fort taux d’émigration dans la région de Zinder', NULL, 'Laouali BRAH MALAM MAMAN', NULL, 2023, 'Français', 'Non classé', NULL, 'Bibliothèque principale', 'L''objectif de cette étude est de montrer l''impact des migrations internationales sur le développement local de la région de Zinder au Niger.Elle vise a identifier les investissements des migrants internationaux qui favorisent le développement social et économique dans les communes a fortes taux d''émigration dans la région de Zinder.', 'migrations internationale retour migrants developpement local transferts monetaire investissement productif', '#2E5E4E', 'livre', 67, '2024-04-04 11:41:55', NULL, NULL),
(748, 'La politique de justice transitionnelle africaine : Une relecture critique', NULL, 'Fidèle INGIYIMBERE', NULL, 2023, 'Français', 'Non classé', NULL, 'Bibliothèque principale', 'Après un long processus qui s''inscrit dans les objectif de l''union africaine qui veut promouvoir une culture de la démocratie,de la bonne gouvernance et la protection des droits de l''homme ainsi que la lutte contre l''impunité.L''union s''est dotée,en 2019 d''une politique de la justice transitionnelle africaine (PJTUA).', 'justice transitionnelle justice retributive justice restaurative justice redistributive justice traditionnelle', '#5B3A7A', 'livre', 102, '2024-04-04 12:36:42', NULL, NULL),
(749, 'Revue économique et financière ivoirienne', NULL, 'Anonyme', 'REFI', 2022, 'Français', 'Finance', NULL, 'Bibliothèque principale', NULL, 'economie transformation industrialisation tresor pay tresor money', '#8A5A00', 'livre', NULL, '2024-04-04 13:22:14', NULL, NULL),
(750, 'N°58 - Editoral', NULL, 'DDAP', NULL, 2022, 'Français', 'Non classé', NULL, 'Bibliothèque principale', 'A l''occasion du traditionnel message du nouvel le 31 Décembre 2021,le Président de la République,Alassane OUATTARA a annoncé qu''après avoir réalisé un taux de croissance économique positif d''environ 2% en 2020.', NULL, '#3D4F5C', 'livre', NULL, '2024-04-04 13:33:16', NULL, NULL),
(751, 'Données conjoncturelles', NULL, 'Ministère des budget et des finances', NULL, 2022, 'Français', 'Non classé', NULL, 'Bibliothèque principale', 'La Côte d''Ivoire a emprunté la voie de l''émergence depuis 2011.', 'industrialisation secteur prive', '#6B2D5C', 'livre', 11, '2024-04-04 13:47:53', NULL, NULL);
INSERT INTO _xl_notices (pmb_id, titre, isbn, auteur, editeur, annee, langue, categorie, cote, localisation, resume, mots_cles, couleur, type_document, nb_pages, date_ajout, filiere, cycle) VALUES
(752, 'Actualité', NULL, 'Ministère des budget et des finances', NULL, 2022, 'Français', 'Non classé', NULL, 'Bibliothèque principale', 'Oeuvre des application;tresor pay;tresor money', NULL, '#101B33', 'livre', 38, '2024-04-04 13:54:54', NULL, NULL),
(753, 'Dictionnaire philosophie', '978-2-13-080435-2', 'André COMTE-SPONVILLE', NULL, 2021, 'Français', 'Science politique', '320 COM', 'Bibliothèque principale — Sciences Politiques', 'J''aime les définitions. J''y vois davantage qu''un jeu ou qu''un exercice intellectuel : une exigence de la pensée. Pour ne pas se perdre dans la forêt des mots et des idées. Pour trouver son chemin, toujours singulier, vers l''universel. La philosophie a son vocabulaire propre : certains mots qui n''appartiennent qu''à elle, d''autres, plus nombreux, qu''elle emprunte au langage ordinaire, auxquels elle donne un sens plus précis ou plus profond. Cela fait une partie de sa difficulté comme de sa force. Un jargon ? Seulement pour ceux qui ne le connaissent pas ou qui s''en servent mal. Voltaire, à qui j''emprunte mon titre, a su montrer que la clarté, contre la folie des hommes, était plus efficace qu''un discours sibyllin ou abscons. Comment combattre l''obscurantisme par l''obscurité ? La peur, par le terrorisme ? La bêtise, par le snobisme ? Mieux vaut s''adresser à tous, pour aider chacun à penser. La philosophie n''appartient à personne. Qu''elle demande des efforts, du travail, de la réflexion, c''est une évidence. Mais elle ne vaut que par le plaisir qu''elle offre : celui de penser mieux, pour vivre mieux. C''est à quoi ces 2 267 définitions voudraient contribuer." Nouvelle édition intégralement revue et augmentée de 613 nouvelles entrées.', 'politique philosophie science', '#1F4E79', 'livre', 1415, '2024-05-27 09:55:29', NULL, NULL),
(754, 'Dictionnaire de sociologie', '978-2-218-74470-9', 'Anonyme', 'Paris:Hatier', 2004, 'Français', 'Science politique', '320 DIC', 'Bibliothèque principale — Sciences Politiques', 'Cette nouvelle édition du dictionnaire s''adresse à tous ceux, notamment les étudiants et les lycéens de la section ES, qui souhaitent aborder la sociologie. Les grands concepts (multiculturalisme, démocratie, exclusion sociale, femmes, médias...) et la pensée des auteurs de référence (R. Boudon, P. Bourdieu, E. Durkheim, K. Marx, A. de Tocqueville...) y sont expliqués dans une langue simple et claire. - 59 articles, clairement structurés. - Chaque article comporte en gras les définitions en liaison avec le thème de l''article. - Des tableaux et des schémas permettent de mieux visualiser les grands mécanismes sociologiques. - En fin d''ouvrage, les biographies des principaux sociologues et un index général détaillé pour retrouver les principales définitions à connaître dans la discipline.', 'sociologie science dictionnaire', '#7A2E2E', 'livre', 448, '2024-05-28 10:27:11', NULL, NULL),
(755, 'Introduction à la science politique : Éléments de sociologie politique', '978-2-247-18229-9', 'Dominique CHAGNOLLAUD DE SABOURET', 'Paris:Dalloz', 2018, 'Français', 'Science politique', '320 CHA', 'Bibliothèque principale — Sciences Politiques', 'Destiné à préparer au mieux l''examen, ce manuel se veut clair, synthétique et accessible dans l''étude des principaux thèmes de la discipline : l''Etat, les régimes politiques, les forces politiques, la participation politique, les élites, les politiques publiques... Cet ouvrage s''appuie sur les acquis fondamentaux de la sociologie politique, ses théories et ses auteurs, classiques ou modernes.', 'science politique gouvernement sociologie', '#2E5E4E', 'livre', 384, '2024-05-28 11:29:09', NULL, NULL),
(756, 'Qu''est-ce que la politique?', '978-2-02-093228-8', 'Hannah ARENDT, Jerome KOHN', 'Seuil', NULL, 'Français', 'Science politique', '320 ARE', 'Bibliothèque principale — Sciences Politiques', '"Le désir de se débarrasser de la politique est de plus en plus répandu. Il rend manifeste l''existence d''une crise, qui contraint à se demander : "qu''est-ce que la politique ?". Voilà la question permanente de la pensée d''Hannah Arendt, posée face au choc de l''évènement totalitaire et au développement ... Lire la suite 1 volume (306 p.) ; couv. ill. ; 18 cm Bibliogr. p. 45-[46]. Notes bibliogr. Index | Collection Points | texte établi par Jerome Kohn ; édition française, préface et notes de Carole Widmaier ; traduction de l''allemand par Carole Widmaier et Muriel Frantz-Widmaier et de l''anglais par Sylvie Taussig, avec l''aide de Cécile Nail Nouvelle traduction, édition augmentée. Le présent volume constitue l''édition française de la nouvelle édition américaine, datant de 2005 et réalisée par Jerome Kohn sous le titre The promise of politics (comportant une traduction des textes allemands, écrits entre 1956 et 1959, et enrichie d''une première partie composée d''articles inédits, écrits en 1953 et 1954), du texte Was is politik?, publié en 1993 et édité par Ursula Ludz, traduit une première fois en français aux éditions du Seuil et ayant fait l''objet d''une réédition allégée, comportant uniquement les textes d''Arendt, dans la collection "Points Essais", en 2001', 'science politique gouvernement', '#5B3A7A', 'livre', 298, '2024-05-30 09:25:22', NULL, NULL),
(757, 'Histoire des idées politique dans l''antiquité et au moyen âge', NULL, 'Nemo PHILIPPE', 'PUF', 2014, 'Français', 'Science politique', '320 PHI', 'Bibliothèque principale — Sciences Politiques', 'Ce volume propose une histoire raisonnée de la tradition politique occidentale dans l''Antiquité et au Moyen Âge. Cette tradition a trois sources, la Grèce, Rome et la Bible, qui se sont mutuellement fécondées jusqu''à donner naissance, dans l''Europe du Moyen Âge, aux représentations et doctrines de l''État de droit.L''ouvrage présente la vie et l''oeuvre des auteurs (Platon, Aristote, Xénophon, les stoïciens, Polybe, Cicéron, Sénèque, Tacite, saint Paul, Dion Chrysostome, saint Augustin, saint Thomas, les romanistes et les canonistes, Dante, Marsile de Padoue, Jean Gerson, Nicolas de Cues...) et expose en détail leurs doctrines. Il décrit les principales institutions politiques et juridiques. Le cadre historique est chaque fois précisé.', 'histoire idee politique antiquite moyen age', '#8A5A00', 'livre', 1121, '2024-05-30 09:44:38', NULL, NULL),
(758, 'Le droit constitutionnel', '978-2-13-078927-7', 'Baranger DENIS', 'PUF', 2017, 'Français', 'Droit constitutionnel', '342.02 DEN', 'Bibliothèque principale — Droit civil', 'Le droit constitutionnel fixe les limites du pouvoir politique. Il pose des normes. Mais le droit constitutionnel est aussi un ensemble d''idées et d''institutions qui permettent aux démocraties modernes de fonctionner.Alors que l''application de la question prioritaire de constitutionnalité place aujourd''hui régulièrement le droit constitutionnel au coeur de l''actualité, cet ouvrage donne à comprendre l''architecture propre à ce droit. Il se concentre ainsi sur les deux dimensions du droit constitutionnel moderne : le pouvoir et la légitimité.', 'droit constitution politique', '#3D4F5C', 'livre', 126, '2024-05-30 09:58:56', NULL, NULL),
(759, 'La science politique', '978-2-7154-1386-3', 'Braud PHILIPPE', 'PUF', 2023, 'Français', 'Science politique', '320 PHI', 'Bibliothèque principale — Sciences Politiques', 'La science politique n’est pas née avec Platon, Hobbes ou Rousseau, ces monstres sacrés de la philosophie politique. Entendue strictement, elle est une discipline contemporaine, apparue au XXe siècle dans le sillage des grandes sciences sociales. Elle a pour objet « le politique », c’est-à-dire un champ social de contradictions et d’agrégations d’intérêts, régulé par un pouvoir détenteur de la coercition légitime. Quels sont ses domaines, ses acteurs, ses problématiques et ses écoles ?', 'science politique gouvernance', '#6B2D5C', 'livre', 128, '2024-05-30 10:40:29', NULL, NULL),
(760, 'Dictionnaire de la science politique et des institutions politiques', '978-2-200-63470-4', 'Anonyme', 'Armand colin', NULL, 'Français', 'Science politique', '320 DIC', 'Bibliothèque principale — Sciences Politiques', 'Ce Dictionnaire de la science politique et des institutions politiques couvre deux domaines distincts, la théorie politique (ses concepts, ses méthodes), et la pratique, inscrite dans les institutions politiques et dans l’exercice du pouvoir. Ce dictionnaire traite en priorité de la France et des pays francophones, tout en s’efforçant d’élargir le champ de la comparaison à la dimension européenne et même mondiale.', 'dictionnaire science politique institution', '#101B33', 'livre', 320, '2024-05-30 11:08:28', NULL, NULL),
(761, 'Dictionnaire des méthodes qualitative en sciences humaines', '978-2-200-24449-1', 'Mucchielli ALEX', 'Armand colin', 2009, 'Français', 'Dictionnaire', '300.4 ALE', 'Bibliothèque principale — Généralité', 'Dans les sciences humaines et sociales, la recherche du sens est fondamentale, et nécessite les instruments appropriés que sont les « méthodes qualitatives ». Ce sont des stratégies de recherche combinant diverses techniques de recueil et d’analyse qualitatives dans le but d’expliciter, en compréhension, un phénomène. Les méthodes qualitatives utilisent diverses opérations et manipulations, matérielles et/ou intellectuelles, destinées à aider le chercheur dans sa volonté de faire surgir le sens : dénomination, transcription, découpage, mise en tableau, mise en relation, confrontation à des grilles, transposition en d’autres termes, regroupement, comparaison, confrontation à des savoirs, induction, réduction à des constantes ou à des formes… Ce dictionnaire : • présente la quasi-totalité des techniques et des méthodes qualitatives validées et disponibles à ce jour ; • démontre la cohérence fondamentale de ces méthodes autour de leurs paradigmes de référence et ouvre ainsi la possibilité d’utiliser des méthodes qui apparaissaient, à tort, liées à des disciplines spécifiques ; • permet aux lecteurs de trouver la matière nécessaire à leur propre réflexion méthodologique pour construire, eux-mêmes, la méthode de recherche appropriée à leur objet d’étude. 20 spécialistes • 250 entrées • 20 techniques • Plus de 50 méthodes • Index • Liste des sigles Cette troisième édition, enrichie et augmentée pour tenir compte de l’évolution des connaissances, s’adresse à l’ensemble des étudiants et professionnels des sciences humaines et sociales. En lire moins', 'science methode qualitative science humaine', '#1F4E79', 'livre', 312, '2024-05-30 11:28:12', NULL, NULL),
(762, 'Grand Atlas historique duby', '978-2-03-601360-5', 'Anonyme', 'Larousse', 2021, 'Français', 'Dictionnaire', '703 GRA', 'Bibliothèque principale — Dictionnaires', 'Toute l’histoire du monde en plus 300 cartes : de la préhistoire à nos jours. Afin d’appréhender les grandes invasions, les civilisations précolombiennes, l’influence des croisades, les guerres mondiales, les rapports internationaux depuis la chute du Mur, ou encore le développement du terrorisme mondial, cet ouvrage permet de visualiser, à travers plus de 300 cartes mises à jour, les grandes périodes, les enjeux majeurs, les événements fondamentaux. Une bonne carte vaut mieux qu’un long discours : le Grand Atlas historique Duby met en scène les grandes étapes fondamentales de l’histoire de l’humanité (depuis l’apparition du genre Homo jusqu’aux principales zones de tension dans le monde actuel), clarifie les conflits les plus compliqués (la guerre de Trente Ans, les partages de la Pologne…) et les périodes les plus troubles (la Chine des Qing, les conflits du Caucase…). Il donne à voir les grands mouvements inscrits dans la durée (exil des communautés juives d’Europe au Moyen Âge, tensions intercommunautaires dans les Balkans, décolonisation…), mais aussi les phénomènes économiques et artistiques. Cet ouvrage de référence fait également une large place aux enjeux géopolitiques actuels, ainsi qu’aux nouvelles problématiques environnementales du monde contemporain. Accompagné de textes explicatifs, de chronologies et ponctué d’illustrations, cet Atlas s’adresse à tous ceux qui ont besoin de voir pour comprendre.', 'hisoire monde', '#7A2E2E', 'livre', 352, '2024-05-30 11:50:26', NULL, NULL),
(763, 'Atlas historique duby', '978-2-03-602414-4', 'Anonyme', 'Larousse', 2022, 'Français', 'Dictionnaire', '703 ATL', 'Bibliothèque principale — Dictionnaires', 'L’Atlas historique Duby présente les grandes étapes de l’histoire de l’humanité, décrypte les conflits les plus compliqués et les périodes les plus troubles, mais également les phénomènes économiques et artistiques.', 'histoire monde carte', '#2E5E4E', 'livre', 360, '2024-05-30 12:04:22', NULL, NULL),
(764, 'Régime indemnitaire des contrats publics : Comment concilier contrats publics et finance d''entreprise?', '978-2-7110-3076-7', 'Lucien RAPP, Julien MOIROUX', 'LexisNexis', 2019, 'Français', 'Ouvrage', '352.5RAP', 'Bibliothèque principale — Droit', 'Les développements du présent ouvrage décrivent, analysent, synthétisent à l''intention des praticiens du droit, de la banque, de la finance, nationale et internationale, le régime et la pratique des indemnités prévues dans les contrats publics qui font appel à un financement externe.

Bbliogr.;', 'regime contrat contrat public marche public', '#5B3A7A', 'livre', 330, '2024-09-23 11:17:52', NULL, NULL),
(765, 'Précis de droit de l''énergie', '978-2-14-048870-2', 'François CAMPAGNOLA', 'L''HARMATTAN', 2023, 'Français', 'Ouvrage', '333.79 CAM', 'Bibliothèque principale — Droit', 'Le droit de l''énergie recouvre les aspects juridiques respectivement internes et internationaux de l''énergie. Dans le premier cas, on traitera du droit français de l''énergie tandis que, dans le second cas, on traitera de l''internationalisation de son économie et du développement du droit européen applicable. Les trois défis qui pèsent sur le droit contemporain de l''énergie sont ceux de son internationalisation, de sa libéralisation économique et de sa décarbonation. À côté des règles issues de l''OMC et de la Charte de l''énergie pour ce qui est notamment du transit, l''internationalisation de l''énergie prend une forme régionale parce que nombre de règles économiques et environnementales procèdent en Europe du droit européen. Dans le deuxième cas, les grands équilibres énergétiques sont fixés par le droit des marchés qui conditionne les prix ainsi que par la structure des contrats énergétiques qui lient entre eux les acteurs de l''énergie. L''objectif de décarbonation des économies conditionne enfin la structure des mix énergétiques nationaux par les réductions de la consommation en hydrocarbures qu''ils imposent et par le poids croissant des énergies renouvelables qu''ils impliquent.', 'droit energie mer', '#8A5A00', 'livre', 274, '2024-11-11 09:44:59', NULL, NULL),
(766, 'Droit comparé de la commande publique au sein de l''UEMOA : Etude des droits des marchés publics de Burkina Faso, de la Côte d''Ivoire,du Mali et du sénégal', '978-2-343-23269-0', 'Bakary DRAME', 'Harmattan', 2024, 'Français', 'Ouvrage', '340.2 DRA', 'Bibliothèque principale — Droit', 'L''intégration à travers le domaine de la commande publique a été l''occasion pour l''UEMOA de s''intéresser au cadre juridique de cette sphère du droit public des affaires. S''ensuivit l''édiction des directives permettant de renouveler la notion des marchés publics, ainsi que les règles fondamentales de passation, d''exécution et du cadre contentieux. Toutefois, ce nouveau droit n''a pas encore atteint la maturité adéquate. Cela s''observe à travers l''incohérence de réglementations nationales. Cet ouvrage a donc pour objectif de retracer le degré de convergence et de divergence entre les Etats membres dans l''application des règles communautaires relatives à la commande publique.', 'droit compare commande publique uemoa', '#3D4F5C', 'livre', 426, '2024-11-11 10:18:52', NULL, NULL),
(767, 'Droit des biens publics', '978-2-275-13124-5', 'Philippe YOLKA', 'LGDJ,Lestenso éditions', 2024, 'Français', 'Ouvrage', '343 YOL', 'Bibliothèque principale — Droit', 'Du premier cri (à la maternité) au dernier souffle (et à la paix des cimetières), les biens publics forment le décor de la comédie humaine. Qu''ils étudient et se cultivent (bâtiments scolaires ou universitaires, bibliothèques, musées), convolent en justes noces (et en mairie), fassent du sport (gymnases, stades), se délassent comme se prélassent (loisirs en espaces naturels, farniente sur les plages, etc.), circulent (voies et transports publics), communiquent entre eux (usage des fréquences hertziennes pour la téléphonie) ou au-delà (édifices publics du culte), nos contemporains évoluent en permanence au contact d''immeubles et de meubles qui appartiennent aux collectivités ou aux établissements publics. C''est dire tout l''intérêt de connaître ces biens « spéciaux » échappant largement aux grilles d''analyse du droit civil, ce qu''ils recouvrent exactement comme les classifications du droit administratif, les règles applicables et les juridictions compétentes en cas de litige. L''ouvrage propose une vue synthétique et critique du droit domanial, retraçant son évolution historique - appréhendée en lien avec la théorie générale de l''État - avant d''envisager successivement l''entrée des biens dans les patrimoines administratifs, la structure de ces derniers (organisée autour de la distinction entre domaine public et domaine privé), la protection des propriétés publiques ainsi que leur gestion, enfin leurs utilisations et les modalités de leur cession.

Notes;bibliogr;Index;', 'droit droit biens publics', '#6B2D5C', 'livre', 202, '2024-11-11 10:57:48', NULL, NULL),
(768, 'Droit de la régulation de l''énergie', '978-2-275-11447-7', 'Olivier BEATRIX, Rémy COIN', 'LGDJ,Lestenso éditions', 2023, 'Français', 'Ouvrage', '333.79 BEA', 'Bibliothèque principale — Droit', 'Le droit de la régulation a pris une place importante à la fois dans la vie pratique des entreprises du secteur de l’énergie et dans la recherche universitaire. Paradoxalement, peu de publications synthétiques ont été consacrées à la régulation sectorielle de l’énergie alors même que de nombreuses problématiques sont liées à ce secteur en perpétuelle évolution et dont l’actualité récente a bien démontré l’importance et le caractère stratégique pour les États et les populations. Dès sa création en 2000, la Commission de régulation de l’énergie a assis sa légitimité en jouant un rôle prépondérant dans la création d’un accès non discriminatoire aux réseaux et la définition d’une doctrine tarifaire. Avec le développement de sa doctrine régulatoire générant un droit souple mieux adapté au secteur régulé, et la mise en place d’un Comité de règlement des différends et des sanctions, l’autorité a amplifié son rôle normatif. La Commission de régulation de l’énergie a dès lors été présente à toutes les étapes de l’évolution des marchés de l’énergie, sachant s’adapter à ses convulsions. Elle a démontré une vision prospective et répondu aux défis qui se présentent aujourd’hui, tels que les implications de la transition énergétique, la décarbonation de la production d’électricité, le verdissement du gaz naturel, ou encore le développement de l’hydrogène. Cet ouvrage expose et analyse l’action du régulateur français de l’énergie. Il ne se résume pas à un examen complet des pouvoirs dont dispose le régulateur français, mais replace cette compétence dans le contexte historique et politique du monde de l’énergie, permettant une approche dynamique et pratique de l’action régulatoire. Par son caractère à la fois théorique et pratique, il s’adresse à un large public de praticiens du droit de l’énergie, tels que les avocats, magistrats, juristes d’entreprise et universitaires mais également aux agents et élus des collectivités territoriales et ainsi qu’aux opérateurs dans le domaine de l’énergie.

Note;bibliogr;index;', 'droit droit regulation energie', '#101B33', 'livre', 192, '2024-11-11 11:29:55', NULL, NULL),
(769, 'Le financement de projet en Afrique', '978-2-275-15318-6', 'Boris MARTOR, Ousmane DIAWARA', 'LGDJ,Lestenso éditions', 2024, 'Français', 'Ouvrage', '379.1 MAR', 'Bibliothèque principale — Droit', 'Le développement des infrastructures en Afrique est un impératif pour la satisfaction des besoins des populations et un levier majeur de développement économique et social. Des solutions de financement existent pour combler le déficit et pallier les capacités d’investissement contraintes des États, en associant notamment le secteur privé et en recourant au financement de projet. Cette technique de financement, déjà utilisée depuis plusieurs décennies en Afrique, gagne en importance. Elle fait intervenir de nombreux développeurs, industriels, investisseurs et établissements financiers qui collaborent ainsi avec le secteur public. Compte tenu des enjeux et spécificités du continent africain, cet ouvrage aborde les modalités particulières de cette technique dans cette zone. Dans sa première partie, l’ouvrage décrit les enjeux et défis liés à la structuration d’un financement de projet en Afrique. Il apporte un éclairage sur les prérequis, les secteurs concernés, les acteurs, les étapes de structuration et les différents contrats de projet. Dans sa deuxième partie, il détaille les acteurs, leur rôle respectif, les principes de bancabilité et les contrats de financements associés au financement de projet ainsi que l’importance du modèle financier dans ce processus. Enfin, dans sa troisième partie, il décrit comment les projets d’infrastructures en financement de projet sont exécutés une fois financés, suivis dans leur exécution, et analyse la gestion des différends et le refinancement des projets. Des annexes illustrant les propos des auteurs sont également proposées pour la mise en pratique des différents concepts abordés. Cette deuxième édition enrichie et remaniée comprend des éléments supplémentaires sur certains secteurs ainsi que de nombreuses mises à jour. S’adressant à un public de praticiens, juristes, banquiers, développeurs, universitaires et étudiants, les auteurs tirent profit de leur expérience sur des projets d’infrastructures sur le continent.

Bibliogr;annexe;index;', 'droit finance afrique projet', '#1F4E79', 'livre', 408, '2024-11-11 12:24:51', NULL, NULL),
(770, 'Droit public des affaires', '978-2-275-13066-8', 'Sophie NICINSKI', 'LGDJ,Lestenso éditions', 2023, 'Français', 'Ouvrage', '343 NIC', 'Bibliothèque principale — Droit', 'Le droit public des affaires est le droit des relations entre l’administration et les opérateurs économiques. Il regroupe ce que l’on appelle communément le droit public économique (administration de l’économie et entreprises publiques) et le droit de la commande publique. Cette discipline repose sur trois piliers, que sont les trois positions de l’administration vis-à-vis du monde économique, les trois corpus de règles constituant le droit public des affaires. Tout d’abord, l’administration réglemente, influence, oriente, dirige ou protège le marché et ses opérateurs économiques. C’est la régulation de l’économie, qui renvoie aux prérogatives de l’administration pour limiter, encadrer l’accès au marché, définir sa structure, réglementer son fonctionnement, préserver son caractère concurrentiel et aider les opérateurs. Ensuite, l’État ou les autres personnes publiques peuvent être eux-mêmes opérateurs, fournisseurs de biens et de services sur le marché. Cette participation au marché est réglée par le régime juridique applicable au secteur public, composé d’entreprises à participation publique. Enfin, les personnes publiques, en position de demandeurs sur le marché, engagent une relation de collaboration avec les opérateurs économiques pour satisfaire leurs besoins. Cette collaboration est régie par le droit de la commande publique et les contrats voisins. La neuvième édition est à jour des réformes récentes et rend compte des dernières jurisprudences. Pour la première fois, le droit public des affaires est abordé sous l’angle des trois fonctions de l’administration vis-à-vis de l’économie, étudiées dans un seul et même ouvrage destiné aussi bien aux étudiants de masters 1 et 2 qu’aux professionnels.', 'droit droit public droit affaires', '#7A2E2E', 'livre', 912, '2024-11-11 12:52:00', NULL, NULL),
(771, 'Droit du commerce international et des investissements étrangers', '978-2-275-05472-8', 'Mathias AUDIT, Sylvain BOLLEE, Pierre CALLE', 'LGDJ,Lestenso éditions', 2019, 'Français', 'Ouvrage', '343.087 AUD', 'Bibliothèque principale — Droit', 'Le traitement juridique des relations économiques internationales fait appel à deux ensembles de règles : celles du droit du commerce international et celles du droit des investissements étrangers. Traditionnellement présentées comme distinctes et abordées comme telles, l’une et l’autre branche n’en sont pas moins étroitement liées : si la première représente le cadre normatif dans lequel s’inscrit toute opération économique internationale, la seconde y introduit des mécanismes spécifiques, voués à encadrer et éventuellement protéger les opérations tendant à l’obtention ou au développement d’un actif sur le territoire d’un État étranger. Ce constat de complémentarité fonde l’approche du présent ouvrage, qui consiste à traiter tout à la fois de chacune des deux branches. Sont abordés successivement le statut juridique des acteurs impliqués dans les relations économiques internationales (sociétés commerciales mais aussi États et autres collectivités publiques), le régime des opérations et le contentieux, tant judiciaire qu’arbitral. L’ouvrage s’adresse aux étudiants suivant des enseignements relatifs au droit du commerce international, au droit des investissements étrangers ou à des aspects plus particuliers tels que les contrats internationaux, l’arbitrage ou le contentieux judiciaire international. Il s’adresse également aux professionnels du droit dont la pratique a trait aux affaires internationales.

Bibliogr.;index;', 'droit commerce international investissement etranger', '#2E5E4E', 'livre', 816, '2024-11-11 13:06:52', NULL, NULL),
(772, 'L''innovation dans les contrats de la commande publique', '978-2-275-11036-3', 'SOphie MESLIN-LIERE', 'LGDJ,Lestenso éditions', 2022, 'Français', 'Ouvrage', '338.064 MES', 'Bibliothèque principale — Droit', 'Sous l''impulsion du droit de l''Union européenne, réformé par les directives « marchés publics » et « concessions » du 26 février 2014, désormais transposées dans le Code de la commande publique, les contrats du même nom ont vocation à promouvoir l''innovation. La présente thèse tend à montrer qu''au stade de leur formation, les objectifs multiples assignés aux contrats de la commande publique, particulièrement l''ouverture à la concurrence, les empêchent d''être des vecteurs efficaces d''innovation. En effet, les instruments dédiés à l''innovation, que sont notamment le partenariat d''innovation, les variantes, ou les dérogations liées à l''achat innovant, voient leur potentiel entravé par une application stricte des principes de la commande publique qui sous-tendent la mise en concurrence (égalité de traitement, liberté d''accès et transparence). Il appartient en revanche aux parties de construire leur relation contractuelle en tenant compte des caractéristiques de l''innovation, telles que l''évolutivité et la performance. C''est donc le contrat, en tant qu''instrument d''anticipation, qui constitue un promoteur efficace de l''innovation. La présente thèse est à jour des réformes récentes du droit de la commande publique, principalement la codification du Code de la commande publique en 2019 et les nouveaux modèles de CCAG publiés en 2021.', 'droit contrat innovation commande publique', '#5B3A7A', 'livre', 528, '2024-11-11 13:29:43', NULL, NULL),
(773, 'Le moment régulateur : Naissance d''une contre-culture de gouvernement', '978-2-7246-4205-6', 'Antoine VAUCHEZ', 'les presses de Sciences Politique', 2024, 'Français', 'Science politique', '320 VAU', 'Bibliothèque principale — Sciences Politiques', 'En retraçant l''histoire et la sociologie des acteurs publics et privés de la régulation, cet ouvrage montre que ce phénomène ne se résume pas à une accumulation de compétences, de pouvoirs, mais qu''il témoigne aussi de la revendication d''une nouvelle modernité administrative et d''une plus grande efficacité politique. Lire la suite Les mots de la régulation sont aujourd''hui omniprésents au sein de l''État comme à sa périphérie. On « régule » le numérique, la concurrence, les produits financiers ou encore les prix de l''énergie. On « régule » aussi, au-delà des domaines économiques auxquels le mot a d''abord été associé, les données personnelles, le temps de parole des candidats à la présidentielle, le médicament ou l''audiovisuel. Loin de n''y voir qu''un effet de mode sémantique, les auteurs de cet ouvrage proposent de suivre l''avènement de ce moment régulateur autour d''un pôle de petites bureaucraties indépendantes (Cnil, Arcom, Autorité de la concurrence, etc.) qui n''ont cessé d''élargir leur influence depuis les années 2000. En retraçant l''histoire et la sociologie des acteurs publics et privés de la régulation, de Google jusqu''au Conseil d''État, ils montrent que ce phénomène ne se résume pas à une accumulation de compétences et de pouvoirs, mais qu''il témoigne aussi de la revendication d''une nouvelle modernité administrative et d''une plus grande efficacité politique. Devenue ainsi le laboratoire d''une contre-culture de gouvernement, la régulation bouscule aujourd''hui les frontières de l''administration et du politique, du public et du privé, du national et de l''européen, au risque de désorienter l''équilibre précaire de nos démocraties.

Bibliogr.;Annexe;', 'science politique gouvernance regulateur', '#8A5A00', 'livre', 411, '2024-11-11 15:56:35', NULL, NULL),
(774, 'Traité de contentieux de la commande publique', '978-2-281-13634-0', 'Olivier GUEZOU', 'Moniteur', 2023, 'Français', 'Ouvrage', '346.02 GUE', 'Bibliothèque principale — Droit', 'La 3e édition de cet ouvrage de référence analyse l’ensemble du contentieux de la commande publique en prenant appui sur la qualité du requérant. Cette nouvelle édition intègre les récentes modifications du Code de la commande publique, les dernières évolutions jurisprudentielles et contient de nombreux schémas. L’évolution des sources, des notions, des catégories et du fond du droit de la commande publique entre en résonance avec celle, non moins fondamentale, d’un contentieux des contrats administratifs dont l’architecture a été, en quelques années seulement, totalement repensée. La logique des recours, les raisonnements suivis et l’office du juge permettent désormais de mieux tenir compte de la richesse de ces contrats particuliers dont la dimension économique se combine avec l’action publique et l’intérêt général. Le requérant est placé au coeur de l’action, le contrat étant le point de basculement chronologique d’une logique de protection à une autre. Aux concurrents évincés, la passation et son impact sur le contrat, selon une dynamique de liberté d’accès au marché économique. Aux parties, le contrat et son exécution, selon une approche centrée sur la protection des consentements et la loyauté contractuelle. Aux autres tiers enfin, des considérations variées d’intérêt général (environnement, finances locales, service public, etc.) justifiant l’existence d’un contentieux administratif d’un troisième type, encadré et aménagé. Mais le contentieux de droit commun ne peut pas tout et les spécificités des contrats de la commande publique imposent la protection de l’ordre public économique et de la probité, selon une logique répressive sanctionnant les pratiques anticoncurrentielles et le délit pénal de « favoritisme ». Le Traité de contentieux de la commande publique respecte cette architecture nouvelle et combine une étude précise des règles applicables avec la mise en perspective des logiques générales qui les orientent. Il offre ainsi au lecteur un accès simplifié à l’information en lui permettant d’entrer dans la partie qui le concerne plus directement, selon qu’il agit en tant que concurrent évincé (Partie 1), partie au contrat (Partie 2) ou qu’il est intéressé par un autre contentieux (Partie 3). Cette troisième édition, mise à jour et enrichie, comprend une table exhaustive de la jurisprudence citée et des « arbres à questions » permettant un accès plus facile à l’information.

Bibliogr.;index', 'traite contentieux commande publique', '#3D4F5C', 'livre', 1034, '2024-11-11 16:17:56', NULL, NULL),
(775, 'Traité de droit des énergies renouvelables', '978-2-281-12839-0', 'Bernadette LE BAUT-FERRARESE, Isabelle MICHALLET', 'Moniteur', 2012, 'Français', 'Ouvrage', '333.79 LEB', 'Bibliothèque principale — Droit', 'Les textes en matière d''énergie renouvelable ont été multipliés depuis la loi Pope, jusqu''aux lois Grenelle I et II, suivies de nombreux décrets pour leur application. Ils ont également apporté de nombreuses innovations, l''Union européenne a imposé de nouvelles contraintes et la jurisprudence est désormais abondante. En outre, l''accès à cette réglementation n''est pas facilité en raison du caractère évolutif de ce droit, de sa transversalité et de son instabilité. Le Traité de droit des énergies renouvelables offre une expertise juridique de chaque type d''énergie : énergies éolienne, solaire, hydraulique, biomasse, etc. Il analyse leur statut juridique, les règles applicables au droit du sol, de l''habitat et de l''environnement visant à encadrer leur exploitation, les aides publiques, les différentes taxations, quotas et actions sur l''offre et la demande. Par son amplitude d''analyse, l''ouvrage traite de toutes les disciplines du droit : droit privé, droit public, droit fiscal, droit international, droit européen, etc. Outil indispensable pour les spécialistes de l''énergie et les juristes, cet ouvrage s''adresse tant aux avocats, conseils juridiques, et enseignants qu''aux décideurs publics qui y trouveront toutes les données juridiques destinées à orienter leurs décisions

Bibliogr.Index;', 'traite droit energie renouvelable', '#6B2D5C', 'livre', 686, '2024-11-11 16:42:13', NULL, NULL),
(776, 'Compliance monumental goals', '978-2-8027-7079-4', 'Marie-Anne FRISON-ROCHE', 'Bruylant', 2023, 'Français', 'Ouvrage', '340 FRI', 'Bibliothèque principale — Droit', 'This book takes practical topics for using this notion to find new solutions in many sectors and difficult situations, such as Crisis or International Competitive Confrontation.

Contents', 'goals monumental', '#101B33', 'livre', 528, '2024-11-12 11:59:24', NULL, NULL),
(777, 'De la régulation à la compliance : quel rôle pour le juge? : Régards croisés du conseil d''Etat et de la cour de cassation colloque du 02 juin 2023', '978-2-11-174020-4', 'CONSEIL D''ETAT', 'La documentation Française', 2024, 'Français', 'Ouvrage', '340 CON', 'Bibliothèque principale — Droit', 'La compliance, parfois traduite par « conformité », se situe dans le prolongement du droit de la régulation et en constitue un nouveau pas décisif. La compliance rassemble l’ensemble des mécanismes mis en œuvre au sein d’une organisation pour atteindre des objectifs d’intérêt général (sécurité, durabilité) contrant ainsi les risques systémiques. Les entreprises, s’appuyant sur les règles, normes juridiques et éthiques qui portent ces valeurs qui s’imposent à elles et leur sont internalisées, peuvent tout à la fois prévenir le risque de sanctions et participer à cette alliance entre autorités publiques, opérateurs économiques et parties prenantes pour détecter et prévenir les catastrophes systémiques futures. Organisé par le Conseil d’État et la Cour de cassation, le colloque du 2 juin 2023 analyse ce changement de paradigme créé par cette nouvelle branche du droit.

Bibliogr.;', 'justice droits fondamentaux', '#1F4E79', 'livre', 214, '2024-11-12 12:24:30', NULL, NULL),
(778, 'Marchés : Règles et expressions dans la dynamique de l''interaction', '978-2-367-81374-5', 'Adda BENSLIMANE, Michelle DUPORT', 'Presse Universitaire de la Méditerranée', 2021, 'Français', 'Ouvrage', '330.126 BEN', 'Bibliothèque principale — Economie', 'Le marché ? Comment le définir, à quoi sert-il, comment le réguler ? Tout le monde a sa propre définition et croit savoir ce que c''est. Une notion banale, voire triviale en quelque sorte ! Pourtant c''est un concept complexe, protéiforme, un véritable objet de recherche. Ne devrait-on pas parler de marchés au pluriel ? Les approches du marché et les définitions sont nombreuses et il en existe autant que de disciplines et d''utilisateurs ; selon le produit ou le secteur, selon les facteurs de production, selon la demande, selon les volumes... mais également selon l''espace ou la temporalité. Si les économistes sont les premiers à avoir développé les analyses du marché, jusqu''à en faire la pierre angulaire de leurs recherches, les autres disciplines se sont naturellement emparées du concept qui caractérise nos sociétés depuis des siècles. Il n''est donc pas incongru de consacrer, dans cette nouvelle collection, un numéro dédié au marché. Le parti pris retenu dans ce numéro et plus largement dans la collection "Économie, Droit et Management" est celui de la pluridisciplinarité et des regards croisés indispensables pour traduire la complexité et comprendre le concept de marché."', 'economie marche economie politique concurrence droit commercial', '#7A2E2E', 'livre', 194, '2024-11-12 12:49:33', NULL, NULL),
(779, 'La réforme du droit de la commande Publique dans l''espace union économique et monétaire Ouest-Africaine(UEMOA)', '978-2-14-034320-9', 'Tahirou SANOU, Michel Filiga SAWADOGO, Séni Mahamadou OUEDRAOGO', 'Harmattan', 2023, 'Français', 'Ouvrage', '340.3 SAN', 'Bibliothèque principale — Droit', 'La réforme du droit de la commande publique opérée par l''UEMOA est-elle parvenue à son objectif de modernisation? Pour répondre à cette question autour de laquelle, la thèse, objet du présent ouvrage, a été construite, le dispositif normatif et institutionnel est scruté à l''aune de la pratique des acteurs pour conclure que la réforme instaure un régime juridique de la commande publique qui s''harmonise avec plus de cohérence et moins d''opacité, mais qui reste marqué par des insuffisances importantes. Ainsi, en harmonie avec divers textes communautaires édictés progressivement, le droit matériel et le droit formel de la commande publique au sein des États sont reconfigurés sous le prisme des standards internationaux, consacrant ainsi d''importantes innovations marquées par l''élargissement des sources du droit de la commande publique, l''extension de son champ d''application, la rationalisation et la modernisation des procédures de passation et d''exécution des contrats et la mutation du dispositif de gouvernance. Mais, aussi importantes soient-elles, ces innovations ont une portée limitée sur l''efficacité de la commande publique, la réforme n'' étant pas allée jusqu au bout de sa logique à bien des égards. La simplification inachevée des procédures, l''insuffisante prise en compte des objectifs de développement durable dans la commande publique et le poids du contrôle, notamment le contrôle juridictionnel des décisions des autorités nationales de régulation, sont les manifestations structurelles des insuffisances de la réforme"

Bibliogr.;Index;', 'achats gouvernementaux droit legislation uemoa', '#2E5E4E', 'livre', 462, '2024-11-12 13:11:30', NULL, NULL),
(780, 'Montages immobiliers publics', '978-2-915661-69-9', 'Aldo SEVINO, Camille MORCRETTE', 'EFE éditions', 2018, 'Français', 'Ouvrage', '344.06 SEV', 'Bibliothèque principale — Droit', 'La réalisation d''opérations immobilières publiques s''est considérablement complexifiée ces toutes dernières années en raison d''une part des nombreuses réformes réglementaires (réforme du code des marchés publics, du code de l''urbanisme, etc.) et d''autre part de l''obligation qui est faite aux collectivités territoriales d''assurer une mixité des fonctions sociales et urbaines à l''échelle du quartier et parfois même de l''immeuble (rez-de-chaussée dédié aux activités commerciales, logements sociaux en étage, parking public souterrain). Les acheteurs publics disposent pour réaliser de telles opérations complexes, de nombreux outils entre lesquels il convient de faire des choix en tenant compte des contraintes de financement, de maîtrise foncière ou de direction de l''opération. Le présent ouvrage a précisément pour objet de présenter les différents schémas contractuels disponibles, les conditions et les modalités de leur mise en oeuvre et leurs différentes conséquences tant pour l''acheteur public que pour l''opérateur privé. À cet effet, les auteurs abordent la question du montage d''une opération immobilière publique autour de questions pratiques et opérationnelles : . la maîtrise du projet. . la maîtrise foncière. . la définition de l''opération. . l''appréhension des contraintes d''urbanisme. . la réalisation des travaux. . la mise à disposition de l''ouvrage et des différents systèmes de garantie. Cette approche très pratique est le fruit de la collaboration entre un avocat et un consultant spécialiste de l''assistance à maîtrise d''ouvrage.

Index;table;', 'droit immobilier public montage', '#5B3A7A', 'livre', 280, '2024-11-12 13:36:54', NULL, NULL),
(781, 'Les entreprises publiques', '978281121841', 'Jean DUFAU', 'Editions du Moniteur', 2000, 'Français', 'Ouvrage', '338.62 DUF', 'Bibliothèque principale — Economie', 'Nationalisation, démocratisation, privatisation, restructuration, réforme de la Régie Renault, des postes et des télécommunications, ouverture du capital au secteur privé, contrats de plan et nouveaux rapports avec l''Etat : les entreprises publiques connaissent depuis ces dernières années des évolutions multiples et diverses qui ont bouleversé leur organisation et leurs missions. Aussi, près de vingt ans après la parution de son livre sur " Les entreprises publiques " qui a constitué alors la première étude d''ensemble sur le sujet, le professeur Jean Dufau a estimé indispensable de la refondre entièrement. Ainsi, cette deuxième édition est un nouveau livre. Fondé sur une documentation législative, réglementaire, jurisprudentielle et doctrinale abondante et surtout actuelle, cet ouvrage étudie l''ensemble des questions que soulèvent la configuration, la structure, l''activité et le contrôle des entreprises publiques, nationales et locales. Un sujet qui mérite, en effet, une étude approfondie, car ces entreprises occupent une place essentielle dans l''économie nationale : 13,3 % des effectifs salariés, 16 % de la valeur ajoutée brute, 27,4 % de la formation brute de capital fixe. Accompagné d''une table des matières détaillée et d''un index de plus de 200 entrées, ce livre constitue la source de référence nécessaire aux personnes et organismes que concernent directement le statut et le fonctionnement de ces entreprises (personnels, usagers et clients, entrepreneurs de travaux et industriels, responsables des administrations de l''Etat et des collectivités locales), aux praticiens des professions juridiques et judiciaires, ainsi qu''aux enseignants et étudiants.

Index;Annexe', 'droit etablissement public societe capital public economie mixte', '#8A5A00', 'livre', 357, '2024-11-12 13:56:52', NULL, NULL),
(782, 'Droit des contrats administratifs', '978-2-247-21470-9', 'Hélène HOEPFFNER', 'Dalloz', 2022, 'Français', 'Ouvrage', '342.06 HOE', 'Bibliothèque principale — Droit', 'Une synthèse du droit administratif et de ses récentes réformes en France et en Europe présentés sous cinq angles : l''identification, la formation, la classification, l''exécution et le contentieux. A jour du Code de la commande publique.', 'droit contrat contentieux classification contrat', '#3D4F5C', 'livre', 1062, '2024-11-12 14:11:31', NULL, NULL),
(783, 'Droit des contrats publics', '978-2-247-18968-7', 'François LICHERE', 'Dalloz', 2020, 'Français', 'Ouvrage', '344.05 LIC', 'Bibliothèque principale — Droit', 'Un plan de cours détaillé et une synthèse des notions clés La notion de " contrats publics " recouvre l''ensemble des contrats liés à l''accomplissement de la mission de service public (voirie, eau, nettoiement...) due par l''administration, les collectivités territoriales et les établissements publics ainsi que les personnes morales de droit public (régions, départements, communes...). Type de contrats particuliers, incluant certaines clauses (clauses exorbitantes de droit commun) et certaines contraintes (intérêt général), les contrats publics connaissent depuis plusieurs années des développements considérables. Cet ouvrage s''adresse principalement aux étudiants en droit (M 1) et aux juristes soucieux d''aborder une matière en pleine expansion. Il intéressera aussi tous ceux qui, praticiens des administrations et entreprises, cherchent à mieux comprendre le fonctionnement de l''administration contractuelle.

Index;', 'droit contrat contrat public', '#6B2D5C', 'livre', 170, '2024-11-12 14:27:17', NULL, NULL),
(784, 'Droit des activités numériques', '978-2-247-18227-5', 'Luc GRYNBAUM, Carroline LE GOFFIC, Ludovic PAILLER', 'Dalloz', 2023, 'Français', 'Ouvrage', '346 GRY', 'Bibliothèque principale — Droit', 'Ce Précis étudie le droit matériel des activités numériques : le contrat par voie électronique, les pratiques commerciales, les contrats spéciaux (consommation et prestataires). Il présente également les valeurs immatérielles de la société de l''information telles que la protection des créations intellectuelles, des marques et noms de domaines. Enfin, l''ouvrage revient sur le contentieux nés des activités numériques: la protection des libertés (données personnelles, liberté d''expression...) mais aussi les actions en responsabilité et les litiges internationaux.

Index', 'droit activite numerique droit activites', '#101B33', 'livre', 156, '2024-11-12 14:45:44', NULL, NULL),
(785, 'Droit international économique', '978-2-247-17063-0', 'Anonyme', 'Dalloz', 2017, 'Français', 'Ouvrage', '341.75 DRO', 'Bibliothèque principale — Droit', 'Ce précis s''efforce de rendre aussi clair et compréhensible que possible le droit international de l''économie dans ses diverses branches : lecommerce des biens et services,lestatut économique de l''étranger et de ses biens,l''investissement privé et le financement des échangesqu''il soit le fait d''institutions internationales comme le FMI ou des entreprises multinationales elles-mêmes avec les "euro-marchés". Si elles sont abordées successivement, ces différentes disciplines ne sont pas pour autant analysées de manière cloisonnée tant les interactions entre les trois branches sont nombreuses, comme l''attestent d''ailleurs les nouveaux accords commerciaux préférentiels. Aussi,les mécanismes institutionnels et les procédures de règlement des différendsadossés aux règles substantielles font l''objet d''une attention toute particulière, en ce qu''ils assurent dans une mesure certaine l''effectivité des disciplines. Enfin, cet ouvrage n''éclipse pasles débats profonds qui animent actuellement le droit international économique et les critiquesparfois vives qui le visent, que celles-ci concernent l''arbitrage États/investisseurs ou le rôle des institutions financières internationales face aux États en situation d''insolvabilité. Tels sont les différents aspects de ce Précis qui s''adresse tant aux étudiants de Master qu''aux universitaires et aux praticiens du droit international économique ou de la vie des affaires.

Index', 'droit droit international droit economique', '#1F4E79', 'livre', 2144, '2024-11-12 14:59:02', NULL, NULL),
(786, 'Droit administratif des biens', '978-2-247-20799-2', 'Jean-François GIACUZZO', 'Dalloz', 2023, 'Français', 'Ouvrage', '342.06 GIA', 'Bibliothèque principale — Droit', 'Le droit administratif des biens est la branche du droit administratif relative aux moyens matériels qui permettent à l''administration de satisfaire l''intérêt général. CeCoursl''appréhende à travers la trilogie classique " Domaines / Travaux et ouvrages publics / Expropriation ". Toutefois, il place la logique de la propriété publique au cœur de la présentation. La trilogie est donc " ventilée " dans une présentation qui s''articule sur la dynamique des biens publics. Une première partie est consacrée à l''identification des biens publics (les domaines public et privé), à travers le prisme de la propriété publique – laquelle peut néanmoins être dépassée pour appréhender l''ouvrage public. Une seconde partie s''intéresse à la gestion des biens publics, entendue au sens large. Elle expose les modes d''utilisation des biens publics, présentés sous forme d''" échelle ". Par ailleurs, elle appréhende les différentes modalités de leur " circulation " (acquisitions et cessions). Dans cette perspective, les travaux publics sont des opérations immobilières portant majoritairement sur des biens publics ; l''expropriation est un mode parmi d''autres – et très spécifique – d''acquisition de biens publics. S''il rend compte du dernier état du droit positif, leCoursexpose aussi le contexte historique et politique de sa maturation.

Index;', 'droit domaine public bien', '#7A2E2E', 'livre', 492, '2024-11-12 16:28:49', NULL, NULL),
(787, 'Droit public de l''économie', '978224704439', 'Pierre DELVOLVE', 'Dalloz', 2021, 'Français', 'Ouvrage', '343.03 DEL', 'Bibliothèque principale — Economie', 'Le droit public de l''économie s''entend, non seulement des règles qui régissent l''intervention de l''État et des autres personnes publiques dans l''économie, mais également de celles qui garantissent la liberté d''entreprendre ou de circulation. Les pouvoirs publics disposent donc encore de structures en charge des questions économiques, que ce soit pour l''aménagement du territoire ou la régulation des marchés avec le Conseil de la concurrence ou la Commission des opérations de bourse. De même, les entreprises publiques demeurent soumises à des dispositions de droit public complexes au regard d''une activité commerciale soumise à la concurrence des marchés. C''est le mérite de ce Précis, d''aborder de façon claire et exhaustive l''ensemble des dispositions de droit public ayant une incidence sur le fonctionnement de l''économie.', 'droit publique economie publique', '#2E5E4E', 'livre', 816, '2024-11-12 16:41:23', NULL, NULL),
(788, 'Les grands arrêts de la jurisprudence administrative', '978-2-247-22336-7', 'Anonyme', 'Dalloz', 2023, 'Français', 'Ouvrage', '342.06 GRA', 'Bibliothèque principale — Droit administratif', 'Plus de cent arrêts constituant l''ossature du droit administratif, complétés par les apports les plus récents de la jurisprudence. L''indispensable en droit public ! La 24e édition des Grands arrêts de la jurisprudence administrative, comme ses devancières des fondateurs de l''ouvrage (Marceau Long, Prosper Weil et Guy Braibant) et de leurs continuateurs (Pierre Delvolvé, Bruno Genevois), poursuit la présentation de la jurisprudence qui constitue l''essentiel du droit administratif, et même du droit public. On y trouve les principaux arrêts qui constituent l''ossature de ce droit, sur les matières essentielles : notamment compétence de la juridiction administrative, contrôle que celle-ci exerce sur l''administration, organismes de droit public ou de droit privé qui participent à l''action administrative, actes administratifs unilatéraux, contrats administratifs, domaine public, travaux publics, responsabilité administrative, avec des ouvertures sur le droit constitutionnel, le droit de la concurrence, le droit de l''Union européenne, celui de la Convention européenne de sauvegarde des droits de l''Homme et des libertés fondamentales.

Index;', 'droit arret jurisprudence', '#5B3A7A', 'livre', 1250, '2024-11-12 16:52:08', NULL, NULL),
(789, 'Droit de l''énergie', '978-2-275-10217-7', 'Marie LAMOUREUX', 'LGDJ,Lestenso éditions', 2022, 'Français', 'Ouvrage', '333.79 LAM', 'Bibliothèque principale — Droit', 'Cet ouvrage vise à présenter de manière tout à la fois complète et synthétique le droit de l''énergie. Ouvrage unique en son genre, il expose de manière pédagogique les données essentielles de la matière. Enjeu économique et stratégique de premier ordre, le secteur de l''énergie soulève dans le même temps des enjeux écologiques et climatiques majeurs, qui expliquent l''importance de plus en plus visible du droit qui lui est dédié, et dont les objectifs - en particulier les exigences de la « transition énergétique » et de la « décarbonisation » - irriguent désormais de nombreuses branches du droit. Cet ouvrage permet de découvrir ou d''approfondir la connaissance d''une matière foisonnante, aussi complexe et technique que passionnante, au coeur des grands défis sociétaux contemporains. Le cadre juridique applicable au secteur de l''énergie est présenté dans ses aspects de droit interne et de droit de l''Union européenne, accompagné d''éclairages de droit international, en couvrant les domaines de l''électricité et du gaz, des énergies renouvelables, des énergies fossiles, de l''énergie nucléaire et des économies d''énergie. La première partie, grâce à une analyse de la matière dans son ensemble, vise à mettre en lumière ce qui en constitue la charpente, en présentant ses sources et acteurs, ses ressorts fondamentaux, ses objectifs et finalités, replacés dans un contexte évolutif. Elle offre les clés de compréhension de la matière et de la seconde partie, dédiée aux réglementations propres à chaque filière. Cet ouvrage s''adresse avant tout aux étudiants de niveaux master et doctorat, mais aussi aux praticiens et à tous ceux qui souhaitent découvrir le droit de l''énergie ou approfondir leurs connaissances en la matière. Il éclairera également ceux qui étudient ou travaillent dans des domaines connexes, comme le droit de l''environnement et le droit économique (privé et public) notamment.

Index', 'droit energie electricite', '#8A5A00', 'livre', 864, '2024-11-12 17:05:41', NULL, NULL),
(790, 'Droit de l''énergie', '978-2-247-13048-1', 'Pièrre SABLIERE', 'Dalloz', 2013, 'Français', 'Ouvrage', '333.79 SAB', 'Bibliothèque principale — Droit', 'Un ouvrage pratique analysant la totalité du droit de l''énergie Sous l''impulsion de l''Europe et de l''ouverture des marchés, le droit de l''énergie a plus changé ces dix dernières années que pendant un siècle précédemment. Il en résulte un ensemble considérable de textes, d''autant que le Code de l''énergie ne rend compte que très partiellement de cet ensemble, dispersé entre des textes non codifiés et une vingtaine d''autres codes. Il s''y ajoute le fait que la définition d''une politique énergétique et la mise en place des moyens pour la mettre en oeuvre y prend désormais une place essentielle. Le présent ouvrage présente et analyse la totalité du droit de l''énergie – à jour des textes les plus récents – et en explicite les modalités d''application. Sans faire abstraction ni du contexte historique ni des synthèses nécessaires, cet ouvrage se veut résolument pratique : grâce à un index thématique particulièrement détaillé et à de très nombreux renvois, il est possible de trouver rapidement réponse à une question " pointue ". Il intéressera donc tous ceux qui ont à intervenir dans ce secteur : pouvoirs publics, autorités de régulation, tribunaux, avocats et juristes d''entreprises, mais aussi opérateurs publics ou privés, producteurs, fournisseurs et clients, collectivités locales, économistes et ingénieurs. L''auteur, Pierre Sablière, a été longtemps responsable du service juridique d''EDF, puis conseiller juridique de cette entreprise, avant de devenir conseiller juridique à la Commission de régulation de l''énergie. Auteur en 1993 d''un commentaire de la loi de nationalisation de 1946, puis en 2003 d''un Droit de l''électricité, il a consacré à ce domaine de très nombreux articles et commentaires de jurisprudence.

Bibliogr.;index', 'droit gaz energie electricite', '#3D4F5C', 'livre', 2912, '2024-11-12 17:19:06', NULL, NULL),
(791, 'Les 100 premiers jours du président de la republique', '978-2-336-55757-1', 'Koffi Paul KOFFI', 'Editions L''Harmattan', 2025, 'Français', 'Ouvrage', '320 KOF', 'Bibliothèque principale — Sciences Politiques', 'Cet ouvrage nous permet de comprendre les décisions que doit prendre le président dans les trois mois de son élection.', 'politique gouvernement presidentiel', '#6B2D5C', 'livre', 192, '2025-09-03 11:01:45', NULL, NULL),
(792, 'OHADA : Traité et Actes Uniformes commentés et Annotés', '978-2-913556-70-6', 'Anonyme', 'Juriscope', 2025, 'Français', 'Codes', '346.11 OHA', 'Bibliothèque principale — Droit', 'Tab.', 'ohada justice convention', '#101B33', 'livre', 1844, '2026-03-24 13:07:40', NULL, NULL);
INSERT INTO _xl_copies (pmb_id, code_barre, notice, numero, date) VALUES
(22, '2753', 8, 1, '2015-07-31 13:17:44'),
(23, '2754', 9, 1, '2015-07-31 13:19:29'),
(24, '2755', 10, 1, '2015-07-31 13:22:43'),
(25, '2756', 11, 1, '2015-07-31 13:24:31'),
(13, '2757', 12, 1, '2015-07-28 13:51:00'),
(14, '2758', 13, 1, '2015-07-28 14:20:05'),
(15, '2759', 14, 1, '2015-07-31 11:19:09'),
(16, '2760', 15, 1, '2015-07-31 11:39:13'),
(17, '2761', 16, 1, '2015-07-31 11:50:43'),
(18, '2762', 17, 1, '2015-07-31 12:14:51'),
(19, '2763', 18, 1, '2015-07-31 12:31:27'),
(20, '2764', 19, 1, '2015-07-31 12:44:22'),
(21, '2765', 20, 1, '2015-07-31 13:04:07'),
(26, '2766', 21, 1, '2015-07-31 13:57:57'),
(27, '2767', 21, 2, '2015-07-31 14:02:20'),
(28, '2768', 22, 1, '2015-07-31 14:39:36'),
(29, '2769', 23, 1, '2015-08-18 09:29:50'),
(30, '2770', 24, 1, '2015-08-18 09:58:19'),
(31, '2771', 26, 1, '2015-10-16 13:32:58'),
(32, '2772', 27, 1, '2015-10-16 14:13:57'),
(33, '2773', 28, 1, '2015-10-16 14:59:40'),
(34, '2774', 29, 1, '2015-10-16 16:05:32'),
(35, '2775', 30, 1, '2015-10-16 16:35:45'),
(36, '2776', 31, 1, '2015-10-19 09:11:39'),
(37, '2777', 32, 1, '2015-10-19 09:44:27'),
(38, '2778', 33, 1, '2015-10-20 09:12:49'),
(39, '2779', 34, 1, '2015-10-20 09:33:33'),
(40, '2780', 35, 1, '2015-10-20 09:47:18'),
(41, '2781', 36, 1, '2015-10-20 10:06:40'),
(42, '2782', 37, 1, '2015-10-20 10:27:42'),
(43, '2783', 38, 1, '2015-10-20 10:41:24'),
(44, '2784', 39, 1, '2015-10-20 10:55:14'),
(45, '2785', 40, 1, '2015-10-20 11:24:31'),
(46, '2786', 41, 1, '2015-10-20 11:57:39'),
(47, '2787', 42, 1, '2015-10-20 12:24:45'),
(48, '2788', 43, 1, '2015-10-20 12:45:58'),
(49, '2789', 44, 1, '2015-10-27 12:32:31'),
(50, '2790', 45, 1, '2015-10-27 12:50:06'),
(51, '2791', 46, 1, '2015-11-02 10:57:07'),
(52, '2792', 47, 1, '2015-11-02 11:30:05'),
(53, '2793', 48, 1, '2015-11-02 11:44:23'),
(54, '2794', 66, 1, '2015-11-02 12:17:40'),
(55, '2795', 67, 1, '2015-11-02 12:45:55'),
(56, '2796', 68, 1, '2015-11-02 13:03:33'),
(57, '2797', 69, 1, '2015-11-03 09:24:59'),
(58, '2798', 70, 1, '2015-11-03 10:00:13'),
(59, '2799', 71, 1, '2015-11-03 10:25:38'),
(60, '2800', 72, 1, '2015-11-03 10:48:51'),
(61, '2801', 73, 1, '2015-11-03 11:11:25'),
(62, '2802', 74, 1, '2015-11-03 12:41:33'),
(63, '2803', 75, 1, '2015-11-03 12:58:34'),
(64, '2804', 76, 1, '2015-11-03 13:11:02'),
(65, '2805', 77, 1, '2015-11-03 14:34:36'),
(66, '2806', 78, 1, '2015-11-03 14:53:19'),
(67, '2807', 79, 1, '2015-11-04 12:22:27'),
(68, '2808', 79, 2, '2015-11-04 12:23:08'),
(69, '2809', 80, 1, '2015-11-04 13:13:36'),
(70, '2810', 80, 2, '2015-11-04 13:14:04'),
(71, '2811', 81, 1, '2015-11-04 14:14:14'),
(72, '2812', 82, 1, '2015-11-04 14:51:18'),
(73, '2813', 83, 1, '2015-11-05 09:59:17'),
(74, '2814', 84, 1, '2015-11-05 10:25:01'),
(75, '2815', 85, 1, '2015-11-05 12:16:09'),
(76, '2816', 86, 1, '2015-11-05 12:53:00'),
(77, '2817', 87, 1, '2015-11-05 13:57:32'),
(78, '2818', 88, 1, '2015-11-05 14:27:10'),
(79, '2819', 89, 1, '2015-11-05 14:48:04'),
(80, '2820', 90, 1, '2015-11-05 15:16:58'),
(81, '2821', 91, 1, '2015-11-05 16:14:04'),
(82, '2822', 92, 1, '2015-11-05 16:28:27'),
(83, '2823', 93, 1, '2015-11-05 16:51:27'),
(84, '2824', 94, 1, '2015-11-07 09:42:07'),
(85, '2825', 99, 1, '2015-11-07 12:59:53'),
(86, '2826', 100, 1, '2015-11-07 13:41:31'),
(87, '2827', 101, 1, '2015-11-07 13:58:23'),
(88, '2828', 102, 1, '2015-11-09 09:37:18'),
(89, '2829', 103, 1, '2015-11-09 11:02:30'),
(90, '2830', 104, 1, '2015-11-09 12:19:34'),
(91, '2831', 105, 1, '2015-11-09 12:49:49'),
(92, '2832', 106, 1, '2015-11-09 15:02:18'),
(93, '2833', 107, 1, '2015-11-09 15:38:44'),
(94, '2834', 108, 1, '2015-11-09 16:20:52'),
(95, '2835', 109, 1, '2015-11-09 16:36:01'),
(96, '2836', 110, 1, '2015-11-10 12:54:40'),
(97, '2837', 111, 1, '2015-11-10 13:31:27'),
(98, '2838', 112, 1, '2015-11-10 14:28:05'),
(99, '2839', 113, 1, '2015-11-10 15:14:53'),
(100, '2840', 114, 1, '2015-11-10 15:47:39'),
(102, '2841', 115, 1, '2015-11-11 11:51:15'),
(103, '2842', 117, 1, '2015-11-11 12:41:06'),
(104, '2843', 118, 1, '2015-11-11 13:15:44'),
(105, '2844', 119, 1, '2015-11-11 13:49:04'),
(106, '2845', 120, 1, '2015-11-11 14:19:02'),
(107, '2846', 121, 1, '2015-11-11 15:19:36'),
(108, '2847', 122, 1, '2015-11-11 15:43:16'),
(109, '2848', 123, 1, '2015-11-11 16:00:39'),
(110, '2849', 124, 1, '2015-11-13 09:21:56'),
(111, '2850', 125, 1, '2015-11-13 09:45:50'),
(112, '2851', 126, 1, '2015-11-13 10:23:29'),
(113, '2852', 127, 1, '2015-11-13 10:48:03');
INSERT INTO _xl_copies (pmb_id, code_barre, notice, numero, date) VALUES
(114, '2853', 128, 1, '2015-11-13 11:05:52'),
(115, '2854', 129, 1, '2015-11-13 12:38:32'),
(116, '2855', 130, 1, '2015-11-13 13:10:13'),
(117, '2856', 131, 1, '2015-11-13 14:20:02'),
(118, '2857', 132, 1, '2015-11-13 14:48:31'),
(119, '2858', 133, 1, '2015-11-13 15:59:22'),
(120, '2859', 134, 1, '2015-11-13 16:17:21'),
(121, '2860', 135, 1, '2015-11-16 16:03:35'),
(122, '2861', 136, 1, '2015-11-16 16:29:00'),
(123, '2862', 137, 1, '2015-11-16 16:47:49'),
(124, '2863', 138, 1, '2015-11-16 17:03:09'),
(125, '2864', 139, 1, '2015-11-16 17:21:14'),
(126, '2865', 140, 1, '2015-11-16 17:40:47'),
(127, '2866', 141, 1, '2015-11-16 18:05:55'),
(128, '2867', 142, 1, '2015-11-17 11:12:47'),
(129, '2868', 143, 1, '2015-11-17 11:38:34'),
(130, '2869', 144, 1, '2015-11-17 13:07:17'),
(131, '2870', 145, 1, '2015-11-17 13:38:55'),
(132, '2871', 146, 1, '2015-12-21 09:19:19'),
(133, '2872', 147, 1, '2015-12-21 09:33:27'),
(134, '2873', 148, 1, '2015-12-21 10:12:10'),
(135, '2874', 149, 1, '2015-12-21 10:32:21'),
(136, '2875', 150, 1, '2015-12-28 09:46:22'),
(137, '2876', 151, 1, '2015-12-28 10:14:11'),
(138, '2877', 152, 1, '2015-12-28 10:24:18'),
(139, '2878', 153, 1, '2016-01-25 08:44:54'),
(140, '2879', 155, 1, '2016-01-25 10:01:16'),
(141, '2880', 157, 1, '2016-01-25 10:28:13'),
(142, '2881', 158, 1, '2016-01-25 10:46:11'),
(143, '2882', 159, 1, '2016-01-25 11:02:31'),
(144, '2883', 160, 1, '2016-03-02 12:54:26'),
(145, '2884', 161, 1, '2016-03-02 13:53:39'),
(146, '2885', 162, 1, '2016-03-02 14:08:39'),
(147, '2886', 163, 1, '2016-03-02 14:25:18'),
(148, '2887', 164, 1, '2016-04-06 15:54:35'),
(149, '2888', 164, 2, '2016-04-06 15:55:24'),
(150, '2889', 165, 1, '2016-04-06 16:40:46'),
(151, '2890', 166, 1, '2016-04-06 17:36:59'),
(152, '2891', 167, 1, '2016-04-06 18:17:24'),
(153, '2892', 168, 1, '2016-04-07 10:03:49'),
(154, '2893', 169, 1, '2016-04-07 10:42:11'),
(155, '2894', 170, 1, '2016-04-07 11:03:58'),
(156, '2895', 171, 1, '2016-04-07 11:16:01'),
(157, '2896', 172, 1, '2016-04-15 11:53:49'),
(158, '2897', 173, 1, '2016-04-15 12:04:36'),
(159, '2898', 174, 1, '2016-04-15 12:31:02'),
(160, '2899', 175, 1, '2016-04-15 13:01:58'),
(161, '2900', 176, 1, '2016-04-15 13:15:10'),
(162, '2901', 177, 1, '2016-04-15 15:12:31'),
(163, '2902', 178, 1, '2016-04-16 09:21:14'),
(164, '2903', 179, 1, '2016-04-16 09:47:48'),
(165, '2904', 180, 1, '2016-04-16 11:31:00'),
(166, '2905', 181, 1, '2016-04-16 12:07:07'),
(167, '2906', 182, 1, '2016-04-16 12:22:57'),
(168, '2907', 183, 1, '2016-04-16 12:45:12'),
(169, '2908', 184, 1, '2016-05-23 09:06:02'),
(170, '2909', 185, 1, '2016-05-23 09:45:22'),
(171, '2910', 186, 1, '2016-05-23 10:10:42'),
(172, '2911', 187, 1, '2016-05-23 10:37:59'),
(173, '2912', 188, 1, '2016-05-23 10:55:37'),
(174, '2913', 189, 1, '2016-05-23 11:09:07'),
(175, '2914', 190, 1, '2016-05-23 11:23:57'),
(176, '2915', 191, 1, '2016-05-23 12:07:15'),
(177, '2916', 192, 1, '2016-05-23 12:13:53'),
(178, '2917', 193, 1, '2016-05-23 12:22:51'),
(179, '2918', 194, 1, '2016-05-23 12:29:40'),
(180, '2919', 195, 1, '2016-05-23 12:42:12'),
(181, '2920', 196, 1, '2016-06-07 10:29:54'),
(182, '2921', 196, 2, '2016-06-07 10:30:30'),
(183, '2922', 198, 1, '2016-06-21 10:11:58'),
(184, '2923', 199, 1, '2016-06-21 10:43:17'),
(185, '2924', 200, 1, '2016-06-21 11:27:56'),
(186, '2925', 201, 1, '2016-06-21 11:47:37'),
(187, '2926', 202, 1, '2016-07-01 09:49:40'),
(188, '2927', 203, 1, '2016-07-01 10:43:45'),
(189, '2928', 204, 1, '2016-07-01 11:10:37'),
(193, '2929', 205, 1, '2016-07-01 12:04:38'),
(192, '2930', 206, 1, '2016-07-01 12:02:08'),
(194, '2931', 207, 1, '2016-07-01 12:16:19'),
(195, '2932', 208, 1, '2016-07-01 12:26:31'),
(196, '2933', 209, 1, '2016-08-11 10:03:48'),
(197, '2934', 210, 1, '2016-08-11 11:17:28'),
(198, '2935', 211, 1, '2016-08-11 11:46:25'),
(199, '2936', 212, 1, '2016-08-11 12:36:14'),
(200, '2937', 213, 1, '2016-08-11 12:59:34'),
(201, '2938', 214, 1, '2016-08-12 09:00:11'),
(202, '2939', 215, 1, '2016-08-12 09:20:30'),
(203, '2940', 216, 1, '2016-08-12 09:40:01'),
(204, '2941', 217, 1, '2016-08-12 10:30:24'),
(205, '2942', 218, 1, '2016-08-12 10:44:44'),
(206, '2943', 219, 1, '2016-08-12 11:50:46'),
(207, '2944', 220, 1, '2016-09-30 08:48:38'),
(208, '2945', 221, 1, '2016-09-30 09:10:40'),
(209, '2946', 222, 1, '2016-09-30 10:29:21'),
(210, '2947', 223, 1, '2016-09-30 10:44:11'),
(211, '2948', 224, 1, '2016-09-30 11:00:57'),
(212, '2949', 225, 1, '2016-10-17 08:55:47'),
(213, '2950', 225, 2, '2016-10-17 08:56:19'),
(214, '2951', 226, 1, '2016-11-05 11:12:19'),
(215, '2952', 227, 1, '2016-12-20 10:24:54');
INSERT INTO _xl_copies (pmb_id, code_barre, notice, numero, date) VALUES
(216, '2953', 228, 1, '2016-12-20 10:40:28'),
(217, '2954', 229, 1, '2016-12-20 10:59:31'),
(218, '2955', 230, 1, '2016-12-20 11:31:01'),
(219, '2956', 231, 1, '2016-12-20 11:51:18'),
(220, '2957', 232, 1, '2016-12-20 12:07:05'),
(221, '2958', 233, 1, '2016-12-20 12:54:19'),
(222, '2959', 234, 1, '2017-01-11 13:29:10'),
(223, '2960', 235, 1, '2017-03-28 09:23:26'),
(224, '2961', 236, 1, '2017-03-28 09:52:12'),
(225, '2962', 237, 1, '2017-03-28 10:10:00'),
(226, '2963', 238, 1, '2017-03-28 10:27:14'),
(227, '2964', 239, 1, '2017-03-28 10:50:09'),
(228, '2965', 240, 1, '2017-03-28 11:01:22'),
(229, '2966', 241, 1, '2017-03-29 10:09:11'),
(230, '2967', 242, 1, '2017-03-29 10:24:44'),
(231, '2968', 243, 1, '2017-03-29 10:39:19'),
(232, '2969', 244, 1, '2017-03-29 17:46:14'),
(233, '2970', 245, 1, '2017-03-29 18:00:01'),
(234, '2971', 246, 1, '2017-03-29 18:39:59'),
(235, '2972', 247, 1, '2017-03-30 08:46:00'),
(236, '2973', 248, 1, '2017-03-30 08:59:52'),
(237, '2974', 249, 1, '2017-03-31 11:43:57'),
(238, '2975', 250, 1, '2017-03-31 12:33:36'),
(239, '2976', 251, 1, '2017-03-31 12:59:16'),
(240, '2977', 252, 1, '2017-03-31 13:23:38'),
(241, '2978', 253, 1, '2017-03-31 13:48:34'),
(242, '2979', 254, 1, '2017-03-31 14:04:46'),
(243, '2980', 255, 1, '2017-03-31 14:22:13'),
(244, '2981', 256, 1, '2017-03-31 14:34:58'),
(245, '2982', 257, 1, '2017-03-31 14:52:00'),
(246, '2983', 258, 1, '2017-03-31 17:11:23'),
(247, '2984', 259, 1, '2017-03-31 18:18:07'),
(248, '2985', 260, 1, '2017-03-31 18:40:50'),
(249, '2986', 261, 1, '2017-04-11 09:51:02'),
(250, '2987', 262, 1, '2017-04-25 16:03:01'),
(251, '2988', 263, 1, '2017-06-02 10:44:45'),
(252, '2989', 264, 1, '2017-06-02 11:00:35'),
(253, '2990', 265, 1, '2017-06-02 11:17:32'),
(254, '2991', 266, 1, '2017-06-02 11:41:19'),
(255, '2992', 267, 1, '2017-06-02 11:52:23'),
(256, '2993', 268, 1, '2017-06-02 12:05:28'),
(257, '2994', 269, 1, '2017-06-02 12:37:10'),
(258, '2995', 270, 1, '2017-06-02 12:44:53'),
(259, '2996', 271, 1, '2017-06-02 13:08:23'),
(260, '2997', 272, 1, '2017-06-16 11:56:08'),
(261, '2998', 273, 1, '2017-06-16 12:35:16'),
(262, '2999', 274, 1, '2017-06-16 13:09:10'),
(263, '3000', 275, 1, '2017-06-16 13:33:02'),
(264, '3001', 276, 1, '2017-06-16 13:49:21'),
(265, '3002', 277, 1, '2017-06-23 11:03:01'),
(266, '3003', 278, 1, '2017-06-23 11:15:31'),
(267, '3004', 279, 1, '2017-06-23 11:42:31'),
(268, '3005', 280, 1, '2017-06-23 11:50:43'),
(269, '3006', 281, 1, '2017-06-23 12:00:58'),
(270, '3007', 282, 1, '2017-08-10 12:17:30'),
(271, '3008', 283, 1, '2017-08-11 09:32:53'),
(272, '3009', 284, 1, '2017-08-11 09:48:40'),
(273, '3010', 285, 1, '2017-08-11 10:05:40'),
(274, '3011', 286, 1, '2017-08-16 11:44:04'),
(275, '3012', 287, 1, '2017-09-30 09:26:17'),
(276, '3013', 288, 1, '2017-09-30 09:37:01'),
(277, '3014', 289, 1, '2017-09-30 09:50:03'),
(278, '3015', 290, 1, '2017-09-30 10:04:41'),
(279, '3016', 291, 1, '2017-09-30 10:17:24'),
(280, '3017', 292, 1, '2017-09-30 10:28:17'),
(281, '3018', 293, 1, '2017-09-30 11:04:51'),
(282, '3019', 294, 1, '2017-09-30 11:14:30'),
(283, '3020', 295, 1, '2017-10-13 11:15:57'),
(284, '3021', 296, 1, '2017-10-26 11:27:21'),
(285, '3022', 297, 1, '2017-10-26 11:50:48'),
(286, '3023', 298, 1, '2018-01-11 09:06:54'),
(287, '3024', 299, 1, '2018-01-11 09:39:28'),
(288, '3025', 300, 1, '2018-01-11 09:55:19'),
(289, '3026', 301, 1, '2018-01-11 10:33:21'),
(290, '3027', 302, 1, '2018-01-11 11:16:33'),
(291, '3028', 303, 1, '2018-01-11 11:36:12'),
(292, '3029', 304, 1, '2018-01-11 12:22:07'),
(293, '3030', 305, 1, '2018-01-15 09:21:49'),
(294, '3031', 306, 1, '2018-01-15 09:48:28'),
(295, '3032', 307, 1, '2018-01-15 10:08:20'),
(296, '3033', 308, 1, '2018-01-15 10:41:18'),
(297, '3034', 309, 1, '2018-01-15 11:27:11'),
(298, '3035', 310, 1, '2018-01-15 11:52:14'),
(299, '3036', 311, 1, '2018-01-15 12:57:31'),
(300, '3037', 312, 1, '2018-01-15 13:57:42'),
(301, '3038', 313, 1, '2018-01-15 14:10:24'),
(302, '3039', 314, 1, '2018-01-16 11:05:46'),
(303, '3040', 315, 1, '2018-01-16 11:37:22'),
(304, '3041', 316, 1, '2018-01-16 11:56:04'),
(305, '3042', 317, 1, '2018-01-16 12:38:13'),
(306, '3043', 318, 1, '2018-01-17 13:39:15'),
(307, '3044', 319, 1, '2018-01-17 14:03:32'),
(308, '3045', 320, 1, '2018-01-17 15:22:33'),
(309, '3046', 321, 1, '2018-01-17 15:45:24'),
(312, '3047', 325, 1, '2018-01-17 17:14:24'),
(313, '3048', 326, 1, '2018-01-17 17:25:17'),
(314, '3049', 327, 1, '2018-01-17 17:31:22'),
(315, '3050', 328, 1, '2018-01-22 08:41:34'),
(316, '3051', 329, 1, '2018-01-22 09:00:07'),
(317, '3052', 330, 1, '2018-01-22 09:10:17');
INSERT INTO _xl_copies (pmb_id, code_barre, notice, numero, date) VALUES
(318, '3053', 331, 1, '2018-01-22 09:18:34'),
(319, '3054', 332, 1, '2018-01-22 09:24:32'),
(320, '3055', 333, 1, '2018-01-22 09:33:09'),
(321, '3056', 334, 1, '2018-01-22 09:38:52'),
(322, '3057', 335, 1, '2018-01-22 09:50:19'),
(323, '3058', 336, 1, '2018-01-22 10:00:33'),
(324, '3059', 337, 1, '2018-01-22 10:06:39'),
(325, '3060', 338, 1, '2018-01-22 10:11:19'),
(326, '3061', 339, 1, '2018-01-22 10:13:49'),
(327, '3062', 340, 1, '2018-01-22 10:20:03'),
(328, '3063', 341, 1, '2018-01-22 10:25:54'),
(329, '3064', 342, 1, '2018-01-22 10:30:17'),
(330, '3065', 343, 1, '2018-01-22 10:36:06'),
(331, '3066', 344, 1, '2018-01-22 10:39:49'),
(332, '3067', 345, 1, '2018-01-22 10:44:24'),
(333, '3068', 346, 1, '2018-01-22 10:48:10'),
(334, '3069', 347, 1, '2018-03-07 12:19:04'),
(335, '3070', 348, 1, '2018-03-07 12:39:36'),
(336, '3071', 349, 1, '2018-03-07 12:58:23'),
(337, '3072', 350, 1, '2018-03-07 13:14:16'),
(338, '3073', 351, 1, '2018-03-07 13:20:25'),
(339, '3074', 352, 1, '2018-03-26 08:59:14'),
(340, '3075', 353, 1, '2018-03-26 09:13:17'),
(341, '3076', 354, 1, '2018-03-26 09:24:13'),
(342, '3077', 355, 1, '2018-03-26 09:48:00'),
(343, '3078', 356, 1, '2018-03-26 09:59:15'),
(344, '3079', 357, 1, '2018-03-26 10:14:30'),
(345, '3080', 358, 1, '2018-03-26 10:30:33'),
(346, '3081', 359, 1, '2018-03-26 10:45:49'),
(347, '3082', 360, 1, '2018-03-26 10:55:09'),
(348, '3083', 361, 1, '2018-03-26 11:46:44'),
(349, '3084', 362, 1, '2018-03-26 12:01:09'),
(350, '3085', 363, 1, '2018-03-26 12:18:55'),
(351, '3086', 364, 1, '2018-03-27 09:06:53'),
(352, '3087', 365, 1, '2018-03-27 09:21:30'),
(353, '3088', 366, 1, '2018-03-27 09:53:02'),
(354, '3089', 367, 1, '2018-03-27 10:03:16'),
(355, '3090', 368, 1, '2018-03-27 10:13:25'),
(356, '3091', 369, 1, '2018-03-27 10:20:53'),
(357, '3092', 370, 1, '2018-03-28 09:03:24'),
(358, '3093', 371, 1, '2018-03-28 09:16:14'),
(359, '3094', 372, 1, '2018-03-28 09:36:11'),
(360, '3095', 373, 1, '2018-03-28 09:50:04'),
(361, '3096', 374, 1, '2018-03-28 10:06:36'),
(362, '3097', 375, 1, '2018-03-28 10:19:31'),
(363, '3098', 376, 1, '2018-03-28 10:25:58'),
(364, '3099', 377, 1, '2018-03-28 10:29:55'),
(365, '3100', 378, 1, '2018-03-28 10:36:34'),
(366, '3101', 379, 1, '2018-04-03 08:56:55'),
(367, '3102', 380, 1, '2018-04-03 09:21:18'),
(368, '3103', 381, 1, '2018-04-03 09:44:28'),
(369, '3104', 382, 1, '2018-07-23 17:03:24'),
(370, '3105', 383, 1, '2018-07-23 17:24:55'),
(371, '3106', 384, 1, '2018-07-26 11:10:31'),
(372, '1', 385, 1, '2018-12-21 10:01:29'),
(373, '3107', 386, 1, '2018-12-21 10:40:48'),
(374, '3108', 387, 1, '2018-12-21 10:59:29'),
(375, '3109', 388, 1, '2018-12-21 11:18:36'),
(376, '3110', 390, 1, '2018-12-21 11:31:44'),
(377, '3111', 391, 1, '2019-01-08 13:54:08'),
(378, '3112', 392, 1, '2019-01-08 14:25:54'),
(379, '3113', 393, 1, '2019-01-08 14:38:25'),
(380, '3114', 394, 1, '2019-01-08 14:46:35'),
(381, '3115', 395, 1, '2019-01-08 14:56:51'),
(382, '3116', 396, 1, '2019-01-08 15:06:09'),
(383, '3117', 397, 1, '2019-01-08 15:19:12'),
(384, '3118', 398, 1, '2019-01-08 15:35:58'),
(385, '3119', 399, 1, '2019-01-08 15:46:50'),
(386, '3120', 400, 1, '2019-01-08 15:59:37'),
(387, '3121', 401, 1, '2019-01-08 16:14:21'),
(388, '3122', 402, 1, '2019-01-08 17:21:01'),
(389, '3123', 403, 1, '2019-01-09 07:50:27'),
(390, '3124', 404, 1, '2019-01-10 09:58:57'),
(391, '3125', 405, 1, '2019-01-10 10:40:46'),
(392, '3126', 406, 1, '2019-01-10 11:39:21'),
(393, '3127', 407, 1, '2019-01-10 11:59:47'),
(394, '3128', 408, 1, '2019-01-10 12:26:24'),
(395, '3129', 409, 1, '2019-01-10 13:48:02'),
(396, '3130', 410, 1, '2019-01-10 15:12:16'),
(397, '3131', 411, 1, '2019-01-10 15:28:26'),
(398, '3132', 412, 1, '2019-01-11 07:50:19'),
(399, '3133', 415, 1, '2019-01-11 08:19:29'),
(400, '3134', 416, 1, '2019-01-11 08:40:24'),
(401, '3135', 417, 1, '2019-01-11 09:11:00'),
(402, '3136', 418, 1, '2019-01-11 09:34:16'),
(403, '3137', 419, 1, '2019-01-11 10:25:13'),
(404, '3138', 420, 1, '2019-01-11 10:48:15'),
(405, '3139', 422, 1, '2019-01-14 10:01:00'),
(406, '3140', 423, 1, '2019-01-14 10:15:08'),
(407, '3141', 424, 1, '2019-01-14 10:53:02'),
(408, '3142', 425, 1, '2019-01-14 11:13:42'),
(409, '3143', 426, 1, '2019-01-14 11:55:37'),
(410, '3144', 427, 1, '2019-01-14 12:28:44'),
(411, '3145', 428, 1, '2019-01-14 13:16:00'),
(412, '3146', 429, 1, '2019-01-14 16:02:23'),
(413, '3147', 430, 1, '2019-01-14 16:48:11'),
(414, '3148', 431, 1, '2019-01-16 09:47:50'),
(415, '3149', 432, 1, '2019-01-16 11:08:04'),
(416, '3150', 433, 1, '2019-01-17 08:15:37'),
(417, '3151', 434, 1, '2019-01-17 08:37:02');
INSERT INTO _xl_copies (pmb_id, code_barre, notice, numero, date) VALUES
(418, '3152', 435, 1, '2019-01-17 09:38:52'),
(419, '3153', 437, 1, '2019-01-17 10:01:49'),
(420, '3154', 438, 1, '2019-01-17 11:23:44'),
(421, '3155', 439, 1, '2019-01-17 11:37:32'),
(422, '3156', 440, 1, '2019-01-17 12:08:35'),
(423, '3157', 441, 1, '2019-01-17 14:00:51'),
(424, '3158', 442, 1, '2019-01-17 15:03:57'),
(425, '3159', 443, 1, '2019-01-18 08:09:50'),
(426, '3160', 444, 1, '2019-01-18 08:50:08'),
(427, '3161', 445, 1, '2019-01-18 09:37:27'),
(428, '3162', 446, 1, '2019-01-18 09:49:31'),
(429, '3163', 447, 1, '2019-01-18 10:17:16'),
(430, '3164', 448, 1, '2019-01-18 10:31:07'),
(431, '3165', 449, 1, '2019-01-18 11:11:59'),
(432, '3166', 451, 1, '2019-01-28 10:24:11'),
(433, '3167', 452, 1, '2019-01-28 11:10:35'),
(434, '3168', 453, 1, '2019-01-28 13:45:02'),
(435, '3169', 454, 1, '2019-01-29 13:00:58'),
(436, '3170', 455, 1, '2019-01-29 13:14:21'),
(437, '3171', 456, 1, '2019-01-30 10:27:06'),
(438, '3172', 457, 1, '2019-02-01 09:28:26'),
(439, '3173', 458, 1, '2019-02-01 10:24:44'),
(440, '3174', 459, 1, '2019-02-01 10:55:54'),
(441, '3175', 460, 1, '2019-02-01 11:50:02'),
(442, '3176', 461, 1, '2019-02-04 08:16:02'),
(443, '3177', 462, 1, '2019-02-04 09:02:20'),
(444, '3178', 463, 1, '2019-02-04 09:31:16'),
(445, '3179', 464, 1, '2019-02-04 10:03:59'),
(446, '3180', 465, 1, '2019-02-04 11:00:53'),
(447, '3181', 466, 1, '2019-02-04 11:41:27'),
(448, '3182', 467, 1, '2019-02-04 16:35:01'),
(449, '3183', 468, 1, '2019-02-07 13:51:18'),
(450, '3184', 469, 1, '2019-02-08 10:49:19'),
(451, '3185', 470, 1, '2019-02-08 11:23:44'),
(452, '3186', 471, 1, '2019-02-08 12:10:26'),
(453, '3187', 472, 1, '2019-02-08 13:33:38'),
(454, '3188', 473, 1, '2019-02-11 09:22:25'),
(455, '3189', 474, 1, '2019-02-11 09:40:45'),
(456, '3190', 475, 1, '2019-02-11 10:15:18'),
(457, '3191', 476, 1, '2019-02-12 10:30:45'),
(458, '3192', 477, 1, '2019-02-12 12:38:43'),
(459, '3193', 478, 1, '2019-02-18 12:08:20'),
(460, '3194', 479, 1, '2019-02-18 14:41:08'),
(461, '3195', 480, 1, '2019-02-18 15:10:19'),
(462, '3196', 481, 1, '2019-02-18 15:29:03'),
(463, '3197', 482, 1, '2019-02-18 15:58:44'),
(464, '3198', 483, 1, '2019-02-19 08:51:28'),
(465, '3199', 484, 1, '2019-02-19 09:11:20'),
(466, '3200', 485, 1, '2019-02-19 09:43:50'),
(467, '3201', 486, 1, '2019-02-19 10:03:59'),
(468, '3202', 487, 1, '2019-02-19 10:26:06'),
(469, '3203', 488, 1, '2019-02-19 10:51:12'),
(470, '3204', 489, 1, '2019-02-20 08:42:15'),
(471, '3205', 490, 1, '2019-02-20 09:11:04'),
(472, '3206', 491, 1, '2019-02-20 09:28:03'),
(473, '3207', 492, 1, '2019-02-20 10:09:00'),
(474, '3208', 493, 1, '2019-02-20 11:59:06'),
(475, '3209', 494, 1, '2019-02-21 08:25:38'),
(476, '3210', 495, 1, '2019-02-21 09:07:48'),
(477, '3211', 496, 1, '2019-02-21 09:40:28'),
(478, '3212', 497, 1, '2019-02-21 09:55:34'),
(479, '3213', 498, 1, '2019-02-21 10:50:56'),
(480, '3214', 499, 1, '2019-02-22 08:05:13'),
(481, '3215', 500, 1, '2019-02-22 08:35:27'),
(482, '3216', 501, 1, '2019-02-22 08:50:55'),
(483, '3217', 502, 1, '2019-02-22 09:17:51'),
(484, '3218', 504, 1, '2019-02-22 10:11:09'),
(485, '3219', 505, 1, '2019-02-22 10:21:14'),
(486, '3220', 506, 1, '2019-02-22 10:34:34'),
(487, '3221', 507, 1, '2019-02-25 09:34:19'),
(488, '3222', 510, 1, '2019-04-15 16:00:08'),
(489, '3223', 511, 1, '2019-04-15 16:45:36'),
(490, '3224', 513, 1, '2019-04-17 11:07:35'),
(491, '3225', 514, 1, '2019-04-17 11:35:22'),
(492, '3226', 515, 1, '2019-04-17 12:29:29'),
(493, '3227', 516, 1, '2019-04-18 08:20:32'),
(494, '3229', 517, 1, '2019-10-01 11:00:01'),
(495, '4', 517, 2, '2019-10-01 11:01:22'),
(496, '3230', 518, 1, '2019-10-01 12:40:04'),
(497, '3231', 519, 1, '2019-10-02 11:08:36'),
(498, '3228', 520, 1, '2019-11-06 08:24:22'),
(499, '3232', 521, 1, '2019-11-06 09:08:45'),
(500, '3233', 522, 1, '2019-11-06 10:28:29'),
(501, '3234', 524, 1, '2019-11-06 11:38:44'),
(502, '3235', 525, 1, '2019-11-07 08:02:01'),
(503, '3236', 526, 1, '2019-11-07 08:27:32'),
(504, '3237', 528, 1, '2019-11-07 08:45:08'),
(505, '3238', 529, 1, '2019-11-07 09:10:44'),
(506, '3239', 530, 1, '2019-11-07 09:26:34'),
(507, '3240', 531, 1, '2019-11-07 09:44:19'),
(508, '3241', 532, 1, '2019-11-12 09:02:32'),
(509, '3242', 533, 1, '2019-11-12 09:49:04'),
(510, '3243', 534, 1, '2019-11-12 10:54:19'),
(511, '3244', 535, 1, '2019-11-12 11:46:10'),
(512, '3245', 536, 1, '2019-11-13 08:39:17'),
(513, '3246', 537, 1, '2019-11-13 09:01:47'),
(514, '3247', 538, 1, '2019-11-13 09:27:49'),
(515, '3248', 539, 1, '2019-11-13 10:24:59'),
(516, '3249', 540, 1, '2019-11-13 12:12:02'),
(517, '3250', 541, 1, '2019-11-13 14:47:46');
INSERT INTO _xl_copies (pmb_id, code_barre, notice, numero, date) VALUES
(518, '3251', 542, 1, '2019-11-13 15:01:39'),
(521, '3254', 547, 1, '2020-11-25 09:48:05'),
(522, '3257', 548, 1, '2020-11-25 10:57:35'),
(523, '3256', 549, 1, '2020-11-25 12:14:14'),
(524, '3258', 550, 1, '2020-11-25 13:39:09'),
(525, '3259', 551, 1, '2020-11-25 16:09:49'),
(526, '3260', 552, 1, '2020-11-26 09:51:16'),
(527, '3261', 553, 1, '2020-11-26 11:25:17'),
(528, '3262', 555, 1, '2020-11-26 11:57:58'),
(529, '3255', 556, 1, '2020-11-26 12:52:39'),
(530, '3263', 557, 1, '2020-11-26 13:24:31'),
(531, '3264', 558, 1, '2020-11-26 13:45:35'),
(532, '3265', 559, 1, '2020-12-10 08:51:28'),
(533, '3266', 560, 1, '2020-12-22 09:14:20'),
(534, '3267', 561, 1, '2021-01-20 09:59:53'),
(535, '3268', 562, 1, '2021-01-20 10:34:37'),
(536, '3269', 563, 1, '2021-01-20 11:51:42'),
(537, '3270', 564, 1, '2021-01-21 09:04:59'),
(538, '3271', 565, 1, '2021-01-21 09:27:53'),
(539, '3272', 566, 1, '2021-01-21 11:13:45'),
(540, '3273', 567, 1, '2021-01-21 11:44:34'),
(541, '3274', 568, 1, '2021-01-21 12:54:04'),
(542, '3275', 569, 1, '2021-01-21 13:35:40'),
(543, '3276', 570, 1, '2021-01-21 15:31:58'),
(544, '3277', 571, 1, '2021-01-21 15:51:24'),
(545, '3278', 572, 1, '2021-01-21 16:17:56'),
(546, '3279', 576, 1, '2021-01-21 16:41:09'),
(547, '3280', 577, 1, '2021-01-27 11:14:46'),
(548, '3281', 578, 1, '2021-01-27 11:40:12'),
(549, '3282', 579, 1, '2021-01-27 13:09:31'),
(550, '3283', 580, 1, '2021-01-27 15:35:28'),
(551, '3284', 581, 1, '2021-01-27 16:19:04'),
(552, '3285', 582, 1, '2021-01-29 09:19:31'),
(553, '3286', 583, 1, '2021-01-29 10:22:25'),
(554, '3287', 584, 1, '2021-01-29 11:41:57'),
(555, '3288', 585, 1, '2021-01-29 13:19:53'),
(556, '3289', 586, 1, '2021-02-01 09:43:36'),
(557, '3290', 588, 1, '2021-02-01 14:47:42'),
(558, '3291', 589, 1, '2021-02-02 10:02:01'),
(559, '3292', 590, 1, '2021-02-02 11:15:18'),
(560, '3293', 591, 1, '2021-02-02 11:41:25'),
(561, '3294', 592, 1, '2021-02-02 12:16:25'),
(562, '3295', 593, 1, '2021-02-03 09:04:11'),
(563, '3296', 595, 1, '2021-02-03 09:29:01'),
(564, '3297', 596, 1, '2021-02-03 09:51:11'),
(565, '3298', 597, 1, '2021-02-03 10:11:40'),
(566, '3299', 598, 1, '2021-02-03 10:26:43'),
(567, '3300', 599, 1, '2021-02-03 10:44:33'),
(568, '3301', 601, 1, '2021-02-03 11:01:59'),
(569, '3302', 602, 1, '2021-02-03 11:35:56'),
(570, '3303', 603, 1, '2021-02-03 12:19:34'),
(571, '3304', 604, 1, '2021-02-03 12:40:38'),
(572, '3305', 605, 1, '2021-02-03 14:23:55'),
(573, '3306', 606, 1, '2021-02-24 10:22:03'),
(574, '3307', 607, 1, '2021-03-30 15:34:01'),
(575, '3308', 608, 1, '2021-03-30 16:11:44'),
(576, '3309', 609, 1, '2021-04-12 10:14:00'),
(577, '3310', 610, 1, '2021-04-12 11:01:56'),
(578, '3311', 611, 1, '2021-04-12 16:13:18'),
(579, '3312', 612, 1, '2021-04-13 10:25:04'),
(580, '3313', 613, 1, '2021-04-13 11:12:49'),
(581, '3314', 614, 1, '2021-05-03 10:49:13'),
(582, '3315', 616, 1, '2021-05-06 08:49:02'),
(584, '2605', 618, 1, '2021-05-11 10:40:50'),
(587, '3320', 622, 1, '2021-08-02 09:10:53'),
(588, '3321', 623, 1, '2021-08-02 09:29:27'),
(589, '3322', 624, 1, '2021-08-02 09:50:01'),
(590, '3323', 625, 1, '2021-08-02 10:17:30'),
(591, '3324', 626, 1, '2021-08-02 10:50:45'),
(594, '3327', 629, 1, '2022-02-18 11:37:08'),
(595, '3328', 630, 1, '2022-02-18 12:27:10'),
(596, '3329', 632, 1, '2022-02-21 09:21:15'),
(597, '3330', 633, 1, '2022-02-21 09:54:07'),
(598, '3331', 634, 1, '2022-10-05 10:12:53'),
(599, '3332', 635, 1, '2022-10-05 10:46:36'),
(600, '3333', 636, 1, '2022-10-05 11:07:48'),
(601, '3334', 637, 1, '2022-10-05 11:55:39'),
(602, '3335', 638, 1, '2022-10-05 12:22:39'),
(603, '3336', 639, 1, '2022-10-10 11:23:00'),
(604, '3337', 640, 1, '2022-10-17 12:05:47'),
(605, '3338', 641, 1, '2022-10-17 12:54:50'),
(606, '3339', 642, 1, '2022-10-17 13:47:41'),
(607, '3340', 643, 1, '2022-10-17 16:41:22'),
(608, '3341', 644, 1, '2022-10-17 16:57:06'),
(609, '3342', 645, 1, '2022-10-17 17:20:07'),
(610, '3343', 646, 1, '2022-10-18 09:06:44'),
(611, '3344', 647, 1, '2022-10-18 09:28:37'),
(612, '3345', 648, 1, '2022-10-18 09:53:47'),
(613, '3346', 649, 1, '2022-10-18 10:23:21'),
(614, '3347', 650, 1, '2022-10-18 10:43:01'),
(615, '3348', 651, 1, '2022-10-18 11:02:52'),
(616, '3349', 652, 1, '2022-10-18 11:26:59'),
(617, '3350', 653, 1, '2022-10-18 12:06:09'),
(618, '3351', 654, 1, '2022-10-18 12:35:52'),
(619, '3352', 658, 1, '2022-10-19 09:48:25'),
(620, '3353', 659, 1, '2022-10-19 10:12:14'),
(621, '3354', 660, 1, '2022-10-19 10:25:56'),
(622, '3355', 661, 1, '2022-10-19 10:53:40'),
(623, '3356', 665, 1, '2022-10-19 11:29:48'),
(624, '3357', 666, 1, '2022-10-19 11:57:01');
INSERT INTO _xl_copies (pmb_id, code_barre, notice, numero, date) VALUES
(625, '3358', 667, 1, '2022-10-19 12:31:42'),
(626, '3359', 668, 1, '2022-10-19 13:12:17'),
(627, '3360', 669, 1, '2022-10-19 13:32:43'),
(628, '3361', 670, 1, '2022-10-19 14:46:45'),
(629, '3362', 671, 1, '2022-10-20 09:35:36'),
(630, '3363', 672, 1, '2022-10-20 09:58:07'),
(632, '3364', 674, 1, '2022-10-20 11:04:53'),
(633, '3365', 675, 1, '2022-10-20 11:38:18'),
(634, '3366', 676, 1, '2022-10-20 12:11:35'),
(635, '3367', 677, 1, '2022-11-04 09:56:24'),
(636, '3368', 678, 1, '2022-11-04 10:15:42'),
(637, '3369', 679, 1, '2022-11-04 10:38:15'),
(638, '3370', 680, 1, '2022-11-04 10:57:06'),
(639, '3371', 681, 1, '2022-11-04 11:17:58'),
(641, '3372', 682, 1, '2022-11-17 11:40:58'),
(642, '3373', 683, 1, '2022-11-17 12:09:52'),
(643, '3374', 684, 1, '2022-11-17 12:25:31'),
(644, '3375', 685, 1, '2022-11-17 13:02:54'),
(645, '3376', 686, 1, '2022-11-22 09:46:19'),
(646, '3377', 687, 1, '2022-11-22 10:47:49'),
(647, '3378', 688, 1, '2023-05-09 15:08:30'),
(648, '3379', 692, 1, '2023-05-09 15:30:26'),
(649, '3380', 693, 1, '2023-05-09 16:19:42'),
(650, '3381', 694, 1, '2023-05-10 09:58:24'),
(651, '3382', 696, 1, '2023-05-10 10:22:37'),
(652, '3383', 697, 1, '2023-05-10 11:04:44'),
(653, '3384', 700, 1, '2023-05-10 13:14:35'),
(654, '3385', 701, 1, '2023-05-10 13:39:27'),
(655, '3386', 702, 1, '2023-05-10 14:18:11'),
(656, '3387', 703, 1, '2023-05-10 14:26:32'),
(657, '3388', 704, 1, '2023-05-10 14:44:16'),
(658, '3389', 705, 1, '2023-05-10 15:04:58'),
(659, '3390', 706, 1, '2023-05-10 15:25:07'),
(660, '3391', 707, 1, '2023-05-16 10:27:04'),
(661, '3392', 708, 1, '2023-05-16 10:50:05'),
(662, '3393', 712, 1, '2023-05-16 11:03:34'),
(663, '3394', 713, 1, '2023-05-16 11:19:45'),
(664, '3395', 714, 1, '2023-05-16 11:29:09'),
(665, '3396', 716, 1, '2023-05-16 11:41:24'),
(666, '3397', 717, 1, '2023-05-16 12:02:07'),
(667, '3398', 718, 1, '2023-05-16 13:00:07'),
(668, '3399', 719, 1, '2023-05-16 13:33:17'),
(669, '3400', 720, 1, '2023-05-16 13:47:52'),
(670, '3401', 721, 1, '2023-05-16 14:00:07'),
(671, '3402', 724, 1, '2023-05-16 14:19:08'),
(672, '3403', 725, 1, '2023-05-16 14:30:23'),
(673, '3404', 726, 1, '2023-05-16 15:08:51'),
(674, '3405', 727, 1, '2023-05-16 15:18:33'),
(675, '3406', 728, 1, '2023-05-24 09:07:52'),
(676, '3407', 729, 1, '2023-05-24 09:21:56'),
(677, '3408', 730, 1, '2023-05-24 09:32:57'),
(678, '3409', 731, 1, '2023-05-24 09:44:42'),
(679, '3410', 732, 1, '2023-05-24 09:58:39'),
(680, '3411', 733, 1, '2023-05-24 10:26:58'),
(681, '3412', 734, 1, '2023-05-24 10:34:38'),
(682, '3415', 735, 1, '2023-11-06 10:08:54'),
(683, '3416', 736, 1, '2023-11-29 17:33:06'),
(684, '3417', 737, 1, '2023-11-29 17:40:21'),
(685, '3418', 738, 1, '2024-04-02 11:01:14'),
(686, '3419', 739, 1, '2024-04-02 12:34:18'),
(687, '3420', 740, 1, '2024-04-03 11:40:01'),
(688, '3421', 741, 1, '2024-04-03 12:46:11'),
(693, '3424', 753, 1, '2024-05-27 09:57:55'),
(694, '3425', 754, 1, '2024-05-28 10:29:43'),
(695, '3426', 755, 1, '2024-05-28 11:29:23'),
(696, '3427', 756, 1, '2024-05-30 09:27:03'),
(697, '3428', 757, 1, '2024-05-30 09:46:39'),
(698, '3429', 758, 1, '2024-05-30 09:59:39'),
(699, '3430', 759, 1, '2024-05-30 10:41:24'),
(700, '3431', 760, 1, '2024-05-30 11:08:54'),
(701, '3432', 761, 1, '2024-05-30 11:29:53'),
(702, '3433', 762, 1, '2024-05-30 11:52:05'),
(703, '3434', 763, 1, '2024-05-30 12:04:55'),
(704, '3435', 764, 1, '2024-09-23 11:21:42'),
(705, '3436', 765, 1, '2024-11-11 09:46:12'),
(706, '3437', 766, 1, '2024-11-11 10:19:29'),
(707, '3438', 767, 1, '2024-11-11 11:02:50'),
(708, '3439', 768, 1, '2024-11-11 11:30:21'),
(709, '3440', 769, 1, '2024-11-11 12:26:02'),
(710, '3441', 770, 1, '2024-11-11 12:52:25'),
(711, '3442', 771, 1, '2024-11-11 13:07:26'),
(712, '3443', 772, 1, '2024-11-11 13:30:05'),
(713, '3444', 773, 1, '2024-11-11 15:57:15'),
(714, '3445', 774, 1, '2024-11-11 16:18:34'),
(715, '3446', 775, 1, '2024-11-11 16:42:59'),
(716, '3447', 776, 1, '2024-11-12 12:00:21'),
(717, '3448', 777, 1, '2024-11-12 12:27:02'),
(718, '3449', 778, 1, '2024-11-12 12:50:18'),
(719, '3450', 779, 1, '2024-11-12 13:12:01'),
(720, '3451', 780, 1, '2024-11-12 13:37:22'),
(721, '3452', 781, 1, '2024-11-12 13:57:21'),
(722, '3453', 782, 1, '2024-11-12 14:11:47'),
(723, '3454', 783, 1, '2024-11-12 14:27:35'),
(724, '3455', 784, 1, '2024-11-12 14:46:50'),
(725, '3456', 785, 1, '2024-11-12 14:59:25'),
(726, '3457', 786, 1, '2024-11-12 16:29:15'),
(727, '3458', 787, 1, '2024-11-12 16:41:53'),
(728, '3459', 788, 1, '2024-11-12 16:52:46'),
(729, '3460', 789, 1, '2024-11-12 17:06:05'),
(730, '3461', 790, 1, '2024-11-12 17:19:21');
INSERT INTO _xl_copies (pmb_id, code_barre, notice, numero, date) VALUES
(731, '3462', 791, 1, '2025-09-03 11:03:42'),
(732, '3463', 792, 1, '2026-03-24 13:09:43'),
(640, '3316', 609, 2, '2022-11-07 15:32:03');

-- ---------------------------------------------------------------- Référentiels
INSERT INTO categories (nom) VALUES
('Codes'),
('Dictionnaire'),
('Droit constitutionnel'),
('Encyclopédies'),
('Finance'),
('Informatique'),
('Mathématique'),
('Mémento fiscal'),
('Mémoire'),
('Non classé'),
('Ouvrage'),
('Review'),
('Science politique'),
('Sciences appliquées'),
('Sciences sociales'),
('Thèse'),
('roman'),
('statistiques')
ON CONFLICT (nom) DO NOTHING;
INSERT INTO authors (nom) VALUES
('A.R. STUBBERUS'),
('A.Rasak HASSOUMI'),
('AGENCE UNIVERSITAIRE DE LA FRANCOPHONIE'),
('ASSOCIATION DES UNIVERSITÉS AFRICAINES'),
('ASSOCIATION INTERNATIONALE DES DÉMOGRAPHES DE LANGUE FRANCAISE'),
('Abdel Raoul MADJIDI'),
('Abdelaziz EL KAABOUCHI'),
('Abdelhadi KASSIBA'),
('Abdellah ABOUSSOROR'),
('Abdoul Echraf OUEDRAOGO'),
('Abdoul Karim SYLLA'),
('Abdoulaye BAKAYOKO'),
('Abdoulaye TOURE'),
('Abdoulaye WADE'),
('Abonga Elise AKOCHI'),
('Adaman Ismël SIDIBE'),
('Adda BENSLIMANE'),
('Adjo Ketty Tetiane Laurencia ESSOH'),
('Adjoba Nadège ANDOH'),
('Adjoumani Ali KOUASSI'),
('Affouchata TIOTE'),
('Affouet Vanessa KOUAME'),
('Affoué Aurelia Vanessa EKRA'),
('Agbatous Jean Pascal DAGOU'),
('Agnès ROSET'),
('Ahou Alexandre Audrey BROU'),
('Ahoué Collette ANDOH'),
('Ahué Cindy-Isabelle KOFFI'),
('Akissi Léopoldine KOUAKOU'),
('Akissi Nativité Epse Kouadjané N''GUESSAN'),
('Akoua Benedicte BENDE'),
('Akoua Etché Stéphanie KABLAN'),
('Akpo Affouet Marie-Esther KOUAKOU'),
('Akèbié Marie Michelle Victoire GNANBO'),
('Alain BURLAND'),
('Alain BURLAUD'),
('Alain LE BOYON'),
('Alain MATHIEU'),
('Alain SEVIN'),
('Alan SMITH'),
('Alatin Marie Hélène ATCHA'),
('Aldo SEVINO'),
('Alex OSTERWALDER'),
('Alexander OSTERWALDER'),
('Alexandra Akoua Félicité KOFFI'),
('Alhassane DIABY'),
('Ali M. EL-AGRAA'),
('Alix RODET-PROFIT'),
('Alla Koffi Etienne KOMOE'),
('Alphonse Auguste BOBY'),
('Alphonse Maindo Monga NGONGA'),
('Amadou Bachirou DIALLO'),
('Amadou Tidianou DIALLO'),
('Amalan Hermance N''GUESSAN'),
('Amara DIARRASSOUBA'),
('Amoin Bernadine N''DRI'),
('Amoin Carole N''DJORE'),
('Amouan Louise TANO'),
('Amouchi Abel J. N''CHO'),
('Anderson-Fédéric Dègbeu GUEPIE'),
('Andrew MCAFEE'),
('André COMTE-SPONVILLE'),
('André KUYO'),
('André LEVY-LANG'),
('André-Pierre CONTANDRIOPOULOS'),
('Anne Cécile Marie Françoise YEBOUE'),
('Anne SAINT-GIRONS'),
('Anne-Marie Hortense ASSI-ESSO'),
('Annie MUNOS'),
('Annie VIDAL'),
('Anselme Yves Pacôme DEZA'),
('Antoine VAUCHEZ'),
('Antonio Miguel CAHUITA'),
('Appalah Fabrice Bernard EDDY'),
('Aquilino MORELLE'),
('Armel Freddy Ake ASSEKE'),
('Arnaud MONTAS'),
('Assoh Anna Mariette NANDO'),
('Assoh Stéphanie AKA'),
('Assétou OUATTARA'),
('Astrid BROUSSELLE'),
('Aude JIMENEZ'),
('Augustin Mapapa MBANGALA'),
('Aurélie MULLER-GUEDIN'),
('Axelle KABOU'),
('Aïcha KONE'),
('Aïssata BERETE'),
('Aïsseta GUIRA'),
('B. Emmanuel ZAMBLE-BI'),
('B.Isidore BAGROU'),
('Babacar Cissé'),
('Bakary DRAME'),
('Bakary KONE'),
('Bangali Abdoul-Hamid DOUMBIA'),
('Baranger DENIS'),
('Barbara CHRISTIE-DEVER'),
('Bassiriki Nouhoun DIALLO'),
('Bedesse Aymard KOKOLA'),
('Benjamin APINDANGOYE'),
('Benjamin FERRAS'),
('Benoît HUBAUD'),
('Bernadette LARDY-PELISSIER'),
('Bernadette LE BAUT-FERRARESE'),
('Bernard BONNICI'),
('Bernard CERQUIGLINI'),
('Bernard CHANTEBOUT'),
('Bernard DAGENAIS'),
('Bernard GRAIS'),
('Bernard KOUASSI'),
('Bernard MOISY'),
('Bernard Sablonnière'),
('Bertrand BADIE'),
('Bethy Jean Philippe N''GUESSAN'),
('Bi Tra DOUBI'),
('Bly Jean Marc MONSE'),
('Blékan Liliane Christelle DIBY'),
('Boris MARTOR'),
('Boris SAMUEL'),
('Boti Séraphin NENEBI'),
('Botiagne Marc ESSIS'),
('Bouadan Guy Mozart N''TOUMEY'),
('Braud PHILIPPE'),
('Brou Elisabeth Anaïs Carole GNAMIEN'),
('Brou Miciasso parfait ACKA'),
('Brou Victorien ANGUI'),
('Bruno AMOUSSOU'),
('Bruno FOSSET'),
('Bruno MODICO'),
('Béatrice HIBOU'),
('Bénoît GAUTHIER'),
('C.Robert ALLEN'),
('CERAP'),
('CHRISTIAN'),
('CIRIEC (centre intedisciplinaire de recherche et d''information sur les entreprises collectives'),
('COMITE POUR L''ANNULATION DE LA DETTE DU TIERS MONDE (CADTM)'),
('CONFÉRENCE DES ORGANISATIONS NON GOUVERNEMENTALES'),
('CONSEIL D''ETAT'),
('COURNOYER GUY'),
('Camille MORCRETTE'),
('Carmen Ischa H.A KONAN'),
('Carrie MASON-DRAFFEN'),
('Carroline LE GOFFIC'),
('Cathérine ROLLET'),
('Cedric Emmanuel SAHIRI'),
('Chayé Marie Ange Danielle MONNEY'),
('Cheick Mohamed TOURE'),
('Cho Rebecca GNANCHOU'),
('Chris FILL'),
('Chris GUILLEBEAU'),
('Chris TRIMBLE'),
('Christian Armand KPAN'),
('Christian DO ROSARIO'),
('Christian HOHMANN'),
('Christiane RAULET'),
('Christine FABRE'),
('Christine LAMBERTS'),
('Christophe DAUDIN'),
('Christophe Jaquet'),
('Christophe VANDESCHRICK'),
('Christopher LOVELOCK'),
('Chritian SCAPEL'),
('Chérif Saleh MAHAMAT'),
('Cirus DJELAR'),
('Claire DAVID'),
('Claire LE JEUNNE'),
('Claire MAINGUY'),
('Claude BOUZITAT'),
('Claude R. BEGLE'),
('Cécile DE CET BERTIN'),
('Céline LE BOURDAIS'),
('D. Achille DJEDJE'),
('D. LEFAIVRE'),
('DDAP'),
('DE PERCIN'),
('Daho Ephraïm Maximilien ADOUBRYN'),
('Dakou Ornellia OBROU'),
('Damian CHALMERS'),
('Dan GOOKIN'),
('Daniel R.'),
('Daniel VERKINDERE'),
('Danielle ASSEKE'),
('Dassié Basile YAO'),
('David DECENZO'),
('De Hannah Denise AHOLIA'),
('Dean A SHEPHERED'),
('Delphine BARRAIS'),
('Denis BARIL'),
('Denis LAPERT'),
('Dezarnaud Christine DANDINE'),
('Diakariya DOUMBIA'),
('Dibo Yannick Freddy GOGO'),
('Diby Richard Patrick KOUAME'),
('Dieudonné PIIH'),
('Diyominlin Béatrice OUATTARA'),
('Djakaridja Coulibaly Tieba KACOUNI'),
('Djanin Raphael GNANBE'),
('Djedji Franck-Antonin SE'),
('Djega Martine epse Beda LOBA'),
('Djébo Miryam Awa ZANGO'),
('Djézou Martin BLEOU'),
('Dominique CHAGNOLLAUD DE SABOURET'),
('Dominique GENCY-TANDONNET'),
('Dominique GRANDGUILLOT'),
('Dominique JOLLY'),
('Dominique LEROND'),
('Dominique MARTINAIS'),
('Dominique SZULKA'),
('Dominique VIDAL'),
('Donatien ROBE'),
('Dorothée ANSERMINO'),
('Doug LOWE'),
('Douglass NORTH'),
('Eba Armande-Désir AMON'),
('Ebabla Audrey Marcelle DJADJI'),
('Edith ARCHAMBAULT'),
('Edwige Prisca ZOUGOURI'),
('Ekou NUAMA'),
('Ekué Amoua Karelle M. ANZOUAN'),
('Eleornor Gilberte ANON'),
('Elie Carmel Ahogo KOUAME'),
('Elinor OSTROM'),
('Elsa ASSIDON'),
('Ena Roseline Nadia DOGUI'),
('Enoh Yaba Désirée KODJO'),
('Epse Njoh Doris NGAMENI'),
('Eric DIBAS-FRANCK'),
('Eric FOULQUIER'),
('Eric Juste SAMMAN'),
('Erik BRYNJOLFSSON'),
('Etchere Jean Yves ASSAMOI'),
('Evariste AHOUANGANSI'),
('Fabien Michael KOFFIE'),
('Fan XIAOHONG'),
('Fanta SANGARE'),
('Faustin KOUAME'),
('Fernand VINCENT'),
('Fidèle INGIYIMBERE'),
('Filiga Michel SAWADOGO'),
('Fortura PETER'),
('Foundanra Awa OUATTARA'),
('Francis GUERIN'),
('Francis KESSLER'),
('Franck ATTELAN'),
('Franck DURAND'),
('Franck Hermann Koman'),
('Franck L. BAUM'),
('Franck MOULAERT'),
('Franck PETITEVILLE'),
('Franco ARCHIBUGI'),
('François A. REUSE'),
('François CAMPAGNOLA'),
('François CHAMPAGNE'),
('François Collart DUTILLEUL'),
('François DE SINGLY'),
('François LICHERE'),
('François LIRET'),
('François PETRY'),
('François VOLATRON'),
('Françoise BROCHARD-WYART'),
('Françoise REY'),
('Frédéric BERNARD'),
('Frédéric DEBOVE'),
('Frédéric LAHITETE'),
('Frédéric SAINT-GIRONS'),
('Frédérique PIGEYRE'),
('G. PROUTIERE-MAULION'),
('GALLOGLY'),
('GILBERT JR'),
('Gago Chelom NIHO'),
('Gareth DAVIES'),
('Gaston NGAMKAN'),
('Gban-Netty Andréa GUE'),
('Gbogbou Philemon DJAH'),
('Gbotta Eudoxie Angèle-Valérie SERI'),
('George STERNLIEB'),
('Georges GONCZI'),
('Georges LANMAFANKPOTIN'),
('Georges PHILIPPE'),
('Gerard DELEDALLE'),
('Gilbert ELKAÏM'),
('Gilbert RIST'),
('Gilles CHARRON'),
('Gilles J. GUGLIELMI'),
('Gilles NEZOSI'),
('Gilles PAGES'),
('Ginette GOHI'),
('Giorgio MONTI'),
('Giscard Valéry D''ESTAING'),
('Gnamiendemy Eunice N''guessan'),
('Gohou Marie C.Siamba KONE'),
('Gordon MACE'),
('Gouhanin Charles-Hermann ALLUI'),
('Grady KLEIN'),
('Greg BERNARDA'),
('Greg HARVEY'),
('Gueguiyani Ousmane SORO'),
('Gueu Victorien OUEI'),
('Guy BELLEMARE'),
('Guy CHATEIGNER'),
('Guy ROCHER'),
('Guy Stéphane AYEMOU'),
('Gérald BALLARGEON'),
('Géraldine FROGER'),
('Gérard BAILLARGEON'),
('Gérard BOUE'),
('Gérard CHARREAUX'),
('Gérard HOFFBECK'),
('Gérard Jean Martin AVOCANH'),
('Gérard RODACH'),
('H.rice IV WILLIAM'),
('HARRAP'),
('HEC MONTREAL'),
('Hadja Aminata Tcheoua COULIBALY'),
('Hamilton NANA'),
('Hannah ARENDT'),
('Hassania CHERKAOUI'),
('Helen EPSTEIN'),
('Henry RANCHON'),
('Henry Sibille BEDOUMIN'),
('Hocine BOURENANE'),
('Houagah Kevin Armand DOGOU'),
('Hubert GERARD'),
('Hubert GERARDIN'),
('Hubert OULAYE'),
('Hugh GRAVELLE'),
('Hugo PONS'),
('Hugues BOISVERT'),
('Hugues MOUCKAGA'),
('Hydaya Bidemi ADJANI'),
('Hélène HOEPFFNER'),
('I.J WILLIAMS'),
('Ibrahim BAMBA'),
('Ibrahim Koniba TANGARA'),
('Ibrahima Théo LAM'),
('Ignace GNAN'),
('Inez Claude Stéphanie DIE'),
('Isabelle BON-GARCIN'),
('Isabelle MICHALLET'),
('Ishmael BEAH'),
('Issa TOURE'),
('J-M DESTRAC'),
('J. P. BEURIER'),
('J.J. DISTEFANO'),
('J.M. FATAUD'),
('Jackie BOISSELIER'),
('Jacqueline A. LOHOUES-OBLE'),
('Jacqueline SIDI'),
('Jacques HENRIPIN'),
('Jacques L. BOUCHER'),
('Jacques WALTER'),
('Jamal EDDINE TADLAOUI'),
('James A.F STONER'),
('James Z. LEE'),
('Jean BROT'),
('Jean DUFAU'),
('Jean Dominique EBA'),
('Jean GUILLET'),
('Jean Michel BIUMLA MBOCK'),
('Jean Michel Roméo N''GBO'),
('Jean NOLLET'),
('Jean PELISSIER'),
('Jean TALBOT'),
('Jean TREPANIER'),
('Jean-Bernard BAUDIN'),
('Jean-Charles ASSELAIN'),
('Jean-Claude CORBEL'),
('Jean-Claude DAKOURI'),
('Jean-Claude DROUIN'),
('Jean-Claude LEVY'),
('Jean-François GIACUZZO'),
('Jean-François MICHEL'),
('Jean-François SIMARD'),
('Jean-Fréjus Assohoun KASSI'),
('Jean-Jacques Kevin KAUNAN'),
('Jean-Louis DENIS'),
('Jean-Louis FANCHON'),
('Jean-Louis LALANNE'),
('Jean-Louis LAVILLE'),
('Jean-Marc BELLET'),
('Jean-Marc MARTEL'),
('Jean-Marie BECET'),
('Jean-Marie WAUTELET'),
('Jean-Maurice BRISSON'),
('Jean-Michel BEACCO'),
('Jean-Michel OLLE'),
('Jean-Paul CHOPIN'),
('Jean-Paul COFFI'),
('Jean-Paul PANCRACIO'),
('Jean-Pierre ESCOFIER'),
('Jean-Pierre LE GOFF'),
('Jean-Pierre MARCA'),
('Jean-Pierre MENARD'),
('Jean-Pierre TESTA'),
('Jean-Yves CAPUL'),
('Jeffrey M. WOOLDRIGE'),
('Jerome KOHN'),
('Jochen WIRTZ'),
('John D. MARTIN'),
('John KAUFELD'),
('John LOCKE'),
('John O IGUE'),
('John RAWLS'),
('John SLOMAN'),
('Joseph KAMGA'),
('Joseph KELADA'),
('Joseph YAO'),
('Joël MABUDU'),
('Juan-Luis KLEIN'),
('Judicël Keadakan SAYE'),
('Judith Alhéré MAMADOU'),
('Julien DAMON'),
('Julien MOIROUX'),
('Junior Oslin ZAGADOU'),
('Jérémie WAMBO'),
('Jérôme LAFARGUE'),
('KOUTEME Karen-Alicia TEBILI'),
('Kader Stéphane A. COULIBALY'),
('Kalilou SYLLA'),
('Kalomousso Mariame BAKAYOKO'),
('Kanlé Ella Murielle KOUEVI'),
('Katiée Félicité-Marthe SORO'),
('Ken COOK'),
('Khadissa Sandrine Marie-Ange YAPO'),
('Khalifa Ababacar KANE'),
('Kinda Florentin BLE'),
('Kinn-iz Laïbam Marvin PAPA NOUVEAU'),
('Kock Shemaria Eurydice ESMEL'),
('Kodjo Williams AMAN'),
('Koffi Henri Joël ALLA'),
('Koffi Paul KOFFI'),
('Kohol Jean-Jacques MONSE'),
('Kokora Jean Marc Cédric DEBEY'),
('Konan Marie Mireille YOCOLI'),
('Kossia Inès Emmanuela KOFFI'),
('Kouacou François N''DRI'),
('Kouakou Eloi YAO'),
('Kouamé Elisée KOUAKOU'),
('Kouamé Jöel-Arnaud DEHOULE'),
('Kouamé Moya Alexandra Victoria NDIMINA'),
('Kouamé Rémi OUSSOU'),
('Kouassi Jean-Michel DRAMAN'),
('Kouassi Paul ANOH'),
('Koura Thamar KONE'),
('Kousso Flore Nadine ACHI'),
('Kpandotchin Jean Cyrille TRAORE'),
('LAROUSSE'),
('Lamarche Aline AKA'),
('Lancina DIARRA'),
('Laouali BRAH MALAM MAMAN'),
('Larissa Francine YAO'),
('Larissa Laurelle KANGAH'),
('Laureen Karlène Abouah ANGO'),
('Laurelle Larissa KOFFI'),
('Laurence DENIS'),
('Laurence LENTIN'),
('Laurence THIBAULT'),
('Laurent BAECHLER'),
('Laurent DUFOURT'),
('Laurent GUIGNARD'),
('Laurent LESCOUARCH'),
('Laurie ULRICH'),
('Linda Marie-Thérèse Kuwa KACOUTIE'),
('Linda N''GUESSAN'),
('Lise SAINTONGE-POITEVIN'),
('Loa Kouablé clarisse GUEU'),
('Loba Frederic DJOKOUEHI'),
('Loua Jean-Stéphane MANIGA'),
('Louise POTVIN'),
('Loïc CADIN'),
('Luc BONNEVILLE'),
('Luc GRYNBAUM'),
('Luc-Joel Grégoire'),
('Lucien RAPP'),
('Ludovic PAILLER'),
('Lysiane THOLY'),
('Léo BABAUTA'),
('Léon Désiré ZALO'),
('Léon NAKA'),
('M''bantchin Murielle OUATTARA'),
('MC QUARRIE'),
('Madeleine GRAWITZ'),
('Mager Jeanne STELLMAN'),
('Magnigui Nadia Noëlle SORO'),
('Mahama KAMAGATE'),
('Mamadou Ibra DIALLO'),
('Mapapa MBANGALA'),
('Marc LAMY'),
('Marc PRUD''HOMME'),
('Marcel DOBILL'),
('Marcel GARNIER'),
('Marcel J JABERT'),
('Marcel SEREKOISSE-SAMBA'),
('Mariam BAMBA'),
('Marie CANAVAGGIA'),
('Marie Christiane MEMAIN'),
('Marie Edwige BLA'),
('Marie LAMOUREUX'),
('Marie Noel Kouassi BENDJE'),
('Marie Noëlle AKOI'),
('Marie Yolande TIAPANI'),
('Marie-Anne FRISON-ROCHE'),
('Mark SUTCLIFFE'),
('Martine LAGACE'),
('Martine OTTER'),
('Maryse Andrée TCHABOUA'),
('Mathias AUDIT'),
('Matthew SANDS'),
('Mattio O. DIORIO'),
('Maurice BERNADET'),
('Maurice BERTRAND'),
('Maurice D. KOUE'),
('Maurice RAT'),
('Mayoue Désiré Basile FILS'),
('Maïmouna YMBA'),
('Me. Serigne Thiam DIOP'),
('Meledje Gilles Fabrice DJOUSSOU'),
('Meneho Didier HOUDE'),
('Michael HAAN'),
('Michaël KRENNERICH'),
('Michaël P PPERTERS'),
('Michel BOËS'),
('Michel Filiga SAWADOGO'),
('Michel GUILLOT'),
('Michel HENRY'),
('Michel LEROND'),
('Michel SALOFF-COSTE'),
('Michelle DUPORT'),
('Michelle FAYET'),
('Mike BRYON'),
('Ministère des budget et des finances'),
('Mireille Andrée AYENON'),
('Mireille ELBAUM'),
('Miéniansou Fabrice KOFFI'),
('Mohamed El Mehdi AGRHISSA'),
('Mohamed TOURE'),
('Mokhtar LAKEHAL'),
('Monhéséa Obrey Patrick BAH'),
('Monothy ZAHO'),
('Monson Nadège Judith ALLOH'),
('Mouchia Juliana Marie Emilie AGNY-BIE'),
('Moustapha SOUMAHORO'),
('Moïse Donald DAILLY'),
('Mucchielli ALEX'),
('Mukayisenga ZUHURA'),
('Mvogo Minette Marilyn EKOTTO'),
('Myriam MAUMY-Bernard'),
('Mélèdje Adja Augustin BEDI'),
('Mélèdje Esmel Charles-Albert Christian BEDI'),
('N''Guessan Paul-André DJOUKA'),
('N''da Amany Blédja Marie-Laurianne YAO'),
('N''dah Lysiane BINDE'),
('N''dri Flora Opportune Andrée GBAMELE'),
('N''galadjo Lambert BAMBA'),
('N''gbesso Igor ESSE'),
('N''goran KLO'),
('N''guessan Emmanuelle Claudia Kelly AGBIN'),
('N''guessan Paul N''GUESSAN'),
('N''guetta Jacques-Axel AKA'),
('N''zian Marc Antoine ADJI'),
('Nadia Josiane KOUADIO'),
('Nadine VENTURELLI'),
('Nafi Nonné Déman SOLAMA'),
('Namama Korotoum KONE'),
('Nana CISSE'),
('Nancy Georgia Elisabeth-Marie AMESSAN'),
('Nanou Olivier ADJOUMA'),
('Nathanaël N''dah N''dry OKA'),
('Nathaniel HAWTHORNE'),
('Ndiaw DIOUF'),
('Nemo PHILIPPE'),
('Nguende Modoi Jean-Marie Salomon MOLAMBO'),
('Niamien René Ange Lewis BEUGRE'),
('Niangoran Pulchérie Carole KATE'),
('Nicholas KASIRER'),
('Ninanh Sophia OUATTARA'),
('Nouaman Albert KOUAKOU'),
('OUIMET GILLES'),
('Oi Bosson Yves Joel BOSSON'),
('Okoma victoire TCHIMOU'),
('Okon Jean-Luc OKON'),
('Olivier BEATRIX'),
('Olivier D''AUZON'),
('Olivier DEHOORNE'),
('Olivier GARNIER'),
('Olivier GUEZOU'),
('Olivier LE DANTEC'),
('Olivier LENORMAND'),
('Omar AKTOUF'),
('Ondoua Viviane BIWOLE'),
('Oumar SAMBE'),
('Oumarou MEFIRO'),
('Ouraga Stéphanie KAKO'),
('Ousmane DIAWARA'),
('Ouéma Kadidiatou KANE'),
('Ouï Christian Djesdess Désiré DEHE'),
('Ozoua Elodie Maïte AHIDJE'),
('P. CHAUMETTE'),
('Pascal BELORGEY'),
('Pascal SAFFACHE'),
('Pascale MATTEÏ'),
('Patrice PONCET'),
('Patrice TAUVEL'),
('Patrice VIZZAVONA'),
('Patrick CHAUMETTE'),
('Patrick HEUVELINE'),
('Patrick MIANI'),
('Patrick POTTIER'),
('Patrick Silvère OUASSENAN'),
('Paul BAIROCH'),
('Paul FOURNIER'),
('Paul TIFFANY'),
('Paul Van NESS'),
('Paul-Pacôme EGUE'),
('Peter FORTURA'),
('Peter H. LINDERT'),
('Philippe CHAPLEAU'),
('Philippe DELEBECQUE'),
('Philippe GABILLIET'),
('Philippe GAUSTAUD'),
('Philippe GERMAK'),
('Philippe MERLE'),
('Philippe SAUNIER'),
('Philippe YOLKA'),
('Pierre BONASSIES'),
('Pierre BOUZITAT'),
('Pierre BOYLE'),
('Pierre BURG'),
('Pierre CALLE'),
('Pierre DELVOLVE'),
('Pierre GEVART'),
('Pierre JOSSERAND'),
('Pierre MARTIN'),
('Pierre PARENT'),
('Pierre SAVIGNAT'),
('Pièrre SABLIERE'),
('Péga TUO'),
('R.Edward FREEMAN'),
('ROCK'),
('ROSEAUX'),
('Ranald V. GILES'),
('Raoul Abdel MADJIDI'),
('Ray BRADBURY'),
('Ray REES'),
('Raymond Patrice MAKOI'),
('Raymond Robert TREMBLAY'),
('Remy ALLAH-KOUADIO'),
('René DEGNI-SEGUI'),
('Renée MAUBORGNE'),
('Richard BALLET'),
('Richard BOURRELLY'),
('Richard FEYNMAN'),
('Richard PORTIER'),
('Richard STARTZ'),
('Robert CARLIER'),
('Robert D HISRICH'),
('Robert LEIGHTON'),
('Robert REZENTHEL'),
('Robert W. BURCHELL'),
('Robert WANDA'),
('Rodrigue GUIRIAHE'),
('Roger MASAMBA'),
('Rokiatou Inès Ouattara'),
('Roland PORTAIT'),
('Roméo BIE'),
('Rémy COIN'),
('S. VILA'),
('SOphie MESLIN-LIERE'),
('Saint Michel Landry GBONGBO'),
('Salym DOUMBIA'),
('Samuel H. PRESTON'),
('Samuel P. HUNTINGTON'),
('Samuel S. DE SACY'),
('Samuel Sylvin NDUTUMU'),
('Sandie FERRIGNO'),
('Sandrine KABLAN'),
('Secancie Daurine Tatiana KPA'),
('Seka Clément ABA'),
('Serge BERLAND-DELEPINE'),
('Serges GUINCHARD'),
('Sharam MANOUCHEHRI'),
('Sheridan TITMAN'),
('Simon REID'),
('Simon-Pierre EKANZA'),
('Sohuei Jean-Louis Herve IRIE BI'),
('Somanos SAR'),
('Sophie GRIVEAU'),
('Sophie NICINSKI'),
('Sopie Axelle Marie-Antoinette ACHI'),
('Soukpengo KOTTA'),
('Stanislas ZEZE'),
('Stella GARDONIO'),
('Stephan STETTER'),
('Stephen MARSHAK'),
('Stephen ROBBINS'),
('Stephen TAYLOR'),
('Steven D. PETERSON'),
('Sthéphane TRUPHEME'),
('Stéphane PIEDELIEVRE'),
('Suzanne RIVARD'),
('Sylvain BOLLEE'),
('Sylvain GRANDSERRE'),
('Sylvia Marianne BROBI'),
('Sylvie GROSJEAN'),
('Séni Mahamadou OUEDRAOGO'),
('Séraphin NENE BI'),
('Tahar NEFFATI'),
('Tahirou SANOU'),
('Takehito TAKANO'),
('Tandjama Adama COULIBALY'),
('Tatiana Carole GNAHORE'),
('Tcheple Awa COULIBALY'),
('Tchélé antah Louisette BRA'),
('Teniloh YEO'),
('Thierry DEBARD'),
('Thérèse DELAMARE'),
('Tiakore Eudes Carmel ODJE'),
('Tiemoko Djibril TRAORE'),
('Tierno Oumar SOW'),
('Tinan Florence BIKOMA'),
('Toikeusse Albert MABRI'),
('Tony ZHANG'),
('Touna MAMA'),
('Trabou Line Andrée Marianne ZAMBLE'),
('Ténin Touré DIABATE'),
('Ulrich DJE'),
('V. ravi ANSHUMAN'),
('Valery DELAMARE'),
('Valérie FARGEON'),
('Victor PICHE'),
('Vijay GOVINDARAJAN'),
('Vincent BILE'),
('Virginie TILHET-COARTET'),
('Vital Denis DURAND'),
('W. CHAN KIM'),
('Wang FENG'),
('William FAULKNER'),
('William J. STEVENSON'),
('Xavier MAUMEJEAN'),
('Y. MALDENT'),
('Yagnan Marie-Christelle Désirée DELI'),
('Yanguy Jean Joseph Alex SOUNBA'),
('Yann Obouo Mathieu KOUAKOU'),
('Yao Yves Hermann KOUAKOU'),
('Yaya Natacha N''GUESSAN'),
('Yefarikiya KONE'),
('Yoko Aboulaye BAKA'),
('Yoram BAUMAN'),
('Youhoua Eliane Marie Joëlle Michael ABOU'),
('Youssouf DAGNOGO'),
('Yves José KOUAME'),
('Yves PIGNEUR'),
('Yves REINHARD'),
('Yves VIRTON'),
('Zana COULIBALY'),
('Zaourou Bernard ZADI'),
('Zoko Ulrich Davy TAPE'),
('Zulmina HARTZ'),
('epse Angora Ange LOUANE'),
('jean DELAMARE'),
('épouse Augustt Marie Clémence FRONDO')
ON CONFLICT (nom) DO NOTHING;
INSERT INTO publishers (nom) VALUES
('A.M.D.M.A'),
('AIDELF'),
('ATOL Editions'),
('AUA'),
('Abidjan :FUPA éditions'),
('Abidjan:Edition CCDE'),
('Abidjan:Editions OMCI'),
('Abidjan:Les Editions du CERAP'),
('Abidjan:NEI'),
('Agence universitaire de la francophonie'),
('Armand colin'),
('Beauchemin chenelière éducation'),
('Blackwell'),
('Bordas'),
('Brulyant-Academie'),
('Bruxelle:De boeck'),
('Bruylant'),
('Bureau international du travail (BIT)'),
('CERAP'),
('CNDJ'),
('CNRS éditions'),
('Cambridge'),
('Casteilla'),
('Cenelière/McGraw-Hill'),
('Chenelière Education'),
('Chenelière McGraw-Hill'),
('Children''s Leisure Products Limited'),
('Cipd'),
('Connaissances et Savoirs'),
('Dalloz'),
('De boeck'),
('Dunod'),
('ECONOMICA'),
('EDUCI'),
('EFE éditions'),
('ERPI'),
('ESF éditeur'),
('EYROLLES'),
('Economica'),
('Edition AFAQ'),
('Edition Logitell'),
('Edition Wilson &Lafleur-Martel Iée'),
('Editions ABC'),
('Editions CEDA'),
('Editions Droit Afrique'),
('Editions L''Harmattan'),
('Editions comptables et juriques'),
('Editions d''Organisation'),
('Editions du Moniteur'),
('Editions pour tous'),
('Edituions SMG'),
('Ellipses'),
('Erès'),
('Eyrolles'),
('FRIEDRICH EBERT STIFTUNG'),
('Fidafrica'),
('First'),
('First-Gründ'),
('Foucher'),
('Francis Lefebvre'),
('Frat Mat Editions'),
('GF-Flammarion'),
('Gallimard'),
('Gaëtan morin'),
('Grandvaux'),
('Groupe Revue Fiduciaire'),
('Gualino'),
('HEC Montréal'),
('Hachette BnF'),
('Hachette Livre'),
('Harmattan'),
('Harpercollins publishers'),
('Haut Commissariat des Nations Unies pour les réfugiés'),
('IUA'),
('IUBA'),
('Institut Universitaire Varenne'),
('JERBERAS'),
('JURIAFRICA'),
('Jean Picollec'),
('Juris-Service'),
('Juriscope'),
('Karthala'),
('L''HARMATTAN'),
('L''Harmattan'),
('LGDJ,Lestenso éditions'),
('LIBRIO'),
('LITEC'),
('La documentation Française'),
('La découverte'),
('Larousse'),
('Le Génie'),
('Les presses de l''université Laval'),
('Les presses de l''université de Laval'),
('Les presses de l''université de montréal'),
('Les éditions ABC'),
('Les éditions SMG'),
('Les éditions d''Avenir'),
('Les éditions d''organisation'),
('Les éditions varia'),
('LexisNexis'),
('Logitell inc'),
('Loici'),
('Loidici'),
('MASSON'),
('Michel Lafon'),
('Micro Application'),
('Modulo'),
('MondExpert'),
('Moniteur'),
('NEI CEDA'),
('Nathan'),
('Nouveaux Horizons'),
('Nouveaux Horizons Seuil'),
('Omniprésence'),
('Oxford University Press'),
('Oxford university press'),
('PASRES'),
('POULATION COUNCIL'),
('PUF'),
('PUG'),
('PUR'),
('PWC'),
('Paris : Le Figaro Management'),
('Paris:Archipel'),
('Paris:Dalloz'),
('Paris:EDITIONS CUJAS'),
('Paris:Eyrolles'),
('Paris:Hachette Livre international Edicef'),
('Paris:Hatier'),
('Paris:KARTHALA'),
('Paris:Karthala'),
('Paris:L''Etudiant'),
('Paris:L''harmattan'),
('Paris:La Découverte'),
('Paris:Larousse'),
('Paris:Les Editions du panthéon'),
('Paris:Maloine'),
('Paris:Nathan'),
('Paris:Nouveaux Horizons'),
('Paris:Quotidien malin'),
('Paris:RB Edition'),
('Paris:ellipses'),
('Pearson'),
('Pearson Education'),
('Pearson Education Limited'),
('Pearson international édition'),
('Peter Lang'),
('Prat Europa'),
('Prentice Hall'),
('Prentice Hall Europe'),
('Prentice hall international'),
('Presse Universitaire de la Méditerranée'),
('Presse de l''université du Québec'),
('Presses Universitaires de France'),
('Presses Universitaires de Grenoble'),
('Presses de l''université du Québec'),
('Presses de l''école nationale des ponts et chaussées'),
('Presses de la fondation nationale des science politiques'),
('Presses polytechniques et universitaires romandes'),
('Puits Fleuri(éditions du)'),
('QMS'),
('REFI'),
('Ram'),
('SPON PRESS'),
('STUDYRAMA'),
('Seuil'),
('Sirey'),
('South western'),
('Springer'),
('StataCorp'),
('Tata McGraw-Hill Edition'),
('VA presse'),
('Vuibert'),
('Wiley'),
('Wilson & Lafleur'),
('Yaoundé:Editions Clé'),
('Yvon Blais'),
('coopération interuniversitaire'),
('les presses de Sciences Politique'),
('omniprésence'),
('omniscience'),
('paris:Edition Ophrys')
ON CONFLICT (nom) DO NOTHING;
INSERT INTO locations (nom) VALUES
('Bibliothèque principale'),
('Bibliothèque principale — Assurance'),
('Bibliothèque principale — Chimie'),
('Bibliothèque principale — Comptabilité'),
('Bibliothèque principale — Dictionnaires'),
('Bibliothèque principale — Droit'),
('Bibliothèque principale — Droit administratif'),
('Bibliothèque principale — Droit civil'),
('Bibliothèque principale — Droit constitutionnel'),
('Bibliothèque principale — Droit fiscal'),
('Bibliothèque principale — Droit pénal'),
('Bibliothèque principale — Economie'),
('Bibliothèque principale — Encyclopédie'),
('Bibliothèque principale — Enseignement'),
('Bibliothèque principale — Etude de développement'),
('Bibliothèque principale — Finance'),
('Bibliothèque principale — Gestion de l''entreprise'),
('Bibliothèque principale — Gestion des ressources humaines'),
('Bibliothèque principale — Génie civil'),
('Bibliothèque principale — Généralité'),
('Bibliothèque principale — Informatique'),
('Bibliothèque principale — Littérature'),
('Bibliothèque principale — Logique'),
('Bibliothèque principale — Logistique'),
('Bibliothèque principale — Macroéconomie'),
('Bibliothèque principale — Management'),
('Bibliothèque principale — Marketing'),
('Bibliothèque principale — Mathématiques'),
('Bibliothèque principale — Medecine'),
('Bibliothèque principale — Microéconomie'),
('Bibliothèque principale — Mécanique'),
('Bibliothèque principale — Mémoires'),
('Bibliothèque principale — Physique'),
('Bibliothèque principale — Psychologie'),
('Bibliothèque principale — Sciences Politiques'),
('Bibliothèque principale — Sociologie'),
('Bibliothèque principale — Statistique'),
('Bibliothèque principale — communication')
ON CONFLICT (nom) DO NOTHING;

-- ---------------------------------------------------------------- Notices → documents
UPDATE _xl_notices x SET new_id = nextval(pg_get_serial_sequence('documents', 'id'))
WHERE NOT EXISTS (SELECT 1 FROM pmb_import_map m WHERE m.entite = 'notice' AND m.base = 'biblio' AND m.pmb_id = x.pmb_id);

INSERT INTO documents (id, titre, isbn, auteur, editeur, annee, langue, categorie, cote, localisation, resume, mots_cles,
                       couleur, type_document, nb_pages, date_ajout, disponible)
SELECT new_id, titre, isbn, auteur, editeur, annee, langue, categorie, cote, localisation, resume, mots_cles,
       couleur, type_document, nb_pages, date_ajout, 0
FROM _xl_notices WHERE new_id IS NOT NULL ORDER BY pmb_id;

INSERT INTO pmb_import_map (entite, base, pmb_id, new_id)
SELECT 'notice', 'biblio', pmb_id, new_id FROM _xl_notices WHERE new_id IS NOT NULL;

-- ---------------------------------------------------------------- Exemplaires
INSERT INTO document_copies (document_id, code_barre, numero_exemplaire, etat, statut, date_acquisition)
SELECT m.new_id, x.code_barre, x.numero, 'bon', 'disponible', COALESCE(x.date, app_now())
FROM _xl_copies x
JOIN pmb_import_map m ON m.entite = 'notice' AND m.base = 'biblio' AND m.pmb_id = x.notice
WHERE NOT EXISTS (SELECT 1 FROM pmb_import_map e WHERE e.entite = 'exemplaire' AND e.base = 'biblio' AND e.pmb_id = x.pmb_id)
ORDER BY x.pmb_id
ON CONFLICT (code_barre) DO NOTHING;

INSERT INTO pmb_import_map (entite, base, pmb_id, new_id)
SELECT 'exemplaire', 'biblio', x.pmb_id, c.id
FROM _xl_copies x JOIN document_copies c ON c.code_barre = x.code_barre
ON CONFLICT (entite, base, pmb_id) DO NOTHING;

-- ---------------------------------------------------------------- Mémoires et thèses : aussi dans l'onglet « Mémoires »
INSERT INTO digital_resources (document_id, titre, auteur, filiere, cycle, annee_academique, session_soutenance,
                               note_mention, resume, mots_cles, telechargeable)
SELECT m.new_id, x.titre, x.auteur, x.filiere, x.cycle, COALESCE(x.annee::text, ''), '', '', COALESCE(x.resume, ''),
       COALESCE(x.mots_cles, ''), 1
FROM _xl_notices x
JOIN pmb_import_map m ON m.entite = 'notice' AND m.base = 'biblio' AND m.pmb_id = x.pmb_id
WHERE x.type_document IN ('memoire', 'these')
  AND NOT EXISTS (SELECT 1 FROM digital_resources r WHERE r.document_id = m.new_id)
ORDER BY x.pmb_id;

INSERT INTO pmb_import_map (entite, base, pmb_id, new_id)
SELECT 'memoire', 'biblio', r.document_id, r.id
FROM digital_resources r
JOIN pmb_import_map m ON m.entite = 'notice' AND m.base = 'biblio' AND m.new_id = r.document_id
ON CONFLICT (entite, base, pmb_id) DO NOTHING;

-- ---------------------------------------------------------------- Disponibilité
UPDATE documents d SET disponible = CASE WHEN EXISTS (
  SELECT 1 FROM document_copies c WHERE c.document_id = d.id AND c.statut = 'disponible') THEN 1 ELSE 0 END
WHERE d.id IN (SELECT new_id FROM pmb_import_map WHERE entite = 'notice' AND base = 'biblio');

DROP TABLE _xl_notices;
DROP TABLE _xl_copies;

COMMIT;

-- ---------------------------------------------------------------- Vérification
SELECT
  (SELECT count(*) FROM pmb_import_map WHERE entite = 'notice' AND base = 'biblio')     AS notices_importees,
  (SELECT count(*) FROM pmb_import_map WHERE entite = 'exemplaire' AND base = 'biblio') AS exemplaires_importes,
  (SELECT count(*) FROM pmb_import_map WHERE entite = 'memoire' AND base = 'biblio')    AS memoires,
  (SELECT count(*) FROM documents)                                                     AS documents_au_total;
