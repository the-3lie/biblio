#!/usr/bin/env python3
"""
Convertit l'ancienne base CDS/ISIS (WinISIS) de la bibliothèque IUA (BIBIUA.mst + BIBIUA.xrf)
en script SQL à coller dans le SQL Editor de Neon.

  python3 -I scripts/isis-vers-sql-neon.py <dossier contenant BIBIUA.mst/.xrf> isis-iua-neon.sql [livres_bibliotheque.xlsx]

- Lit directement le fichier maître ISIS (aucun logiciel ISIS nécessaire).
- Champs (BIBIUA.fdt) : 200 auteur, 202 collectivité, 210 titre, 211 sous-titre, 220-222 périodique,
  230 langue, 240 lieu, 241 éditeur, 242 édition, 243 date, 244 ISBN, 250 collation, 253 notes,
  254 collection, 262 n° d'inventaire (exemplaires), 300/320 descripteurs, 370 résumé, 400 cote Dewey.
- Si l'export Excel de PMB est fourni, les notices ISIS déjà présentes dans PMB (même ISBN, ou même
  n° d'inventaire et même titre, ou même titre + auteur + année) ne sont pas recréées : leurs exemplaires
  sont rattachés à la notice PMB (à condition d'avoir lancé catalogue-iua-neon.sql avant).
- Relançable sans doublon (pmb_import_map, base « isis »).
"""
import collections
import datetime as dt
import difflib
import pathlib
import re
import struct
import sys
import unicodedata

API = pathlib.Path(__file__).resolve().parent.parent
TZ = "Africa/Abidjan"
BASE = "isis"

args = [a for a in sys.argv[1:] if not a.startswith("--")]
src_dir, dest = pathlib.Path(args[0]), args[1]
xlsx = args[2] if len(args) > 2 else None

# ---------------------------------------------------------------- Lecture du fichier maître ISIS
FR = set("éèêëàâäçùûüôöîïÉÈÀÇ°«»œ")


def decode(b):
    """Les saisies mélangent DOS (cp850) et Windows (cp1252) : on choisit par champ."""
    a, w = b.decode("cp850"), b.decode("cp1252", errors="replace")
    sa = sum(c in FR for c in a) - 3 * sum(c in "ÓÚÞÔ┬├▒░" for c in a)
    sw = sum(c in FR for c in w) - 3 * w.count("�")
    if sw > sa:
        return "".join(bytes([c]).decode("cp850") if 0x80 <= c <= 0x9F else bytes([c]).decode("cp1252", errors="replace") for c in b)
    return a


def isis_records(base):
    m = (base.with_suffix(".mst")).read_bytes()
    x = (base.with_suffix(".xrf")).read_bytes()
    nxtmfn = struct.unpack("<i", m[4:8])[0]
    for mfn in range(1, nxtmfn):
        blk, idx = divmod(mfn - 1, 127)
        e = struct.unpack("<i", x[blk * 512 + 4 + idx * 4: blk * 512 + 8 + idx * 4])[0]
        if e <= 0:
            continue  # supprimé ou jamais créé
        p = ((e >> 11) - 1) * 512 + (e & 2047)
        mf, _mfrl, _bwb, _bwp, basep, nvf, status = struct.unpack("<ihihhhh", m[p:p + 18])
        if mf != mfn or status != 0:
            continue
        fields = collections.defaultdict(list)
        for i in range(nvf):
            tag, pos, ln = struct.unpack("<hhh", m[p + 18 + i * 6: p + 24 + i * 6])
            v = re.sub(r"\s+", " ", decode(m[p + basep + pos: p + basep + pos + ln])).strip()
            if v:
                fields[tag].append(v)
        yield mfn, fields


base = next(src_dir.glob("[Bb][Ii][Bb][Ii][Uu][Aa].[Mm][Ss][Tt]")).with_suffix("")
recs = list(isis_records(base))


# ---------------------------------------------------------------- Outils
def norm(v):
    v = unicodedata.normalize("NFKD", str(v or "")).encode("ascii", "ignore").decode().lower()
    return re.sub(r"[^a-z0-9]", "", v)


def cut(v, n):
    return v[:n] if v else v


def sub(v, code):
    m = re.search(r"\^" + code + r"([^^]*)", v)
    return m.group(1).strip() if m else None


