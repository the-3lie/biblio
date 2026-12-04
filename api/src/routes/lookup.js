// Recherche sur Internet pour aider au catalogage :
//  - /lookup/livre      : à partir de l'ISBN ou du titre (+ auteur), récupère résumé, éditeur, année,
//                         pages, couverture… sur Google Books puis Open Library.
//  - /lookup/editeurs   : éditeurs de la base + éditeurs du monde entier (Wikidata) pendant la frappe.
// Les résultats sont des propositions : le bibliothécaire les vérifie avant d'enregistrer.
import { Router } from "express";
import { db } from "../db.js";
import { ah, fail } from "../errors.js";
import { requirePermission, requireAdmin } from "../auth.js";
import { logActivity } from "../logger.js";

const r = Router();
const UA = "BibliothequeIUA/3.0 (catalogage; bibliotheque@iua.ci)";
const cache = new Map();

async function getJson(url, { timeout = 6000, headers = {} } = {}) {
  const hit = cache.get(url);
  if (hit && Date.now() - hit.at < 6 * 3600_000) return hit.data;
  const ctrl = new AbortController();
  const t = setTimeout(() => ctrl.abort(), timeout);
  try {
    const res = await fetch(url, { signal: ctrl.signal, headers: { "User-Agent": UA, Accept: "application/json", ...headers } });
    if (!res.ok) return null;
    const data = await res.json();
    if (cache.size > 500) cache.clear();
    cache.set(url, { at: Date.now(), data });
    return data;
  } catch {
    return null;
  } finally {
    clearTimeout(t);
  }
}

const clean = (v) => String(v ?? "").replace(/<[^>]+>/g, " ").replace(/\s+/g, " ").replace(/\s+([.,])/g, "$1").trim();
const isbnOf = (v) => String(v || "").replace(/[^0-9Xx]/g, "").toUpperCase();
const LANG = { fr: "Français", fre: "Français", fra: "Français", en: "Anglais", eng: "Anglais", es: "Espagnol", spa: "Espagnol", de: "Allemand", ger: "Allemand", pt: "Portugais", por: "Portugais", ar: "Arabe", ara: "Arabe" };
const norm = (s) => String(s || "").normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().replace(/[^a-z0-9]+/g, " ").trim();

// ---------------------------------------------------------------- Google Books
async function googleBooks({ isbn, titre, auteur }) {
  const key = process.env.GOOGLE_BOOKS_API_KEY ? `&key=${encodeURIComponent(process.env.GOOGLE_BOOKS_API_KEY)}` : "";
  const q = isbn ? `isbn:${isbn}` : [`intitle:${titre}`, auteur && `inauthor:${auteur}`].filter(Boolean).join("+");
  const data = await getJson(`https://www.googleapis.com/books/v1/volumes?q=${encodeURIComponent(q).replace(/%2B/g, "+")}&maxResults=5&printType=books${key}`);
  const items = data?.items || [];
  return items.map((it) => {
    const v = it.volumeInfo || {};
    const ids = v.industryIdentifiers || [];
    const isbn13 = ids.find((x) => x.type === "ISBN_13")?.identifier || ids.find((x) => x.type === "ISBN_10")?.identifier || "";
    return {
      source: "Google Books",
      titre: clean(v.title),
      sous_titre: clean(v.subtitle),
      auteur: (v.authors || []).join(", "),
      editeur: clean(v.publisher),
      annee: Number(String(v.publishedDate || "").slice(0, 4)) || null,
      isbn: isbn13,
      nb_pages: v.pageCount || null,
      langue: LANG[v.language] || "",
      resume: clean(v.description),
      couverture: (v.imageLinks?.thumbnail || v.imageLinks?.smallThumbnail || "").replace(/^http:/, "https:"),
      mots_cles: (v.categories || []).join(", "),
    };
  });
}

// ---------------------------------------------------------------- Open Library
async function openLibrary({ isbn, titre, auteur }) {
  const fields = "key,title,subtitle,author_name,publisher,first_publish_year,isbn,number_of_pages_median,cover_i,language,subject";
  const url = isbn
    ? `https://openlibrary.org/search.json?isbn=${isbn}&limit=3&fields=${fields}`
    : `https://openlibrary.org/search.json?title=${encodeURIComponent(titre)}${auteur ? `&author=${encodeURIComponent(auteur)}` : ""}&limit=3&fields=${fields}`;
  const data = await getJson(url);
  const docs = data?.docs || [];
  const out = [];
  for (const d of docs) {
    // Le résumé est sur la fiche de l'œuvre
    const work = d.key ? await getJson(`https://openlibrary.org${d.key}.json`, { timeout: 4000 }) : null;
    const desc = typeof work?.description === "string" ? work.description : work?.description?.value || "";
    out.push({
      source: "Open Library",
      titre: clean(d.title),
      sous_titre: clean(d.subtitle),
      auteur: (d.author_name || []).join(", "),
      editeur: clean((d.publisher || [])[0]),
      annee: d.first_publish_year || null,
      isbn: (d.isbn || []).find((x) => x.length === 13) || (d.isbn || [])[0] || "",
      nb_pages: d.number_of_pages_median || null,
      langue: LANG[(d.language || [])[0]] || "",
      resume: clean(desc),
      couverture: d.cover_i ? `https://covers.openlibrary.org/b/id/${d.cover_i}-M.jpg` : "",
      mots_cles: (d.subject || []).slice(0, 6).join(", "),
    });
  }
  return out;
}

