// Génère db/mise-a-jour-neon.sql : met une base Neon existante au niveau de cette version
// (nouvelles colonnes, tables manquantes, réparation d'une base créée par un autre script).
//   node scripts/generer-maj-neon.mjs [fuseau]
import fs from "node:fs";
import crypto from "node:crypto";
import bcrypt from "bcryptjs";
const tz = process.argv[2] || "Africa/Abidjan";
const schema = fs.readFileSync("db/schema.sql", "utf8").replaceAll("__APP_TIMEZONE__", tz);
const seed = fs.readFileSync("db/seed.sql", "utf8");
const pass = crypto.randomBytes(9).toString("base64url") + "7a";
const hash = bcrypt.hashSync(pass, 10);
const out = `-- =====================================================================
--  Bibliothèque IUA : mise à jour de la base Neon (version 3)
--  À coller en entier dans le SQL Editor de console.neon.tech, puis « Run ».
--  Sans danger : ne supprime rien, peut être relancé.
--   - ajoute les colonnes de cette version (classe, dépôt signalé, sessions…)
--   - répare une base créée par un autre script (colonnes ou tables manquantes)
--   - crée un compte administrateur SEULEMENT s'il n'en existe aucun :
--       iuapmb@iua.ci / ${pass}   (à changer aussitôt)
--  Généré le ${new Date().toISOString().slice(0, 10)}.
-- =====================================================================

${schema}

${seed}

INSERT INTO users (nom, email, mot_de_passe, role)
SELECT 'Administrateur IUA', 'iuapmb@iua.ci', '${hash}', 'admin'
WHERE NOT EXISTS (SELECT 1 FROM users WHERE role = 'admin')
ON CONFLICT ((lower(email))) DO NOTHING;

SELECT
  (SELECT count(*) FROM users WHERE role = 'admin')          AS administrateurs,
  (SELECT count(*) FROM users WHERE role = 'bibliothecaire') AS bibliothecaires,
  (SELECT count(*) FROM documents)                           AS documents,
  (SELECT count(*) FROM document_copies)                     AS exemplaires;
`;
fs.writeFileSync("/home/claude/mise-a-jour-neon-v3.sql", out);
console.log(pass);
