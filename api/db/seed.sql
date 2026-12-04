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