/** Choisit la meilleure fiche : même ISBN, puis titre le plus proche, puis celle qui a un résumé. */
function best(candidates, { isbn, titre }) {
  const t = norm(titre);
  const score = (c) =>
    (isbn && isbnOf(c.isbn) === isbn ? 100 : 0) +
    (t && norm(c.titre) === t ? 40 : t && norm(c.titre).includes(t) ? 20 : 0) +
    (c.resume ? 15 + Math.min(10, c.resume.length / 100) : 0) +
    (c.editeur ? 3 : 0) + (c.nb_pages ? 2 : 0);
  return [...candidates].sort((a, b) => score(b) - score(a))[0] || null;
}

r.get("/lookup/livre", ah(async (req, res) => {
  requirePermission(req, "catalogue");
  const isbn = isbnOf(req.query.isbn);
  const titre = clean(req.query.titre).slice(0, 200);
  const auteur = clean(req.query.auteur).slice(0, 100);
  if (!isbn && titre.length < 3) fail("Indiquez l'ISBN ou au moins 3 lettres du titre.");
  const params = { isbn: isbn.length === 10 || isbn.length === 13 ? isbn : "", titre, auteur };
  if (!params.isbn && !titre) fail("ISBN invalide (10 ou 13 chiffres).");

  let candidates = await googleBooks(params);
  // Pas de résumé chez Google : on complète avec Open Library
  if (!candidates.some((c) => c.resume)) candidates = candidates.concat(await openLibrary(params));
  // Recherche par ISBN infructueuse : on retente par le titre
  if (!candidates.length && params.isbn && titre) candidates = (await googleBooks({ titre, auteur })).concat(await openLibrary({ titre, auteur }));

  const pick = best(candidates, params);
  if (!pick) return res.json({ trouve: false });
  // Résumé manquant sur la meilleure fiche : on prend celui d'une autre fiche du même livre
  if (!pick.resume) {
    const other = candidates.find((c) => c.resume && norm(c.titre) === norm(pick.titre));
    if (other) Object.assign(pick, { resume: other.resume, source: `${pick.source} + ${other.source}` });
  }
  res.json({ trouve: true, ...pick, resume: pick.resume.slice(0, 4000) });
}));

