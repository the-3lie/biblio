#!/usr/bin/env python3
"""
Convertit l'export Excel du catalogue PMB (livres_bibliotheque.xlsx) en script SQL
à coller dans le SQL Editor de Neon.

  python3 -I scripts/excel-vers-sql-neon.py livres_bibliotheque.xlsx catalogue-iua-neon.sql

Le script produit :
  - crée les tables si besoin (schema.sql + seed.sql) ;
  - ajoute les notices, exemplaires, auteurs, éditeurs, catégories, sections ;
  - recopie les mémoires et thèses dans l'onglet « Mémoires » ;
  - peut être relancé sans doublon (suivi par pmb_import_map, base « biblio »),
    et reste compatible avec un import ultérieur par scripts/import-pmb.js.
"""
import datetime as dt
import pathlib
import re
import sys

import openpyxl

API = pathlib.Path(__file__).resolve().parent.parent
TZ = "Africa/Abidjan"
BASE = "biblio"

src, dest = sys.argv[1], sys.argv[2]
wb = openpyxl.load_workbook(src, data_only=True)

# La feuille « Livres » a une colonne vide après « Format » : les en-têtes sont décalés
# d'un cran à partir de la 13e colonne. On lit donc par position.
C = dict(notice=0, titre=1, sous_titre=2, auteurs=3, autres=4, editeur=5, editeur2=6, annee=7, isbn=8,
         pages=9, illus=10, format=11, collection=13, num_coll=14, edition=15, dewey=16, categorie=17,
         mots_cles=18, langue=19, resume=20, notes=21, contenu=22, prix=23, lien=24, type=25,
         saisie=26, modif=27, nb_ex=28, cotes=29, codes=30)

livres = [r for r in list(wb["Livres"].iter_rows(values_only=True))[1:] if r and r[0] is not None]
ex_rows = list(wb["Exemplaires"].iter_rows(values_only=True))
EH = ex_rows[0]
exemplaires = [dict(zip(EH, r)) for r in ex_rows[1:] if r and r[1] is not None]


def s(v):
    if v is None:
        return None
    v = re.sub(r"\s+", " ", str(v)).strip()
    return v or None


def cut(v, n):
    return v[:n] if v else v


def split_list(v):
    return [x for x in (s(p) for p in re.split(r"\s*;\s*", str(v or ""))) if x]


def esc(v):
    if v is None:
        return "NULL"
    if isinstance(v, bool):
        return "1" if v else "0"
    if isinstance(v, (int, float)):
        return str(v)
    if isinstance(v, dt.datetime):
        return "'" + v.strftime("%Y-%m-%d %H:%M:%S") + "'"
    return "'" + str(v).replace("'", "''") + "'"


def date_of(v):
    if isinstance(v, dt.datetime):
        return v.replace(microsecond=0)
    m = re.match(r"(\d{4}-\d{2}-\d{2})(?:[ T](\d{2}:\d{2}(?::\d{2})?))?", str(v or ""))
    if not m:
        return None
    return dt.datetime.fromisoformat(m.group(1) + " " + (m.group(2) or "00:00:00"))


def year_of(v):
    m = re.fullmatch(r"\s*(1[5-9]\d\d|20\d\d)(?:\s*[-/]\s*(?:1[5-9]|20)\d\d)?\s*", str(v or ""))
    return int(m.group(1)) if m else None


def pages_of(v):
    nums = [int(n) for n in re.findall(r"(\d+)\s*p\b", str(v or ""), re.I)]
    if not nums:
        nums = [int(n) for n in re.findall(r"\d+", str(v or ""))]
        nums = [n for n in nums if n > 4]
    return max(nums) if nums else None


LANGUES = {"fre": "Français", "eng": "Anglais", "spa": "Espagnol", "ger": "Allemand", "ara": "Arabe", "por": "Portugais"}
PALETTE = ["#101B33", "#1F4E79", "#7A2E2E", "#2E5E4E", "#5B3A7A", "#8A5A00", "#3D4F5C", "#6B2D5C"]


def type_of(cat):
    c = (cat or "").lower()
    if "mémoire" in c or "memoire" in c:
        return "memoire"
    if "thèse" in c or "these" in c:
        return "these"
    if "revue" in c or "périodique" in c:
        return "revue"
    return "livre"


