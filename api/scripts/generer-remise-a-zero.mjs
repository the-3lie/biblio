// Génère remise-a-zero-neon.sql : vide la base Neon sauf UN compte administrateur.
//   node scripts/generer-remise-a-zero.mjs [email-admin]
import fs from "node:fs";
const email = process.argv[2] || "iuapmb@iua.ci";
const seed = fs.readFileSync("db/seed.sql", "utf8");
const sql = `-- =====================================================================
--  Bibliothèque IUA : REMISE À ZÉRO de la base Neon
--  ⚠ DÉFINITIF : supprime le catalogue, les exemplaires, les mémoires, tous les lecteurs,
--    tout le personnel, les prêts, demandes, réservations, notifications et le journal.
--  Seul le compte administrateur ci-dessous est conservé, ainsi que les paramètres.
--  Si ce compte n'existe pas, le script s'arrête SANS RIEN SUPPRIMER.
--
--  Compte conservé : ${email}
--  (pour en garder un autre, remplacez l'adresse à la ligne « garder » plus bas)
--
--  Ensuite, pour remplir à nouveau le catalogue : catalogue-iua-neon.sql,
--  puis isis-iua-neon-partie1/2/3.sql, puis pmb-biblio-neon.sql.
-- =====================================================================

DO $$
DECLARE
  garder  text := '${email}';
  admin_id integer;
  t text;
BEGIN
  SELECT id INTO admin_id FROM users WHERE lower(email) = lower(garder) AND role = 'admin';
  IF admin_id IS NULL THEN
    RAISE EXCEPTION 'Compte administrateur « % » introuvable : rien n''a été supprimé. Mettez votre adresse à la ligne « garder ».', garder;
  END IF;

  TRUNCATE loans, borrow_requests, reservations, favorites, notifications,
           digital_resources, document_copies, documents,
           authors, publishers, categories, locations,
           pmb_import_map, activity_logs, login_attempts
  RESTART IDENTITY CASCADE;

  DELETE FROM users WHERE id <> admin_id;
  UPDATE users SET statut = 'actif', mdp_provisoire = 0 WHERE id = admin_id;

  -- Tables de transit laissées par une importation interrompue
  FOR t IN SELECT tablename FROM pg_tables WHERE schemaname = 'public'
           AND (tablename LIKE '\\_xl\\_%' OR tablename LIKE '\\_isis\\_%' OR tablename LIKE '\\_pmb\\_%')
  LOOP
    EXECUTE format('DROP TABLE %I', t);
  END LOOP;

  RAISE NOTICE 'Base remise à zéro. Compte conservé : %', garder;
END $$;

-- Catégories, emplacements et paramètres de référence
${seed}

SELECT
  (SELECT count(*) FROM users)           AS comptes,
  (SELECT string_agg(email, ', ') FROM users) AS compte_conserve,
  (SELECT count(*) FROM documents)       AS documents,
  (SELECT count(*) FROM document_copies) AS exemplaires,
  (SELECT count(*) FROM loans)           AS prets;
`;
fs.writeFileSync("/home/claude/remise-a-zero-neon.sql", sql);
console.log("ok");
