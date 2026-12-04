// Transforme une reprise PMB faite en local (scripts/import-pmb.js) en script SQL pour Neon.
//
//  1. Base Postgres de travail = même contenu que Neon (neon-init, catalogues déjà importés…)
//     puis : CREATE TABLE _map0 AS SELECT entite, base, pmb_id FROM pmb_import_map;
//  2. npm run import:pmb -- --mysql mysql://…/biblio        (sur cette base de travail)
//  3. node scripts/pmb-vers-sql-neon.mjs --base biblio --sortie pmb-iua-neon.sql
//
// Le script produit ne copie pas les identifiants : chaque ligne est rattachée par son numéro PMB
// (table pmb_import_map). Il complète donc une base Neon qui a déjà d'autres données, et peut être
// relancé sans créer de doublons. Lecteurs et exemplaires déjà présents (même email / matricule /
// code-barres) sont réutilisés, pas recréés.
import fs from "node:fs";
import pg from "pg";

const arg = (k, d) => {
  const i = process.argv.indexOf(k);
  return i > 0 ? process.argv[i + 1] : d;
};
const BASE = arg("--base", "biblio");
const OUT = arg("--sortie", "pmb-iua-neon.sql");
pg.types.setTypeParser(1114, (s) => s);
pg.types.setTypeParser(1082, (s) => s);
const client = new pg.Client({ connectionString: process.env.DATABASE_URL });
await client.connect();
const q = async (sql, p = []) => (await client.query(sql, p)).rows;

const hasSnap = (await q("SELECT to_regclass('_map0') AS t"))[0].t;
const fresh = (entite) =>
  q(
    `SELECT m.pmb_id, m.new_id FROM pmb_import_map m
     WHERE m.entite = ANY($1) AND m.base = $2
       ${hasSnap ? "AND NOT EXISTS (SELECT 1 FROM _map0 o WHERE o.entite = m.entite AND o.base = m.base AND o.pmb_id = m.pmb_id)" : ""}
     ORDER BY m.pmb_id`,
    [[].concat(entite), BASE]
  );

// Référence PMB d'une ligne déjà importée (n'importe quelle base : PMB, Excel, ISIS)
const refCache = new Map();
async function refOf(entites, newId) {
  if (newId === null || newId === undefined) return null;
  const k = `${entites}|${newId}`;
  if (!refCache.has(k)) {
    const r = await q(
      `SELECT entite, base, pmb_id FROM pmb_import_map WHERE entite = ANY($1) AND new_id = $2
       ORDER BY (base = $3) DESC, entite LIMIT 1`,
      [entites.split(","), newId, BASE]
    );
    refCache.set(k, r[0] || null);
  }
  return refCache.get(k);
}

const colTypes = async (table) =>
  Object.fromEntries(
    (await q(
      `SELECT a.attname AS column_name, format_type(a.atttypid, a.atttypmod) AS type
       FROM pg_attribute a
       WHERE a.attrelid = $1::regclass AND a.attnum > 0 AND NOT a.attisdropped ORDER BY a.attnum`,
      [table]
    )).map((r) => [r.column_name, r.type])
  );

const lit = (v) => {
  if (v === null || v === undefined) return "NULL";
  if (typeof v === "number" || typeof v === "bigint") return String(v);
  if (typeof v === "boolean") return v ? "true" : "false";
  if (v instanceof Date) return `'${v.toISOString().replace("T", " ").slice(0, 19)}'`;
  return `'${String(v).replace(/'/g, "''")}'`;
};

const out = [];
const add = (s) => out.push(s);

/**
 * Une entité PMB → une table de l'appli.
 *  fks : colonne → entités PMB possibles de la cible ; match : SQL pour réutiliser une ligne existante.
 */