def filiere_of(notes, section):
    m = re.search(r"Master\s*(?:II|2)?\s*[-–:]?\s*(?:en\s+)?([^.]+)", notes or "", re.I)
    if not m:
        m = re.search(r"fin\s+de?\s*cycle\s*[-–.]\s*(?!Master)([^.]+)", notes or "", re.I)
    if m:
        f = m.group(1).strip(" -–")
        if f and not re.match(r"annexe|bibliogr", f, re.I):
            return cut(f[:1].upper() + f[1:], 150)
    if section and section != "Mémoires":
        return section
    return "Non précisée"


def cycle_of(kind, notes):
    if kind == "these" or re.search(r"doctora|th[èe]se", notes or "", re.I):
        return "Doctorat"
    if re.search(r"licence", notes or "", re.I):
        return "Licence"
    return "Master"


# ---------------------------------------------------------------- Exemplaires par code-barres
copy_by_code = {s(e["Code-barres"]): e for e in exemplaires}
notice_rows, copy_rows = [], []
authors, publishers, categories, locations = set(), set(), set(), set()
anomalies = []
linked = set()

for r in livres:
    pid = int(r[C["notice"]])
    titre = s(r[C["titre"]]) or "Sans titre"
    st = s(r[C["sous_titre"]])
    if st:
        titre = f"{titre} : {st}"
    noms = split_list(r[C["auteurs"]])
    auteur = cut(", ".join(noms), 255) or "Anonyme"
    for n in noms:
        authors.add(cut(n, 255))
    editeur = s(r[C["editeur"]])
    if editeur and not re.search(r"[A-Za-zÀ-ÿ]", editeur):
        editeur = None
    if editeur:
        publishers.add(cut(editeur, 255))
    annee = year_of(r[C["annee"]])
    if r[C["annee"]] and annee is None:
        anomalies.append(f"notice {pid} : année « {r[C['annee']]} » illisible, laissée vide")
    cat = s(r[C["categorie"]]) or "Non classé"
    cat = cut(cat[:1].upper() + cat[1:].lower() if cat.isupper() else cat, 100)
    categories.add(cat)
    kind = type_of(cat)
    codes = split_list(r[C["codes"]])
    cotes = split_list(r[C["cotes"]])
    copies = [copy_by_code[c] for c in codes if c in copy_by_code]
    for c in codes:
        if c not in copy_by_code:
            anomalies.append(f"notice {pid} : code-barres {c} absent de la feuille Exemplaires")
    section = s(copies[0]["Section"]) if copies else None
    lieu = s(copies[0]["Localisation"]) if copies else None
    localisation = cut(" — ".join(x for x in (lieu or "Bibliothèque principale", section) if x), 100)
    locations.add(localisation)
    notes = s(r[C["notes"]])
    resume = s(r[C["resume"]])
    extra = [x for x in (s(r[C["contenu"]]), notes) if x]
    if extra and kind == "livre":
        resume = "\n\n".join([x for x in (resume, *extra) if x])
    langue = LANGUES.get((s(r[C["langue"]]) or "fre").lower()[:3], s(r[C["langue"]]) or "Français")
    date_ajout = date_of(r[C["saisie"]]) or date_of(r[C["modif"]]) or (copies[0]["Date d'enregistrement"] if copies else None)
    notice_rows.append(dict(
        pmb_id=pid, titre=cut(titre, 255), isbn=cut(s(r[C["isbn"]]), 50), auteur=auteur, editeur=cut(editeur, 255),
        annee=annee, langue=cut(langue, 50), categorie=cat, cote=cut(cotes[0] if cotes else None, 50),
        localisation=localisation, resume=resume, mots_cles=cut(s(r[C["mots_cles"]]), 255),
        couleur=PALETTE[pid % len(PALETTE)], type_document=kind, nb_pages=pages_of(r[C["pages"]]),
        date_ajout=date_ajout or dt.datetime.now().replace(microsecond=0),
        filiere=filiere_of(notes, section) if kind in ("memoire", "these") else None,
        cycle=cycle_of(kind, notes) if kind in ("memoire", "these") else None,
    ))
    for i, e in enumerate(copies, 1):
        code = s(e["Code-barres"])
        linked.add(code)
        copy_rows.append(dict(pmb_id=int(e["N° exemplaire"]), code_barre=cut(code, 100), notice=pid, numero=i,
                              date=e["Date d'enregistrement"] if isinstance(e["Date d'enregistrement"], dt.datetime) else None))