def clean(v):
    v = re.sub(r"\^[a-z]", " ", v or "")
    v = re.sub(r"\s+", " ", v).strip(" ,;:-")
    if v.endswith(".") and not re.search(r"(\b[A-Z]|\bJr|\bSr)\.$", v):
        v = v.rstrip(". ")
    return v or None


ROLE = re.compile(r"[\s,.]*\b(trad|dir|pr[ée]f|coord|[ée]d|ill|collab|r[ée]d)\b\.?\s*$", re.I)


def person(v):
    """« ^aVARIAN^bHal R. » / « MANKIW, Gregory N. » / « KRUGMAN Paul R. » → (« Hal R. VARIAN », rôle)."""
    role = None
    m = ROLE.search(v)
    if m:
        role, v = m.group(1).lower(), v[:m.start()]
    if "^a" in v:
        nom, pre = clean(sub(v, "a")), clean(sub(v, "b"))
    elif "," in v:
        nom, pre = (clean(x) for x in v.split(",", 1))
    else:
        toks = clean(v).split() if clean(v) else []
        k = 0
        while k < len(toks) - 1 and toks[k].upper() == toks[k] and re.search(r"[A-Z]", toks[k]):
            k += 1
        nom, pre = (" ".join(toks[:k]) or None, " ".join(toks[k:]) or None) if k else (clean(v), None)
    if not nom and not pre:
        return None, role
    return " ".join(x for x in (pre, nom) if x), role


def collectivite(v):
    a, b = clean(sub(v, "a") or v), clean(sub(v, "b") or "") if "^b" in v else None
    return " — ".join(x for x in (a, b) if x) or None


def year_of(v):
    m = re.search(r"\b(1[5-9]\d\d|20[0-2]\d)\b", v or "")
    return int(m.group(1)) if m else None


def pages_of(v):
    nums = [int(n) for n in re.findall(r"(\d+)\s*p\b", v or "", re.I)]
    return max(nums) if nums else None


def date_of(v):
    m = re.match(r"\s*(\d{1,2})[ /.-]+(\d{1,2})[ /.-]+(\d{2,4})", v or "")
    if not m:
        return None
    d, mo, y = (int(x) for x in m.groups())
    y = y + 2000 if y < 100 else y
    try:
        return dt.datetime(y, mo, d) if 2000 <= y <= 2026 else None
    except ValueError:
        return None


def langue_of(v):
    v = (v or "").lower()
    if v.startswith(("en", "ang", "eng")):
        return "Anglais"
    if v.startswith(("es", "esp")):
        return "Espagnol"
    return "Français"


DEWEY_CLASSES = ["Généralités", "Philosophie, psychologie", "Religion", "Sciences sociales", "Langues",
                 "Sciences", "Sciences appliquées", "Arts, loisirs", "Littérature", "Histoire, géographie"]


def dewey(cote):
    m = re.match(r"\s*(\d{3})(?:\.(\d+))?", cote or "")
    return (int(m.group(1)), m.group(2) or "") if m else (None, "")


def section_of(d, frac):
    if d is None:
        return None
    if 4 <= d <= 6:
        return "Informatique"
    if d < 100:
        return "Généralités"
    if d < 200:
        return "Philosophie, psychologie"
    if d < 300:
        return "Religion"
    if d in (310, 311, 312, 314, 315, 316, 317, 318, 319):
        return "Statistiques"
    if 320 <= d <= 329:
        return "Sciences Politiques"
    if d == 332:
        return "Finance"
    if d == 338 and frac.startswith("9"):
        return "Etude de développement"
    if 330 <= d <= 339:
        return "Economie"
    if 340 <= d <= 349:
        return "Droit"
    if 350 <= d <= 354:
        return "Administration publique"
    if 370 <= d <= 379:
        return "Education"
    if 380 <= d <= 389:
        return "Commerce"
    if d < 400:
        return "Sociologie"
    if d < 500:
        return "Langues"
    if 510 <= d <= 519:
        return "Mathématiques"
    if d < 600:
        return "Sciences"
    if 610 <= d <= 619:
        return "Santé"
    if d == 657:
        return "Comptabilité"
    if d == 658:
        return "Marketing" if frac.startswith("8") else "Gestion des ressources humaines" if frac.startswith("3") else "Management"
    if 650 <= d <= 659:
        return "Gestion de l'entreprise"
    if d < 700:
        return "Sciences appliquées"
    if d < 800:
        return "Arts, loisirs"
    if d < 900:
        return "Littérature"
    return "Histoire, géographie"