async function entity({ entite, table, fks = {}, exclude = [], match = null, after = "" }) {
  const rows = await fresh(entite);
  if (!rows.length) return 0;
  const types = await colTypes(table);
  const dataCols = Object.keys(types).filter((c) => c !== "id" && !(c in fks) && !exclude.includes(c));
  const data = await q(`SELECT * FROM ${table} WHERE id = ANY($1)`, [rows.map((r) => r.new_id)]);
  const byId = new Map(data.map((d) => [Number(d.id), d]));
  const stage = `_pmb_${table}`;

  const fkCols = Object.keys(fks).flatMap((c) => [`${c}_entite text`, `${c}_base text`, `${c}_pmb integer`]);
  add(`\n-- ---------------------------------------------------------------- ${table} (${rows.length})`);
  add(`DROP TABLE IF EXISTS ${stage};`);
  add(`CREATE TABLE ${stage} (pmb_id integer PRIMARY KEY, entite text, ${[...dataCols.map((c) => `${c} ${types[c]}`), ...fkCols].join(", ")}, new_id integer, cree smallint DEFAULT 0);`);
  const values = [];
  for (const r of rows) {
    const d = byId.get(Number(r.new_id));
    if (!d) continue;
    const ent = (await q("SELECT entite FROM pmb_import_map WHERE base = $1 AND new_id = $2 AND entite = ANY($3) AND pmb_id = $4", [BASE, r.new_id, [].concat(entite), r.pmb_id]))[0]?.entite;
    const refs = [];
    for (const [c, ents] of Object.entries(fks)) {
      const ref = await refOf(ents, d[c]);
      refs.push(lit(ref?.entite), lit(ref?.base), lit(ref?.pmb_id));
    }
    values.push(`(${[lit(r.pmb_id), lit(ent), ...dataCols.map((c) => lit(d[c])), ...refs].join(", ")})`);
  }
  for (let i = 0; i < values.length; i += 200) {
    add(`INSERT INTO ${stage} (pmb_id, entite, ${[...dataCols, ...Object.keys(fks).flatMap((c) => [`${c}_entite`, `${c}_base`, `${c}_pmb`])].join(", ")}) VALUES\n${values.slice(i, i + 200).join(",\n")};`);
  }
  // Déjà importé lors d'un passage précédent
  add(`UPDATE ${stage} x SET new_id = m.new_id FROM pmb_import_map m WHERE m.entite = x.entite AND m.base = '${BASE}' AND m.pmb_id = x.pmb_id;`);
  // Déjà présent dans l'appli sous une autre forme (même email, même code-barres…)
  if (match) add(`UPDATE ${stage} x SET new_id = (${match}) WHERE x.new_id IS NULL;`);
  add(`UPDATE ${stage} SET new_id = nextval(pg_get_serial_sequence('${table}', 'id')), cree = 1 WHERE new_id IS NULL;`);
  const fkSql = Object.keys(fks).map((c) => `(SELECT m.new_id FROM pmb_import_map m WHERE m.entite = x.${c}_entite AND m.base = x.${c}_base AND m.pmb_id = x.${c}_pmb)`);
  add(`INSERT INTO ${table} (id, ${[...dataCols, ...Object.keys(fks)].join(", ")})
SELECT x.new_id, ${[...dataCols.map((c) => `x.${c}`), ...fkSql].join(", ")} FROM ${stage} x WHERE x.cree = 1
  ${Object.keys(fks).map((c) => `AND (x.${c}_pmb IS NULL OR ${fkSql[Object.keys(fks).indexOf(c)]} IS NOT NULL)`).join(" ")}
ORDER BY x.pmb_id;`);
  add(`INSERT INTO pmb_import_map (entite, base, pmb_id, new_id)
SELECT x.entite, '${BASE}', x.pmb_id, x.new_id FROM ${stage} x WHERE x.cree = 0 OR EXISTS (SELECT 1 FROM ${table} t WHERE t.id = x.new_id)
ON CONFLICT (entite, base, pmb_id) DO NOTHING;`);
  if (after) add(after);
  add(`DROP TABLE ${stage};`);
  return values.length;
}