# Exemplaires sans notice : rattachés à la notice qui porte la même cote, s'il n'y en a qu'une.
by_cote = {}
for n in notice_rows:
    if n["cote"]:
        by_cote.setdefault(n["cote"].upper(), []).append(n["pmb_id"])
orphelins = []
for e in exemplaires:
    code = s(e["Code-barres"])
    if code in linked:
        continue
    cands = by_cote.get((s(e["Cote"]) or "").upper(), [])
    if len(cands) == 1:
        rang = 1 + sum(1 for c in copy_rows if c["notice"] == cands[0])
        copy_rows.append(dict(pmb_id=int(e["N° exemplaire"]), code_barre=code, notice=cands[0], numero=rang,
                              date=e["Date d'enregistrement"] if isinstance(e["Date d'enregistrement"], dt.datetime) else None))
        anomalies.append(f"exemplaire {code} (cote {s(e['Cote'])}) sans notice : rattaché à la notice {cands[0]} de même cote")
    else:
        orphelins.append(e)
        anomalies.append(f"exemplaire {code} (cote {s(e['Cote'])}, section {s(e['Section'])}) sans notice ni cote unique : non importé")

# ---------------------------------------------------------------- Écriture du SQL
schema = (API / "db/schema.sql").read_text(encoding="utf-8").replace("__APP_TIMEZONE__", TZ)
seed = (API / "db/seed.sql").read_text(encoding="utf-8")


def values(rows, cols, chunk=100):
    out = []
    for i in range(0, len(rows), chunk):
        part = rows[i:i + chunk]
        out.append(",\n".join("(" + ", ".join(esc(row[c]) for c in cols) + ")" for row in part))
    return out


ncols = ["pmb_id", "titre", "isbn", "auteur", "editeur", "annee", "langue", "categorie", "cote", "localisation",
         "resume", "mots_cles", "couleur", "type_document", "nb_pages", "date_ajout", "filiere", "cycle"]
ccols = ["pmb_id", "code_barre", "notice", "numero", "date"]

sql = [f"""-- =====================================================================
--  PMB IUA : catalogue de la bibliothèque (export Excel de PMB, base « {BASE} »)
--  {len(notice_rows)} notices, {len(copy_rows)} exemplaires.
--  À coller en entier dans le SQL Editor de console.neon.tech, puis « Run ».
--  Peut être relancé sans créer de doublons.
--  Généré le {dt.date.today().isoformat()}.
-- =====================================================================

-- ---------------------------------------------------------------- Tables (sans effet si elles existent déjà)
{schema}

{seed}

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
"""]
for chunk in values(notice_rows, ncols):
    sql.append(f"INSERT INTO _xl_notices ({', '.join(ncols)}) VALUES\n{chunk};\n")
for chunk in values(copy_rows, ccols):
    sql.append(f"INSERT INTO _xl_copies ({', '.join(ccols)}) VALUES\n{chunk};\n")


def ref_insert(table, names):
    names = sorted(n for n in names if n)
    if not names:
        return ""
    return f"INSERT INTO {table} (nom) VALUES\n" + ",\n".join(f"({esc(n)})" for n in names) + "\nON CONFLICT (nom) DO NOTHING;\n"


sql.append("\n-- ---------------------------------------------------------------- Référentiels\n")
sql.append(ref_insert("categories", categories))
sql.append(ref_insert("authors", authors))
sql.append(ref_insert("publishers", publishers))
sql.append(ref_insert("locations", locations))