def inventaires(vals):
    out = []
    for v in vals:
        for tok in re.split(r"[\s;]+|,\s+|\s*,\s*(?=\d{2,})", v):
            tok = tok.strip(" .,")
            if not tok:
                continue
            m = re.fullmatch(r"(\d+)/([\d,]+)", tok)  # « 095/1,2 » → 095/1, 095/2
            if m and "," in m.group(2):
                out += [f"{m.group(1)}/{n}" for n in m.group(2).split(",") if n]
            else:
                out.append(tok)
    return out


# ---------------------------------------------------------------- Notices PMB déjà importées (Excel)
pmb_by_isbn, pmb_by_code, pmb_by_key = {}, {}, {}
if xlsx:
    import openpyxl
    wb = openpyxl.load_workbook(xlsx, data_only=True, read_only=True)
    for r in list(wb["Livres"].iter_rows(values_only=True))[1:]:
        if r[0] is None:
            continue
        pid = int(r[0])
        if r[8] and len(norm(r[8])) >= 9:
            pmb_by_isbn[norm(r[8])] = pid
        for c in re.split(r"\s*;\s*", str(r[30] or "")):
            if c:
                pmb_by_code[c.strip()] = (pid, norm(r[1]))
        nom = norm((str(r[3] or "").split(";")[0].split() or [""])[-1])
        y = year_of(str(r[7] or ""))
        pmb_by_key[(norm(r[1]), nom, y)] = pid

PALETTE = ["#101B33", "#1F4E79", "#7A2E2E", "#2E5E4E", "#5B3A7A", "#8A5A00", "#3D4F5C", "#6B2D5C"]
notices, copies, anomalies = [], [], []
authors, publishers, categories, locations = set(), set(), set(), set()
seen_codes = collections.Counter()
fusion = 0

