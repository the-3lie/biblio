import React, { useEffect, useRef, useState } from "react";
import { X, Globe, Loader2, Building2, Plus, Sparkles, Database, Check } from "lucide-react";
import api from "../../services/api";
import { showToast } from "../common/Toast";
import { DEWEY, chercherSujet, coteDewey } from "../../lib/dewey";

// Formulaire de catalogage d'un document, organisé comme une notice de bibliothèque :
// titres → responsabilité et édition → classement (cote Dewey) → description physique → contenu.

export const EMPTY_DOC = {
  id: null, titre: "", sous_titre: "", titre_parallele: "", type_document: "livre",
  auteur: "", editeur: "", annee: "", isbn: "",
  indice_dewey: "", cote: "", categorie: "", localisation: "",
  nb_pages: "", format: "", illustrations: "", langue: "Français",
  resume: "", source_resume: "", mots_cles: "", couverture_url: "", couleur: "#0B2545",
  nb_exemplaires: 1,
};

const LANGUES = ["Français", "Anglais", "Bilingue français-anglais", "Espagnol", "Allemand", "Arabe", "Portugais", "Autre"];
const input = "w-full px-3 py-2.5 rounded-xl bg-gray-50 dark:bg-navy-900 border border-gray-200 dark:border-navy-700 outline-none focus:border-sky-brand focus:ring-2 focus:ring-sky-brand/20 text-navy-800 dark:text-white";

// « group » : le champ contient des boutons (listes de suggestions) → div au lieu de label
function Field({ label, hint, children, className = "", group = false }) {
  const Tag = group ? "div" : "label";
  return (
    <Tag className={`block ${className}`}>
      <span className="block font-semibold mb-1 text-gray-700 dark:text-gray-300">{label}</span>
      {children}
      {hint && <span className="block mt-1 text-[11px] text-gray-400">{hint}</span>}
    </Tag>
  );
}

function Section({ title, children }) {
  return (
    <section className="space-y-3 pt-5 border-t border-gray-100 dark:border-navy-700">
      <h3 className="font-display text-sm font-bold text-navy-800 dark:text-sky-light">{title}</h3>
      {children}
    </section>
  );
}