sql.append(f"""
-- ---------------------------------------------------------------- Notices → documents
UPDATE _xl_notices x SET new_id = nextval(pg_get_serial_sequence('documents', 'id'))
WHERE NOT EXISTS (SELECT 1 FROM pmb_import_map m WHERE m.entite = 'notice' AND m.base = '{BASE}' AND m.pmb_id = x.pmb_id);

INSERT INTO documents (id, titre, isbn, auteur, editeur, annee, langue, categorie, cote, localisation, resume, mots_cles,
                       couleur, type_document, nb_pages, date_ajout, disponible)
SELECT new_id, titre, isbn, auteur, editeur, annee, langue, categorie, cote, localisation, resume, mots_cles,
       couleur, type_document, nb_pages, date_ajout, 0
FROM _xl_notices WHERE new_id IS NOT NULL ORDER BY pmb_id;

INSERT INTO pmb_import_map (entite, base, pmb_id, new_id)
SELECT 'notice', '{BASE}', pmb_id, new_id FROM _xl_notices WHERE new_id IS NOT NULL;

-- ---------------------------------------------------------------- Exemplaires
INSERT INTO document_copies (document_id, code_barre, numero_exemplaire, etat, statut, date_acquisition)
SELECT m.new_id, x.code_barre, x.numero, 'bon', 'disponible', COALESCE(x.date, app_now())
FROM _xl_copies x
JOIN pmb_import_map m ON m.entite = 'notice' AND m.base = '{BASE}' AND m.pmb_id = x.notice
WHERE NOT EXISTS (SELECT 1 FROM pmb_import_map e WHERE e.entite = 'exemplaire' AND e.base = '{BASE}' AND e.pmb_id = x.pmb_id)
ORDER BY x.pmb_id
ON CONFLICT (code_barre) DO NOTHING;

INSERT INTO pmb_import_map (entite, base, pmb_id, new_id)
SELECT 'exemplaire', '{BASE}', x.pmb_id, c.id
FROM _xl_copies x JOIN document_copies c ON c.code_barre = x.code_barre
ON CONFLICT (entite, base, pmb_id) DO NOTHING;

-- ---------------------------------------------------------------- Mémoires et thèses : aussi dans l'onglet « Mémoires »
INSERT INTO digital_resources (document_id, titre, auteur, filiere, cycle, annee_academique, session_soutenance,
                               note_mention, resume, mots_cles, telechargeable)
SELECT m.new_id, x.titre, x.auteur, x.filiere, x.cycle, COALESCE(x.annee::text, ''), '', '', COALESCE(x.resume, ''),
       COALESCE(x.mots_cles, ''), 1
FROM _xl_notices x
JOIN pmb_import_map m ON m.entite = 'notice' AND m.base = '{BASE}' AND m.pmb_id = x.pmb_id
WHERE x.type_document IN ('memoire', 'these')
  AND NOT EXISTS (SELECT 1 FROM digital_resources r WHERE r.document_id = m.new_id)
ORDER BY x.pmb_id;

INSERT INTO pmb_import_map (entite, base, pmb_id, new_id)
SELECT 'memoire', '{BASE}', r.document_id, r.id
FROM digital_resources r
JOIN pmb_import_map m ON m.entite = 'notice' AND m.base = '{BASE}' AND m.new_id = r.document_id
ON CONFLICT (entite, base, pmb_id) DO NOTHING;

-- ---------------------------------------------------------------- Disponibilité
UPDATE documents d SET disponible = CASE WHEN EXISTS (
  SELECT 1 FROM document_copies c WHERE c.document_id = d.id AND c.statut = 'disponible') THEN 1 ELSE 0 END
WHERE d.id IN (SELECT new_id FROM pmb_import_map WHERE entite = 'notice' AND base = '{BASE}');

DROP TABLE _xl_notices;
DROP TABLE _xl_copies;

COMMIT;

-- ---------------------------------------------------------------- Vérification
SELECT
  (SELECT count(*) FROM pmb_import_map WHERE entite = 'notice' AND base = '{BASE}')     AS notices_importees,
  (SELECT count(*) FROM pmb_import_map WHERE entite = 'exemplaire' AND base = '{BASE}') AS exemplaires_importes,
  (SELECT count(*) FROM pmb_import_map WHERE entite = 'memoire' AND base = '{BASE}')    AS memoires,
  (SELECT count(*) FROM documents)                                                     AS documents_au_total;
""")

pathlib.Path(dest).write_text("".join(sql), encoding="utf-8")
print(f"notices={len(notice_rows)} exemplaires={len(copy_rows)} auteurs={len(authors)} editeurs={len(publishers)} "
      f"categories={len(categories)} sections={len(locations)} memoires={sum(1 for n in notice_rows if n['type_document'] in ('memoire','these'))}")
print(f"taille={pathlib.Path(dest).stat().st_size} octets")
print("\n".join(anomalies))