for mfn, f in recs:
    g = lambda t: f[t][0] if f.get(t) else None  # noqa: E731
    typ = (g(130) or "").lower()
    periodique = "riodi" in typ or (not g(210) and g(220))
    memoire = "moire" in typ
    titre = g(210) or g(220) or "Sans titre"
    if g(211):
        titre += " : " + g(211)
    if periodique:
        num = ", ".join(x for x in ((f"vol. {g(221)}" if g(221) else None), (f"n° {g(222)}" if g(222) else None)) if x)
        if g(210) and g(220) and norm(g(220)) not in norm(titre):
            titre = f"{g(220)} — {titre}"
        if num:
            titre += f" ({num})"
    titre = cut(titre, 255)

    noms, autres = [], []
    for v in f.get(200, []):
        n, role = person(v)
        if n:
            (autres if role in ("trad", "pref", "préf", "ill") else noms).append(n)
    if not noms:
        noms = [c for c in (collectivite(v) for v in f.get(202, [])) if c]
    for n in noms + autres:
        authors.add(cut(n, 255))
    auteur = cut(", ".join(noms), 255) or "Anonyme"

    editeur = clean(g(241))
    if editeur and not re.search(r"[A-Za-zÀ-ÿ]", editeur):
        editeur = None
    if editeur:
        publishers.add(cut(editeur, 255))
    annee = year_of(g(243))
    cote = cut(clean(g(400)) or clean(g(420)), 50)
    d, frac = dewey(cote)
    kind = "memoire" if memoire else "revue" if periodique else "livre"
    if memoire:
        categorie = "Mémoire"
    elif periodique:
        categorie = "Périodique"
    elif re.match(r"code\b", titre, re.I):
        categorie = "Codes"
    elif re.search(r"dictionnaire|lexique|vocabulaire", titre, re.I):
        categorie = "Dictionnaire"
    elif d is not None:
        categorie = section_of(d, frac)
    else:
        categorie = "Non classé"
    categories.add(categorie)
    section = "Mémoires" if memoire else section_of(d, frac)
    localisation = cut(" — ".join(x for x in ("Bibliothèque principale", section) if x), 100)
    locations.add(localisation)

    mots = [*f.get(300, []), *f.get(320, [])]
    mots_cles = cut(", ".join(dict.fromkeys(clean(m) for m in mots if clean(m))), 255)
    resume_parts = [g(370)]
    notes = [x for x in (g(242) and f"Édition : {g(242)}", g(240) and "Lieu d'édition : " + ", ".join(f[240]),
                         g(254) and f"Collection : {clean(g(254))}", g(250) and f"Collation : {g(250)}",
                         g(251) and f"Format : {g(251)}", g(253) and f"Notes : {g(253)}",
                         autres and "Autres contributeurs : " + ", ".join(autres)) if x]
    resume = "\n".join(x for x in resume_parts if x)
    if notes:
        resume = (resume + "\n\n" if resume else "") + "\n".join(notes)

    isbn = cut(clean(g(244)), 50)
    if isbn and len(norm(isbn)) < 8:
        isbn = None
    invs = inventaires(f.get(262, []))

    # Déjà dans PMB ?
    pmb = None
    if isbn and norm(isbn) in pmb_by_isbn and len(norm(isbn)) >= 9:
        pmb = pmb_by_isbn[norm(isbn)]
    for c in invs:
        hit = pmb_by_code.get(c.lstrip("0") or c) or pmb_by_code.get(c)
        if hit and not pmb:
            a, b = hit[1], norm(titre)
            if a and difflib.SequenceMatcher(None, a, b[:len(a) + 10]).ratio() >= 0.8:
                pmb = hit[0]
    if not pmb:
        pmb = pmb_by_key.get((norm(g(210)), norm((noms[0].split() or [""])[-1]) if noms else "", annee))
    fusion += bool(pmb)
    if pmb:
        anomalies.append(f"notice ISIS {mfn} « {titre[:60]} » = notice PMB {pmb} : exemplaires rattachés")

    notices.append(dict(pmb_id=mfn, pmb_notice=pmb, titre=titre, isbn=isbn, auteur=auteur, editeur=cut(editeur, 255),
                        annee=annee, langue=langue_of(g(230)), categorie=categorie, cote=cote, localisation=localisation,
                        resume=resume or None, mots_cles=mots_cles, couleur=PALETTE[mfn % len(PALETTE)],
                        type_document=kind, nb_pages=pages_of(g(250)),
                        date_ajout=date_of(g(150)) or dt.datetime(2010, 1, 1),
                        filiere=cut(section if section and section != "Mémoires" else (clean(g(130)) if memoire else None), 150) or "Non précisée",
                        cycle="Licence" if re.search(r"licence", typ) else "Master"))

    for i, c in enumerate(invs, 1):
        code = cut(c, 100)
        seen_codes[code] += 1
        if seen_codes[code] > 1:
            anomalies.append(f"n° d'inventaire {c} en double (notice ISIS {mfn}) : enregistré comme {c}-{seen_codes[code]}")
            code = f"{c}-{seen_codes[code]}"
        hit = pmb_by_code.get(code)
        if hit and hit[0] != pmb:
            anomalies.append(f"n° d'inventaire {c} (notice ISIS {mfn}) déjà utilisé dans PMB pour un autre livre : enregistré comme ISIS-{c}")
            code = f"ISIS-{c}"
        copies.append(dict(pmb_id=len(copies) + 1, code_barre=code, notice=mfn, numero=i, date=notices[-1]["date_ajout"]))

# ---------------------------------------------------------------- SQL
schema = (API / "db/schema.sql").read_text(encoding="utf-8").replace("__APP_TIMEZONE__", TZ)
seed = (API / "db/seed.sql").read_text(encoding="utf-8")


def esc(v):
    if v is None:
        return "NULL"
    if isinstance(v, (int, float)):
        return str(v)
    if isinstance(v, dt.datetime):
        return "'" + v.strftime("%Y-%m-%d %H:%M:%S") + "'"
    return "'" + str(v).replace("'", "''") + "'"


def values(rows, cols, chunk=100):
    for i in range(0, len(rows), chunk):
        yield ",\n".join("(" + ", ".join(esc(r[c]) for c in cols) + ")" for r in rows[i:i + chunk])


def ref_insert(table, names):
    names = sorted(n for n in names if n)
    return f"INSERT INTO {table} (nom) VALUES\n" + ",\n".join(f"({esc(n)})" for n in names) + "\nON CONFLICT (nom) DO NOTHING;\n" if names else ""