// ------------------------------------------------------------------ Éditeur
function PublisherField({ value, onChange }) {
  const [q, setQ] = useState(value || "");
  const [open, setOpen] = useState(false);
  const [items, setItems] = useState([]);
  const [loading, setLoading] = useState(false);
  const [adding, setAdding] = useState(false);
  const boxRef = useRef(null);

  useEffect(() => setQ(value || ""), [value]);
  useEffect(() => {
    if (!open || q.trim().length < 2) { setItems([]); return; }
    let stop = false;
    setLoading(true);
    const t = setTimeout(async () => {
      try {
        const r = await api.searchPublishers(q.trim());
        if (!stop) setItems(Array.isArray(r) ? r : []);
      } catch {
        if (!stop) setItems([]);
      } finally {
        if (!stop) setLoading(false);
      }
    }, 300);
    return () => { stop = true; clearTimeout(t); };
  }, [q, open]);
  useEffect(() => {
    const close = (e) => boxRef.current && !boxRef.current.contains(e.target) && setOpen(false);
    document.addEventListener("mousedown", close);
    return () => document.removeEventListener("mousedown", close);
  }, []);

  const choose = async (p) => {
    // Un éditeur trouvé dans le répertoire mondial est enregistré dans la base au premier usage
    if (p.origine === "monde") {
      try {
        await api.createTaxonomy("publishers", { nom: p.nom, ville: p.ville, pays: p.pays, site_web: p.site_web, wikidata: p.wikidata });
      } catch { /* déjà présent : sans importance */ }
    }
    onChange(p.nom);
    setQ(p.nom);
    setOpen(false);
  };
  const exact = items.some((p) => p.nom.toLowerCase() === q.trim().toLowerCase());

  return (
    <div className="relative" ref={boxRef}>
      <input
        className={input}
        value={q}
        onChange={(e) => { setQ(e.target.value); onChange(e.target.value); setOpen(true); }}
        onFocus={() => setOpen(true)}
        placeholder="Tapez le nom : Dunod, Pearson, NEI-CEDA…"
        autoComplete="off"
        role="combobox" aria-label="Éditeur"
        aria-expanded={open}
      />
      {open && q.trim().length >= 2 && (
        <div className="absolute z-20 mt-1 w-full rounded-xl bg-white dark:bg-navy-800 border border-gray-200 dark:border-navy-700 shadow-xl max-h-72 overflow-y-auto">
          {loading && <p className="px-3 py-2 text-gray-400 flex items-center gap-2"><Loader2 size={13} className="animate-spin" /> Recherche des éditeurs…</p>}
          {items.map((p) => (
            <button type="button" key={`${p.origine}-${p.id || p.wikidata}`} onClick={() => choose(p)}
              className="w-full text-left px-3 py-2 hover:bg-sky-wash dark:hover:bg-navy-700 flex items-start gap-2">
              {p.origine === "base" ? <Database size={14} className="mt-0.5 text-sky-brand shrink-0" /> : <Globe size={14} className="mt-0.5 text-gray-400 shrink-0" />}
              <span>
                <span className="block font-semibold text-navy-800 dark:text-white">{p.nom}</span>
                <span className="block text-[11px] text-gray-400">
                  {[p.ville, p.pays].filter(Boolean).join(", ") || "Lieu non renseigné"}
                  {p.origine === "monde" ? " · répertoire mondial" : ""}
                </span>
              </span>
            </button>
          ))}
          {!loading && !exact && (
            <button type="button" onClick={() => { setAdding(true); setOpen(false); }}
              className="w-full text-left px-3 py-2.5 border-t border-gray-100 dark:border-navy-700 text-sky-deep dark:text-sky-light font-semibold flex items-center gap-2 hover:bg-sky-wash dark:hover:bg-navy-700">
              <Plus size={14} /> Ajouter « {q.trim()} » comme nouvel éditeur
            </button>
          )}
        </div>
      )}
      {adding && (
        <NewPublisher
          nom={q.trim()}
          onCancel={() => setAdding(false)}
          onSaved={(nom) => { setAdding(false); onChange(nom); setQ(nom); }}
        />
      )}
    </div>
  );
}