const counts = {};
// Notices et numéros de revues
counts.documents = await entity({ entite: ["notice", "bulletin"], table: "documents", exclude: ["fichier_numerique"] });
// Lecteurs (réutilisés s'ils existent déjà avec le même email ou le même matricule)
counts.users = await entity({
  entite: "lecteur",
  table: "users",
  match: "SELECT u.id FROM users u WHERE lower(u.email) = lower(x.email) OR (x.matricule <> '' AND u.matricule = x.matricule) ORDER BY u.id LIMIT 1",
});
// Exemplaires (réutilisés si le code-barres existe déjà)
counts.copies = await entity({
  entite: "exemplaire",
  table: "document_copies",
  fks: { document_id: "notice,bulletin" },
  match: "SELECT c.id FROM document_copies c WHERE c.code_barre = x.code_barre",
});
// Prêts en cours et historique
counts.loans = await entity({
  entite: ["pret", "pret_archive"],
  table: "loans",
  fks: { user_id: "lecteur", document_id: "notice,bulletin", copy_id: "exemplaire" },
  exclude: ["remis_par", "recu_par"],
  after: `-- Exemplaires sortis : statut « emprunté »
UPDATE document_copies c SET statut = 'emprunte' WHERE c.id IN (SELECT copy_id FROM loans WHERE statut IN ('en_cours','en_retard') AND copy_id IS NOT NULL);`,
});
counts.reservations = await entity({
  entite: "resa",
  table: "reservations",
  fks: { user_id: "lecteur", document_id: "notice,bulletin", copy_id: "exemplaire" },
});

// Référentiels utilisés par les nouveaux documents
const refs = await q(
  `SELECT DISTINCT d.categorie, d.editeur, d.localisation FROM documents d
   WHERE d.id IN (SELECT new_id FROM pmb_import_map m WHERE m.base = $1 AND m.entite IN ('notice','bulletin')
     ${hasSnap ? "AND NOT EXISTS (SELECT 1 FROM _map0 o WHERE o.entite = m.entite AND o.base = m.base AND o.pmb_id = m.pmb_id)" : ""})`,
  [BASE]
);
const names = (k) => [...new Set(refs.map((r) => r[k]).filter(Boolean))];
const refSql = [
  ["categories", names("categorie")],
  ["publishers", names("editeur")],
  ["locations", names("localisation")],
]
  .filter(([, n]) => n.length)
  .map(([t, n]) => `INSERT INTO ${t} (nom) VALUES ${n.map((x) => `(${lit(x)})`).join(", ")} ON CONFLICT (nom) DO NOTHING;`)
  .join("\n");

const schema = fs.readFileSync("db/schema.sql", "utf8").replaceAll("__APP_TIMEZONE__", process.env.APP_TIMEZONE || "Africa/Abidjan");
const sql = `-- =====================================================================
--  Bibliothèque IUA : reprise de l'ancienne base PMB « ${BASE} »
--  ${counts.documents} notice(s)/numéro(s), ${counts.copies} exemplaire(s), ${counts.users} lecteur(s),
--  ${counts.loans} prêt(s), ${counts.reservations} réservation(s).
--  À coller dans le SQL Editor de console.neon.tech, puis « Run ». Relançable sans doublon.
--  Généré le ${new Date().toISOString().slice(0, 10)}.
-- =====================================================================

${schema}

BEGIN;
${refSql}
${out.join("\n")}

-- Disponibilité des livres concernés
UPDATE documents d SET disponible = CASE WHEN EXISTS (
  SELECT 1 FROM document_copies c WHERE c.document_id = d.id AND c.statut = 'disponible') THEN 1 ELSE 0 END
WHERE d.id IN (SELECT new_id FROM pmb_import_map WHERE base = '${BASE}' AND entite IN ('notice','bulletin'));

COMMIT;

SELECT entite, count(*) AS lignes_reprises FROM pmb_import_map WHERE base = '${BASE}' GROUP BY entite ORDER BY entite;
`;
fs.writeFileSync(OUT, sql);
console.log(counts, `→ ${OUT} (${Math.round(sql.length / 1024)} Ko)`);
await client.end();