ncols = ["pmb_id", "pmb_notice", "titre", "isbn", "auteur", "editeur", "annee", "langue", "categorie", "cote", "localisation",
         "resume", "mots_cles", "couleur", "type_document", "nb_pages", "date_ajout", "filiere", "cycle"]
ccols = ["pmb_id", "code_barre", "notice", "numero", "date"]
nb_mem = sum(n["type_document"] == "memoire" for n in notices)

def build(notices, copies, label, first):
    sql = [f"""-- =====================================================================
    --  PMB IUA : ancien catalogue CDS/ISIS (WinISIS, base BIBIUA, saisies 2009-2015)
    --  {len(notices)} notices, {len(copies)} exemplaires.{label}
    --  À lancer APRÈS catalogue-iua-neon.sql : les {fusion} livres déjà présents dans PMB
    --  ne sont pas recréés, leurs anciens exemplaires y sont rattachés.
    --  À coller en entier dans le SQL Editor de console.neon.tech, puis « Run ».
    --  Peut être relancé sans créer de doublons.  Généré le {dt.date.today().isoformat()}.
    -- =====================================================================

    {schema if first else '-- (tables déjà créées par la partie 1)'}

    {seed if first else ''}

    BEGIN;

    DROP TABLE IF EXISTS _isis_notices;
    DROP TABLE IF EXISTS _isis_copies;
    CREATE TABLE _isis_notices (
      pmb_id INTEGER PRIMARY KEY, pmb_notice INTEGER, titre VARCHAR(255), isbn VARCHAR(50), auteur VARCHAR(255),
      editeur VARCHAR(255), annee INTEGER, langue VARCHAR(50), categorie VARCHAR(100), cote VARCHAR(50),
      localisation VARCHAR(100), resume TEXT, mots_cles VARCHAR(255), couleur VARCHAR(50), type_document VARCHAR(20),
      nb_pages INTEGER, date_ajout TIMESTAMP(0), filiere VARCHAR(150), cycle VARCHAR(20), new_id INTEGER, cree SMALLINT DEFAULT 0
    );
    CREATE TABLE _isis_copies (pmb_id INTEGER, code_barre VARCHAR(100), notice INTEGER, numero INTEGER, date TIMESTAMP(0));
    """]
    sql += [f"INSERT INTO _isis_notices ({', '.join(ncols)}) VALUES\n{c};\n" for c in values(notices, ncols)]
    sql += [f"INSERT INTO _isis_copies ({', '.join(ccols)}) VALUES\n{c};\n" for c in values(copies, ccols)]
    if first:
        sql.append("\n-- ---------------------------------------------------------------- Référentiels\n")
        sql += [ref_insert("categories", categories), ref_insert("authors", authors),
                ref_insert("publishers", publishers), ref_insert("locations", locations)]
    sql.append(f"""
    -- ---------------------------------------------------------------- Notices
    -- 1) déjà importées lors d'un passage précédent
    UPDATE _isis_notices x SET new_id = m.new_id
    FROM pmb_import_map m WHERE m.entite = 'notice' AND m.base = '{BASE}' AND m.pmb_id = x.pmb_id;
    -- 2) livre déjà présent dans PMB (catalogue-iua-neon.sql) : on réutilise sa notice
    UPDATE _isis_notices x SET new_id = m.new_id
    FROM pmb_import_map m WHERE x.new_id IS NULL AND m.entite = 'notice' AND m.base = 'biblio' AND m.pmb_id = x.pmb_notice;
    -- 3) sinon nouvelle notice
    UPDATE _isis_notices SET new_id = nextval(pg_get_serial_sequence('documents', 'id')), cree = 1 WHERE new_id IS NULL;

    INSERT INTO documents (id, titre, isbn, auteur, editeur, annee, langue, categorie, cote, localisation, resume, mots_cles,
                           couleur, type_document, nb_pages, date_ajout, disponible)
    SELECT new_id, titre, isbn, auteur, editeur, annee, langue, categorie, cote, localisation, resume, mots_cles,
           couleur, type_document, nb_pages, date_ajout, 0
    FROM _isis_notices WHERE cree = 1 ORDER BY pmb_id;

    INSERT INTO pmb_import_map (entite, base, pmb_id, new_id)
    SELECT 'notice', '{BASE}', pmb_id, new_id FROM _isis_notices
    ON CONFLICT (entite, base, pmb_id) DO NOTHING;

    -- ---------------------------------------------------------------- Exemplaires (n° d'inventaire)
    INSERT INTO document_copies (document_id, code_barre, numero_exemplaire, etat, statut, date_acquisition)
    SELECT x.new_id, c.code_barre,
           c.numero + COALESCE((SELECT max(numero_exemplaire) FROM document_copies d WHERE d.document_id = x.new_id), 0),
           'bon', 'disponible', COALESCE(c.date, app_now())
    FROM _isis_copies c JOIN _isis_notices x ON x.pmb_id = c.notice
    WHERE NOT EXISTS (SELECT 1 FROM pmb_import_map e WHERE e.entite = 'exemplaire' AND e.base = '{BASE}' AND e.pmb_id = c.pmb_id)
    ORDER BY c.pmb_id
    ON CONFLICT (code_barre) DO NOTHING;

    INSERT INTO pmb_import_map (entite, base, pmb_id, new_id)
    SELECT 'exemplaire', '{BASE}', c.pmb_id, d.id
    FROM _isis_copies c JOIN document_copies d ON d.code_barre = c.code_barre
    ON CONFLICT (entite, base, pmb_id) DO NOTHING;

    -- ---------------------------------------------------------------- Mémoires : aussi dans l'onglet « Mémoires »
    INSERT INTO digital_resources (document_id, titre, auteur, filiere, cycle, annee_academique, session_soutenance,
                                   note_mention, resume, mots_cles, telechargeable)
    SELECT x.new_id, x.titre, x.auteur, x.filiere, x.cycle, COALESCE(x.annee::text, ''), '', '', COALESCE(x.resume, ''),
           COALESCE(x.mots_cles, ''), 1
    FROM _isis_notices x
    WHERE x.type_document = 'memoire' AND NOT EXISTS (SELECT 1 FROM digital_resources r WHERE r.document_id = x.new_id)
    ORDER BY x.pmb_id;

    -- ---------------------------------------------------------------- Disponibilité
    UPDATE documents d SET disponible = CASE WHEN EXISTS (
      SELECT 1 FROM document_copies c WHERE c.document_id = d.id AND c.statut = 'disponible') THEN 1 ELSE 0 END
    WHERE d.id IN (SELECT new_id FROM _isis_notices);

    DROP TABLE _isis_notices;
    DROP TABLE _isis_copies;

    COMMIT;

    -- ---------------------------------------------------------------- Vérification
    SELECT
      (SELECT count(*) FROM pmb_import_map WHERE entite = 'notice' AND base = '{BASE}')     AS notices_isis,
      (SELECT count(*) FROM pmb_import_map WHERE entite = 'exemplaire' AND base = '{BASE}') AS exemplaires_isis,
      (SELECT count(*) FROM documents)                                                     AS documents_au_total,
      (SELECT count(*) FROM document_copies)                                               AS exemplaires_au_total;
    """)
    return "".join(sql)