function NewPublisher({ nom, onCancel, onSaved }) {
  const [f, setF] = useState({ nom, adresse1: "", adresse2: "", code_postal: "", ville: "", pays: "Côte d'Ivoire", site_web: "" });
  const [saving, setSaving] = useState(false);
  const set = (k) => (e) => setF({ ...f, [k]: e.target.value });
  const save = async () => {
    if (!f.nom.trim()) return showToast("Le nom de l'éditeur est obligatoire", "error");
    let site = f.site_web.trim();
    if (site && !/^https?:\/\//i.test(site)) site = `https://${site}`;
    setSaving(true);
    try {
      await api.createTaxonomy("publishers", { ...f, nom: f.nom.trim(), site_web: site });
      showToast(`Éditeur « ${f.nom.trim()} » enregistré`, "success");
      onSaved(f.nom.trim());
    } catch (e) {
      showToast(e.message || "Impossible d'enregistrer l'éditeur", "error");
    } finally {
      setSaving(false);
    }
  };
  return (
    <div className="mt-2 p-4 rounded-2xl border border-sky-brand/40 bg-sky-wash/60 dark:bg-navy-900 space-y-3">
      <p className="font-bold text-navy-800 dark:text-white flex items-center gap-2"><Building2 size={15} /> Nouvel éditeur</p>
      <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
        <Field label="Nom de l'éditeur *" className="sm:col-span-2"><input className={input} value={f.nom} onChange={set("nom")} autoFocus /></Field>
        <Field label="Adresse 1"><input className={input} value={f.adresse1} onChange={set("adresse1")} placeholder="Rue, immeuble…" /></Field>
        <Field label="Adresse 2"><input className={input} value={f.adresse2} onChange={set("adresse2")} placeholder="Boîte postale, complément…" /></Field>
        <Field label="Code postal (CP)"><input className={input} value={f.code_postal} onChange={set("code_postal")} placeholder="01 BP 1234" /></Field>
        <Field label="Ville"><input className={input} value={f.ville} onChange={set("ville")} placeholder="Abidjan" /></Field>
        <Field label="Pays"><input className={input} value={f.pays} onChange={set("pays")} /></Field>
        <Field label="Site web"><input className={input} value={f.site_web} onChange={set("site_web")} placeholder="https://…" /></Field>
      </div>
      <div className="flex justify-end gap-2">
        <button type="button" onClick={onCancel} className="px-4 py-2 rounded-xl bg-white dark:bg-navy-700 text-gray-600 dark:text-gray-300 font-semibold">Annuler</button>
        <button type="button" onClick={save} disabled={saving} className="px-4 py-2 rounded-xl bg-sky-brand hover:bg-sky-deep text-white font-bold disabled:opacity-60">
          {saving ? "Enregistrement…" : "Enregistrer l'éditeur"}
        </button>
      </div>
    </div>
  );
}

// ------------------------------------------------------------------ Indice Dewey
function DeweyField({ value, onChange }) {
  const [q, setQ] = useState(value || "");
  const [open, setOpen] = useState(false);
  useEffect(() => setQ(value || ""), [value]);
  const sujet = DEWEY.find((d) => d.indice === value)?.sujet;
  const list = chercherSujet(q).slice(0, 40);
  return (
    <div className="relative">
      <input
        className={`${input} font-mono`}
        value={q}
        onChange={(e) => { setQ(e.target.value); setOpen(true); if (/^\d{3}(\.\d{1,6})?$/.test(e.target.value.trim())) onChange(e.target.value.trim()); }}
        onFocus={() => setOpen(true)}
        onBlur={() => setTimeout(() => setOpen(false), 150)}
        placeholder="Sujet ou indice : marketing, 004…"
        aria-label="Indice Dewey"
        autoComplete="off"
      />
      {sujet && <span className="block mt-1 text-[11px] text-sky-deep dark:text-sky-light">{sujet}</span>}
      {open && list.length > 0 && (
        <div className="absolute z-20 mt-1 w-full rounded-xl bg-white dark:bg-navy-800 border border-gray-200 dark:border-navy-700 shadow-xl max-h-64 overflow-y-auto">
          {list.map((d) => (
            <button type="button" key={d.indice} onMouseDown={(e) => e.preventDefault()} onClick={() => { onChange(d.indice); setQ(d.indice); setOpen(false); }}
              className="w-full text-left px-3 py-2 hover:bg-sky-wash dark:hover:bg-navy-700 flex gap-3">
              <span className="font-mono font-bold text-sky-deep dark:text-sky-light w-16 shrink-0">{d.indice}</span>
              <span className="text-gray-700 dark:text-gray-200">{d.sujet}</span>
            </button>
          ))}
        </div>
      )}
    </div>
  );
}

// ------------------------------------------------------------------ Formulaire
export default function DocumentForm({ initial, categories, onCancel, onSubmit }) {
  const [f, setF] = useState({ ...EMPTY_DOC, ...initial });
  const [lookup, setLookup] = useState({ state: "idle" }); // idle | loading | found | none
  const [coteAuto, setCoteAuto] = useState(!initial?.cote);
  const [saving, setSaving] = useState(false);
  const triedFor = useRef("");
  const set = (k) => (e) => setF((p) => ({ ...p, [k]: e.target.value }));

  // La cote se propose toute seule (indice Dewey + 3 lettres de l'auteur) tant qu'on ne la modifie pas à la main
  useEffect(() => {
    if (coteAuto && f.indice_dewey) setF((p) => ({ ...p, cote: coteDewey(p.indice_dewey, p.auteur) }));
  }, [f.indice_dewey, f.auteur, coteAuto]);

  const searchInternet = async ({ auto = false } = {}) => {
    const key = `${f.isbn}|${f.titre}|${f.auteur}`;
    if (auto && triedFor.current === key) return;
    triedFor.current = key;
    if (!f.isbn.trim() && f.titre.trim().length < 3) {
      if (!auto) showToast("Saisissez l'ISBN ou le titre avant de chercher.", "error");
      return;
    }
    setLookup({ state: "loading" });
    try {
      const r = await api.lookupBook({ isbn: f.isbn, titre: f.titre, auteur: f.auteur });
      if (!r?.trouve) { setLookup({ state: "none" }); return; }
      // On ne remplit que les champs vides : ce que le bibliothécaire a saisi n'est jamais écrasé
      const filled = [];
      setF((p) => {
        const n = { ...p };
        const put = (k, v, label) => { if (v && !String(p[k] ?? "").trim()) { n[k] = v; filled.push(label); } };
        put("titre", r.titre, "titre");
        put("sous_titre", r.sous_titre, "sous-titre");
        put("auteur", r.auteur, "auteur");
        put("editeur", r.editeur, "éditeur");
        put("annee", r.annee, "année");
        put("isbn", r.isbn, "ISBN");
        put("nb_pages", r.nb_pages, "collation");
        put("mots_cles", r.mots_cles, "mots-clés");
        if (r.resume && !p.resume.trim()) { n.resume = r.resume; n.source_resume = r.source; filled.push("résumé"); }
        if (r.langue && LANGUES.includes(r.langue) && p.langue === "Français" && !p.id) n.langue = r.langue;
        return n;
      });
      setLookup({ state: "found", source: r.source, filled, resume: r.resume, titre: r.titre });
    } catch (e) {
      setLookup({ state: "none", error: e.message });
    }
  };

  const submit = async (e) => {
    e.preventDefault();
    setSaving(true);
    try {
      await onSubmit(f);
    } finally {
      setSaving(false);
    }
  };

  return (
    <div className="fixed inset-0 z-50 bg-black/60 backdrop-blur-sm flex items-center justify-center p-4">
      <div className="bg-white dark:bg-navy-800 rounded-3xl max-w-3xl w-full border border-gray-200 dark:border-navy-700 shadow-2xl max-h-[92vh] flex flex-col">
        <div className="flex items-center justify-between px-6 sm:px-8 py-5 border-b border-gray-200 dark:border-navy-700">
          <h2 className="font-display text-xl font-bold text-navy-800 dark:text-white">
            {f.id ? "Modifier la notice" : "Cataloguer un document"}
          </h2>
          <button onClick={onCancel} className="text-gray-400 hover:text-navy-800 dark:hover:text-white p-1" aria-label="Fermer"><X size={20} /></button>
        </div>

        <form onSubmit={submit} className="px-6 sm:px-8 py-6 space-y-6 text-xs overflow-y-auto">
          {/* Recherche Internet */}
          <div className="rounded-2xl bg-sky-wash dark:bg-navy-900 border border-sky-brand/20 p-4 space-y-3">
            <div className="flex flex-col sm:flex-row sm:items-end gap-3">
              <Field label="Code ISBN" className="flex-1" hint="Scannez le code-barres du livre ou tapez les 10/13 chiffres.">
                <input className={`${input} font-mono`} value={f.isbn} onChange={set("isbn")} placeholder="978-2-10-…"
                  onKeyDown={(e) => { if (e.key === "Enter") { e.preventDefault(); searchInternet(); } }} />
              </Field>
              <button type="button" onClick={() => searchInternet()} disabled={lookup.state === "loading"}
                className="sm:mb-5 px-4 py-2.5 rounded-xl bg-navy-800 dark:bg-sky-brand hover:bg-navy-700 text-white font-bold flex items-center justify-center gap-2 disabled:opacity-60">
                {lookup.state === "loading" ? <Loader2 size={15} className="animate-spin" /> : <Globe size={15} />}
                Rechercher sur Internet
              </button>
            </div>
            {lookup.state === "found" && (
              <p className="text-emerald-700 dark:text-emerald-400 flex items-start gap-2">
                <Sparkles size={14} className="mt-0.5 shrink-0" />
                <span>
                  Trouvé sur {lookup.source}{lookup.titre ? ` : « ${lookup.titre} »` : ""}.{" "}
                  {lookup.filled.length ? `Champs remplis : ${lookup.filled.join(", ")}. Vérifiez-les avant d'enregistrer.` : "Vos champs étaient déjà remplis : rien n'a été modifié."}
                  {lookup.resume && f.resume !== lookup.resume && (
                    <button type="button" className="ml-2 underline font-semibold" onClick={() => setF((p) => ({ ...p, resume: lookup.resume, source_resume: lookup.source }))}>
                      Remplacer le résumé par celui trouvé
                    </button>
                  )}
                </span>
              </p>
            )}
            {lookup.state === "none" && (
              <p className="text-gray-500">{lookup.error || "Aucune fiche trouvée sur Internet pour ce livre : saisissez le résumé à la main."}</p>
            )}
          </div>

          <Section title="Titres">
            <div className="grid grid-cols-1 sm:grid-cols-3 gap-4">
              <Field label="Titre propre *" className="sm:col-span-2">
                <input className={input} required value={f.titre} onChange={set("titre")}
                  onBlur={() => !f.id && !f.resume && searchInternet({ auto: true })} />
              </Field>
              <Field label="Type de document">
                <select className={input} value={f.type_document} onChange={set("type_document")}>
                  <option value="livre">Livre / manuel</option>
                  <option value="memoire">Mémoire</option>
                  <option value="these">Thèse</option>
                  <option value="revue">Revue / périodique</option>
                </select>
              </Field>
              <Field label="Sous-titre" className="sm:col-span-2"><input className={input} value={f.sous_titre} onChange={set("sous_titre")} placeholder="Complément du titre" /></Field>
              <Field label="Titre parallèle" hint="Le titre dans une autre langue, s'il figure sur le livre.">
                <input className={input} value={f.titre_parallele} onChange={set("titre_parallele")} />
              </Field>
            </div>
          </Section>

          <Section title="Responsabilité et édition">
            <div className="grid grid-cols-1 sm:grid-cols-3 gap-4">
              <Field label="Auteur principal *" className="sm:col-span-2" hint="NOM Prénom, ou plusieurs auteurs séparés par des virgules.">
                <input className={input} required value={f.auteur} onChange={set("auteur")} />
              </Field>
              <Field label="Année d'édition">
                <input className={input} type="number" min="1450" max="2100" value={f.annee} onChange={set("annee")} />
              </Field>
              <Field group label="Éditeur" className="sm:col-span-3" hint="Choisissez dans la liste ; s'il n'y figure pas, ajoutez-le avec son adresse.">
                <PublisherField value={f.editeur} onChange={(v) => setF((p) => ({ ...p, editeur: v }))} />
              </Field>
            </div>
          </Section>

          <Section title="Classement et cote">
            <div className="grid grid-cols-1 sm:grid-cols-3 gap-4">
              <Field group label="Sujet (indice Dewey)">
                <DeweyField value={f.indice_dewey} onChange={(v) => setF((p) => ({ ...p, indice_dewey: v }))} />
              </Field>
              <Field label="Cote SIGB" hint={coteAuto ? "Calculée : indice + 3 lettres de l'auteur." : "Saisie à la main."}>
                <div className="flex gap-2">
                  <input className={`${input} font-mono font-bold`} value={f.cote}
                    onChange={(e) => { setCoteAuto(false); setF((p) => ({ ...p, cote: e.target.value })); }} placeholder="658.8 KOT" />
                  {!coteAuto && f.indice_dewey && (
                    <button type="button" title="Recalculer la cote" onClick={() => setCoteAuto(true)}
                      className="px-2.5 rounded-xl bg-gray-100 dark:bg-navy-700 text-sky-deep dark:text-sky-light"><Check size={14} /></button>
                  )}
                </div>
              </Field>
              <Field label="Catégorie *">
                <input className={input} required list="doc-categories" value={f.categorie} onChange={set("categorie")} placeholder="Informatique, Marketing…" />
                <datalist id="doc-categories">{categories.map((c) => <option key={c.id} value={c.nom} />)}</datalist>
              </Field>
              <Field label="Emplacement (rayon / étagère)" className="sm:col-span-2">
                <input className={input} value={f.localisation} onChange={set("localisation")} placeholder="Rayon 3 — étagère B" />
              </Field>
              {!f.id && (
                <Field label="Exemplaires à créer" hint="Chaque exemplaire reçoit son code-barres.">
                  <input className={`${input} font-bold`} type="number" min="0" max="100" value={f.nb_exemplaires} onChange={set("nb_exemplaires")} />
                </Field>
              )}
            </div>
          </Section>

          <Section title="Description physique">
            <div className="grid grid-cols-1 sm:grid-cols-4 gap-4">
              <Field label="Collation (pages)">
                <div className="relative">
                  <input className={`${input} pr-8`} type="number" min="1" value={f.nb_pages} onChange={set("nb_pages")} />
                  <span className="absolute right-3 top-1/2 -translate-y-1/2 text-gray-400">p.</span>
                </div>
              </Field>
              <Field label="Format (hauteur)">
                <div className="relative">
                  <input className={`${input} pr-9`} value={String(f.format).replace(/\s*cm$/, "")}
                    onChange={(e) => setF((p) => ({ ...p, format: e.target.value.trim() ? `${e.target.value.replace(/\s*cm$/, "")} cm` : "" }))} placeholder="24" />
                  <span className="absolute right-3 top-1/2 -translate-y-1/2 text-gray-400">cm</span>
                </div>
              </Field>
              <Field label="Illustrations">
                <select className={input} value={f.illustrations} onChange={set("illustrations")}>
                  <option value="">Sans illustration</option>
                  <option value="ill.">Noir et blanc (ill.)</option>
                  <option value="ill. en coul.">En couleur (ill. en coul.)</option>
                </select>
              </Field>
              <Field label="Langue">
                <select className={input} value={LANGUES.includes(f.langue) ? f.langue : "Autre"} onChange={set("langue")}>
                  {LANGUES.map((l) => <option key={l}>{l}</option>)}
                </select>
              </Field>
            </div>
            {(f.nb_pages || f.format || f.illustrations) && (
              <p className="text-gray-500">
                Notice : <span className="font-mono text-navy-800 dark:text-white">{[f.nb_pages && `${f.nb_pages} p.`, f.illustrations, f.format].filter(Boolean).join(" ; ").replace(/ ; (ill)/, " : $1")}</span>
              </p>
            )}
          </Section>

          <Section title="Contenu">
            <Field label="Résumé" hint={f.source_resume ? `Résumé récupéré sur ${f.source_resume} — relisez-le.` : "Rempli automatiquement quand le livre est trouvé sur Internet."}>
              <textarea className={input} rows="5" value={f.resume} onChange={(e) => setF((p) => ({ ...p, resume: e.target.value, source_resume: p.source_resume && e.target.value ? p.source_resume : "" }))} />
            </Field>
            <Field label="Mots-clés (séparés par des virgules)">
              <input className={input} value={f.mots_cles} onChange={set("mots_cles")} placeholder="marketing, stratégie, communication…" />
            </Field>
          </Section>

          <div className="flex items-center justify-end gap-3 pt-4 border-t border-gray-200 dark:border-navy-700">
            <button type="button" onClick={onCancel} className="px-5 py-2.5 rounded-xl font-semibold bg-gray-100 dark:bg-navy-700 text-gray-600 dark:text-gray-300">Annuler</button>
            <button type="submit" disabled={saving} className="px-6 py-2.5 rounded-xl font-bold bg-sky-brand hover:bg-sky-deep text-white shadow-md disabled:opacity-60">
              {saving ? "Enregistrement…" : "Enregistrer"}
            </button>
          </div>
        </form>
      </div>
    </div>
  );
}