// ---------------------------------------------------------------- Éditeurs
// Classe Wikidata « maison d'édition » (Q2085381) et ses sous-classes (éditeur de livres, presses universitaires…)
function wikidataQuery(q) {
  const s = q.replace(/["\\]/g, " ");
  return `SELECT ?item ?itemLabel ?countryLabel ?cityLabel ?site WHERE {
  SERVICE wikibase:mwapi { bd:serviceParam wikibase:endpoint "www.wikidata.org"; wikibase:api "EntitySearch";
    mwapi:search "${s}"; mwapi:language "fr". ?item wikibase:apiOutputItem mwapi:item. }
  ?item wdt:P31/wdt:P279* wd:Q2085381.
  OPTIONAL { ?item wdt:P17 ?country. }
  OPTIONAL { ?item wdt:P159 ?city. }
  OPTIONAL { ?item wdt:P856 ?site. }
  SERVICE wikibase:label { bd:serviceParam wikibase:language "fr,en". }
} LIMIT 15`;
}

r.get("/lookup/editeurs", ah(async (req, res) => {
  requirePermission(req, "catalogue");
  const q = clean(req.query.q).slice(0, 80);
  if (q.length < 2) return res.json([]);
  const locaux = await db.all(
    `SELECT id, nom, ville, pays, site_web, adresse1, adresse2, code_postal, wikidata FROM publishers
     WHERE f_unaccent(nom) LIKE f_unaccent(?) ORDER BY (f_unaccent(nom) LIKE f_unaccent(?)) DESC, nom LIMIT 12`,
    [`%${q}%`, `${q}%`]
  );
  const results = locaux.map((p) => ({ ...p, origine: "base" }));
  if (results.length < 6 && req.query.monde !== "0") {
    const data = await getJson(`https://query.wikidata.org/sparql?format=json&query=${encodeURIComponent(wikidataQuery(q))}`, {
      timeout: 5000,
      headers: { Accept: "application/sparql-results+json" },
    });
    const seen = new Set(results.map((p) => norm(p.nom)));
    const byItem = new Map();
    for (const b of data?.results?.bindings || []) {
      const id = b.item.value.split("/").pop();
      if (!byItem.has(id)) byItem.set(id, b);
    }
    for (const [id, b] of byItem) {
      const nom = b.itemLabel?.value || "";
      if (!nom || /^Q\d+$/.test(nom) || seen.has(norm(nom))) continue;
      seen.add(norm(nom));
      results.push({
        id: null, nom, wikidata: id, origine: "monde",
        ville: b.cityLabel?.value && !/^Q\d+$/.test(b.cityLabel.value) ? b.cityLabel.value : "",
        pays: b.countryLabel?.value && !/^Q\d+$/.test(b.countryLabel.value) ? b.countryLabel.value : "",
        site_web: b.site?.value || "",
      });
    }
  }
  res.json(results.slice(0, 15));
}));

// ---------------------------------------------------------------- Répertoire mondial des éditeurs
// L'administrateur remplit la table des éditeurs avec ceux de Wikidata, pays par pays
// (francophonie et Afrique d'abord, puis les grands pays d'édition). Lancé en tâche de fond.
const PAYS = [
  ["Q1008", "Côte d'Ivoire"], ["Q142", "France"], ["Q1041", "Sénégal"], ["Q1009", "Cameroun"], ["Q965", "Burkina Faso"],
  ["Q912", "Mali"], ["Q962", "Bénin"], ["Q945", "Togo"], ["Q1032", "Niger"], ["Q1006", "Guinée"], ["Q1000", "Gabon"],
  ["Q971", "Congo"], ["Q974", "RD Congo"], ["Q1019", "Madagascar"], ["Q1028", "Maroc"], ["Q262", "Algérie"], ["Q948", "Tunisie"],
  ["Q31", "Belgique"], ["Q39", "Suisse"], ["Q16", "Canada"], ["Q1033", "Nigeria"], ["Q117", "Ghana"],
  ["Q145", "Royaume-Uni"], ["Q30", "États-Unis"], ["Q183", "Allemagne"], ["Q29", "Espagne"], ["Q38", "Italie"],
];
let job = { running: false, done: 0, total: PAYS.length, ajoutes: 0, pays: "", erreurs: [], fin: null };

async function importWorld(req) {
  job = { running: true, done: 0, total: PAYS.length, ajoutes: 0, pays: "", erreurs: [], fin: null };
  for (const [qid, nomPays] of PAYS) {
    job.pays = nomPays;
    const query = `SELECT ?item ?itemLabel ?cityLabel ?site WHERE {
  ?item wdt:P31/wdt:P279* wd:Q2085381; wdt:P17 wd:${qid}.
  OPTIONAL { ?item wdt:P159 ?city. }
  OPTIONAL { ?item wdt:P856 ?site. }
  SERVICE wikibase:label { bd:serviceParam wikibase:language "fr,en". }
} LIMIT 20000`;
    const data = await getJson(`https://query.wikidata.org/sparql?format=json&query=${encodeURIComponent(query)}`, {
      timeout: 90_000,
      headers: { Accept: "application/sparql-results+json" },
    });
    if (!data) job.erreurs.push(nomPays);
    const rows = new Map();
    for (const b of data?.results?.bindings || []) {
      const nom = (b.itemLabel?.value || "").trim().slice(0, 255);
      if (!nom || /^Q\d+$/.test(nom) || rows.has(nom.toLowerCase())) continue;
      const ville = b.cityLabel?.value && !/^Q\d+$/.test(b.cityLabel.value) ? b.cityLabel.value.slice(0, 100) : null;
      const site = /^https?:\/\//.test(b.site?.value || "") ? b.site.value.slice(0, 255) : null;
      rows.set(nom.toLowerCase(), [nom, ville, nomPays, site, b.item.value.split("/").pop()]);
    }
    const list = [...rows.values()];
    for (let i = 0; i < list.length; i += 500) {
      const part = list.slice(i, i + 500);
      const n = await db.run(
        `INSERT INTO publishers (nom, ville, pays, site_web, wikidata) VALUES ${part.map(() => "(?, ?, ?, ?, ?)").join(", ")} ON CONFLICT (nom) DO NOTHING`,
        part.flat()
      );
      job.ajoutes += n;
    }
    job.done++;
    cache.clear();
  }
  job.running = false;
  job.fin = new Date().toISOString();
  await logActivity(db, req, `Répertoire mondial des éditeurs : ${job.ajoutes} éditeur(s) ajouté(s)`, { cibleType: "publishers" }).catch(() => {});
}

r.post("/lookup/editeurs/import-monde", ah(async (req, res) => {
  requireAdmin(req);
  if (!job.running) importWorld({ ...req, user: req.user }).catch((e) => { job.running = false; job.erreurs.push(String(e.message || e)); });
  res.json(job);
}));
r.get("/lookup/editeurs/import-monde", ah(async (req, res) => {
  requireAdmin(req);
  res.json({ ...job, en_base: await db.val("SELECT COUNT(*) FROM publishers") });
}));

export default r;