parts = int(next((a.split("=")[1] for a in sys.argv if a.startswith("--parties=")), "1"))
size = -(-len(notices) // parts)
outs = []
for k in range(parts):
    sub_n = notices[k * size:(k + 1) * size]
    ids = {n["pmb_id"] for n in sub_n}
    sub_c = [c for c in copies if c["notice"] in ids]
    label = f"\n--  PARTIE {k + 1} SUR {parts} : à lancer dans l'ordre." if parts > 1 else ""
    out = dest if parts == 1 else re.sub(r"(\.sql)?$", f"-partie{k + 1}.sql", dest, count=1)
    pathlib.Path(out).write_text(build(sub_n, sub_c, label, k == 0), encoding="utf-8")
    outs.append(out)
print(f"notices={len(notices)} dont deja_dans_pmb={fusion} exemplaires={len(copies)} memoires={nb_mem} "
      f"revues={sum(n['type_document'] == 'revue' for n in notices)} auteurs={len(authors)} editeurs={len(publishers)} "
      f"categories={len(categories)} sections={len(locations)} sans_inventaire={sum(1 for n in notices if not any(c['notice'] == n['pmb_id'] for c in copies))}")
print("\n".join(f"{o}: {pathlib.Path(o).stat().st_size} octets" for o in outs))
print("\n".join(anomalies))
