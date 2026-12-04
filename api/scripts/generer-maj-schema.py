#!/usr/bin/env python3
"""Ajoute à la fin de db/schema.sql le bloc « Mise à niveau » (colonnes manquantes, valeurs par défaut),
généré à partir des CREATE TABLE. À relancer après toute modification des tables :
    python3 scripts/generer-maj-schema.py"""
import re, pathlib
p = pathlib.Path(__file__).resolve().parent.parent / "db/schema.sql"
s = p.read_text(encoding="utf-8")
marker = "-- =====================================================================\n--  Mise à niveau"
if marker in s:
    s = s[: s.index(marker)].rstrip() + "\n"
tables = re.findall(r"CREATE TABLE IF NOT EXISTS (\w+) \((.*?)\n\);", s, re.S)
out = [marker + """ d'une base existante (bloc généré par scripts/generer-maj-schema.py)
--  Une base créée par un ancien script ou par un autre outil peut avoir des tables
--  incomplètes : « CREATE TABLE IF NOT EXISTS » ne les modifie pas. On ajoute donc
--  les colonnes manquantes, on remet les valeurs par défaut et on retire les
--  contraintes NOT NULL que l'application n'attend pas. Sans effet sur une base à jour.
-- ====================================================================="""]
for t, body in tables:
    out.append(f"-- {t}")
    cols = []
    for l in (x.strip() for x in body.split("\n")):
        if not l or l.startswith("--"):
            continue
        if re.match(r"[a-z_][a-z_0-9]*\s+[A-Z]", l):
            cols.append(l)
        elif cols and not re.match(r"(PRIMARY KEY|UNIQUE)\s*\(", l):
            cols[-1] += " " + l
    for c in cols:
        c = re.sub(r"\s*--.*$", "", c).rstrip(",").strip()
        name = c.split()[0]
        if "PRIMARY KEY" in c or "SERIAL" in c:
            continue
        typ = re.match(r"\w+\s+([A-Z]+(?:\(\d+(?:,\s*\d+)?\))?)", c).group(1)
        m = re.search(r"DEFAULT\s+(.+?)(?:\s+CHECK|\s+REFERENCES|\s+NOT NULL|\s+UNIQUE|$)", c)
        default = m.group(1).strip() if m else None
        out.append(f"ALTER TABLE {t} ADD COLUMN IF NOT EXISTS {name} {typ}" + (f" DEFAULT {default}" if default else "") + ";")
        out.append(f"ALTER TABLE {t} ALTER COLUMN {name} " + (f"SET DEFAULT {default};" if default else "DROP DEFAULT;"))
        if "NOT NULL" not in c:
            out.append(f"ALTER TABLE {t} ALTER COLUMN {name} DROP NOT NULL;")
p.write_text(s.rstrip() + "\n\n" + "\n".join(out) + "\n", encoding="utf-8")
print(f"{sum(1 for x in out if x.startswith('ALTER'))} instructions de mise à niveau")
