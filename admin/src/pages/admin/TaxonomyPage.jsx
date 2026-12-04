import React, { useState, useEffect } from "react";
import { Layers, Plus, Edit, Trash2, X, MapPin, BookOpen, Users, Bookmark, Globe, Search, Loader2 } from "lucide-react";
import api from "../../services/api";
import { showToast } from "../../components/common/Toast";
import { useAuth } from "../../context/AuthContext";

export default function TaxonomyPage() {
  const { isAdmin } = useAuth(); // le bibliothécaire consulte, l'administrateur modifie
  const [currentTab, setCurrentTab] = useState("categories"); // 'categories', 'authors', 'publishers', 'locations'
  const [items, setItems] = useState([]);
  const [loading, setLoading] = useState(true);
  const [showModal, setShowModal] = useState(false);
  const [formData, setFormData] = useState({ id: null, nom: "", code: "", description: "", ville: "", salle: "", rayon: "" });
  const [q, setQ] = useState("");
  const [world, setWorld] = useState(null); // avancement de l'import du répertoire mondial des éditeurs

  useEffect(() => {
    const t = setTimeout(() => loadTaxonomies(), currentTab === "publishers" ? 300 : 0);
    return () => clearTimeout(t);
  }, [currentTab, q]);

  // Suivi de l'import mondial tant qu'il tourne
  useEffect(() => {
    if (!isAdmin || currentTab !== "publishers") return;
    let stop = false;
    const tick = async () => {
      try {
        const j = await api.getWorldPublishersImport();
        if (stop) return;
        setWorld(j);
        if (j.running) setTimeout(tick, 3000);
        else if (j.fin) loadTaxonomies();
      } catch { /* ignore */ }
    };
    tick();
    return () => { stop = true; };
  }, [currentTab, isAdmin]);

  const startWorldImport = async () => {
    if (!confirm("Ajouter au référentiel les maisons d'édition du monde entier (source : Wikidata) ? L'opération prend quelques minutes et n'efface rien.")) return;
    try {
      setWorld(await api.importWorldPublishers());
      const poll = async () => {
        const j = await api.getWorldPublishersImport();
        setWorld(j);
        if (j.running) setTimeout(poll, 3000);
        else { loadTaxonomies(); showToast(`${j.ajoutes} éditeur(s) ajouté(s)`, "success"); }
      };
      setTimeout(poll, 3000);
    } catch (e) {
      showToast(e.message || "Import impossible", "error");
    }
  };

  const loadTaxonomies = async () => {
    setLoading(true);
    try {
      const data = currentTab === "publishers" && q.trim()
        ? await api.getTaxonomies(`publishers&q=${encodeURIComponent(q.trim())}`)
        : await api.getTaxonomies(currentTab);
      setItems(Array.isArray(data) ? data : []);
    } catch (e) {
      showToast("Erreur lors du chargement des données", "error");
    } finally {
      setLoading(false);
    }
  };

  const openModal = (item = null) => {
    if (item) {
      setFormData({
        id: item.id,
        nom: item.nom,
        code: item.code || "",
        description: item.description || item.biographie || "",
        ville: item.ville || "",
        pays: item.pays || "",
        adresse1: item.adresse1 || "",
        adresse2: item.adresse2 || "",
        code_postal: item.code_postal || "",
        site_web: item.site_web || "",
        salle: item.salle || "",
        rayon: item.rayon || "",
      });
    } else {
      setFormData({
        id: null,
        nom: "",
        code: "",
        description: "",
        ville: "",
        pays: "Côte d'Ivoire",
        adresse1: "",
        adresse2: "",
        code_postal: "",
        site_web: "",
        salle: "",
        rayon: "",
      });
    }
    setShowModal(true);
  };

  const handleSave = async (e) => {
    e.preventDefault();
    const site = String(formData.site_web || "").trim();
    const data = { ...formData, site_web: site && !/^https?:\/\//i.test(site) ? `https://${site}` : site };
    if (currentTab !== "publishers") ["pays", "adresse1", "adresse2", "code_postal", "site_web"].forEach((k) => delete data[k]);
    try {
      if (formData.id) {
        await api.updateTaxonomy(currentTab, data);
        showToast("Élément modifié avec succès !", "success");
      } else {
        await api.createTaxonomy(currentTab, data);
        showToast("Élément ajouté avec succès !", "success");
      }
      setShowModal(false);
      loadTaxonomies();
    } catch (err) {
      showToast(err.message || "Erreur lors de l'enregistrement", "error");
    }
  };

  const handleDelete = async (id) => {
    if (!confirm("Supprimer cet élément ?")) return;
    try {
      await api.deleteTaxonomy(currentTab, id);
      showToast("Élément supprimé", "info");
      loadTaxonomies();
    } catch (err) {
      showToast(err.message || "Erreur", "error");
    }
  };

  return (
    <div className="space-y-8">
      <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-4">
        <div>
          <h1 className="font-display text-2xl sm:text-3xl font-bold text-navy-800 dark:text-white">
            Référentiels et codes
          </h1>
          <p className="text-sm text-gray-500 dark:text-gray-400 mt-1 max-w-2xl">
            {isAdmin
              ? "Catégories (avec leur code), auteurs, éditeurs et emplacements utilisés pour cataloguer les livres."
              : "Consultez les codes des catégories et les emplacements pour composer la cote des livres. Seul l'administrateur peut les modifier."}
          </p>
        </div>
        {isAdmin && <button
          onClick={() => openModal()}
          className="px-5 py-2.5 rounded-xl bg-sky-brand hover:bg-sky-deep text-white text-xs font-bold uppercase tracking-wider shadow-md flex items-center gap-1.5 transition-all self-start sm:self-auto"
        >
          <Plus size={16} /> Ajouter
        </button>}
      </div>

      {/* Tabs */}
      <div className="flex items-center gap-2 border-b border-gray-200 dark:border-navy-700 pb-3 text-xs">
        {[
          { id: "categories", label: "Catégories Thématiques", icon: Layers },
          { id: "authors", label: "Auteurs", icon: Users },
          { id: "publishers", label: "Maisons d'Édition", icon: BookOpen },
          { id: "locations", label: "Rayons & Emplacements", icon: MapPin },
        ].map((t) => {
          const Icon = t.icon;
          const active = currentTab === t.id;
          return (
            <button
              key={t.id}
              onClick={() => setCurrentTab(t.id)}
              className={`flex items-center gap-2 px-4 py-2.5 rounded-xl font-bold transition-all ${
                active
                  ? "bg-navy-800 dark:bg-sky-brand text-white shadow-sm"
                  : "text-gray-500 dark:text-gray-400 hover:bg-gray-100 dark:hover:bg-navy-700"
              }`}
            >
              <Icon size={16} />
              <span>{t.label}</span>
            </button>
          );
        })}
      </div>

      {currentTab === "publishers" && (
        <div className="flex flex-col sm:flex-row sm:items-center gap-3 justify-between">
          <div className="relative w-full max-w-md">
            <Search size={16} className="absolute left-3.5 top-1/2 -translate-y-1/2 text-gray-400" />
            <input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Rechercher un éditeur ou un pays…"
              className="w-full pl-10 pr-4 py-2.5 rounded-xl bg-white dark:bg-navy-800 border border-gray-200 dark:border-navy-700 text-xs text-navy-800 dark:text-white outline-none" />
          </div>
          {isAdmin && (
            <div className="flex items-center gap-3 text-xs">
              {world?.running ? (
                <span className="flex items-center gap-2 text-sky-deep dark:text-sky-light font-semibold">
                  <Loader2 size={14} className="animate-spin" /> Import mondial : {world.pays} ({world.done}/{world.total}) — {world.ajoutes} ajouté(s)
                </span>
              ) : (
                <>
                  {world?.en_base != null && <span className="text-gray-500">{Number(world.en_base).toLocaleString("fr-FR")} éditeurs en base</span>}
                  <button onClick={startWorldImport} className="px-4 py-2.5 rounded-xl bg-navy-800 dark:bg-sky-brand text-white font-bold flex items-center gap-2">
                    <Globe size={15} /> Importer les éditeurs du monde
                  </button>
                </>
              )}
            </div>
          )}
        </div>
      )}

      {/* Table */}
      <div className="bg-white dark:bg-navy-800 rounded-3xl border border-gray-200 dark:border-navy-700/80 shadow-sm overflow-hidden">
        <table className="w-full text-left text-xs">
          <thead className="bg-gray-50 dark:bg-navy-900 text-gray-500 uppercase tracking-wider font-bold border-b border-gray-200 dark:border-navy-700">
            <tr>
              <th className="px-6 py-4">Nom / Intitulé</th>
              <th className="px-6 py-4">Détails / Code</th>
              <th className="px-6 py-4 text-right">{isAdmin ? "Actions" : ""}</th>
            </tr>
          </thead>
          <tbody className="divide-y divide-gray-100 dark:divide-navy-700/60 text-gray-600 dark:text-gray-300">
            {items.map((it) => (
              <tr key={it.id} className="hover:bg-gray-50/60 dark:hover:bg-navy-700/30 transition-colors">
                <td className="px-6 py-4 font-bold text-navy-800 dark:text-white text-sm">
                  {it.nom}
                </td>
                <td className="px-6 py-4 text-gray-500 dark:text-gray-300">
                  {it.code && <span className="font-mono font-semibold text-navy-900 bg-sky-pale dark:bg-navy-700 dark:text-white px-2 py-0.5 rounded mr-2">{it.code}</span>}
                  {currentTab === "locations"
                    ? [it.batiment, it.salle && `salle ${it.salle}`, it.rayon && `rayon ${it.rayon}`, it.etagere && `étagère ${it.etagere}`].filter(Boolean).join(" · ") || "—"
                    : it.description || it.biographie || it.nationalite || [it.ville, it.pays].filter(Boolean).join(", ") || "—"}
                </td>
                <td className="px-6 py-4 text-right">
                  {isAdmin && <div className="flex items-center justify-end gap-2">
                    <button
                      onClick={() => openModal(it)}
                      className="p-1.5 rounded-lg text-sky-600 hover:bg-sky-50 dark:hover:bg-navy-700"
                    >
                      <Edit size={16} />
                    </button>
                    <button
                      onClick={() => handleDelete(it.id)}
                      className="p-1.5 rounded-lg text-rose-500 hover:bg-rose-50 dark:hover:bg-navy-700"
                      aria-label={`Supprimer ${it.nom}`}
                    >
                      <Trash2 size={16} />
                    </button>
                  </div>}
                </td>
              </tr>
            ))}
          </tbody>
        </table>

        {items.length === 0 && (
          <div className="p-12 text-center text-xs text-gray-500">
            Aucun élément répertorié.
          </div>
        )}
      </div>

      {showModal && (
        <div className="fixed inset-0 z-50 bg-black/60 backdrop-blur-sm flex items-center justify-center p-4">
          <div className="bg-white dark:bg-navy-800 rounded-3xl max-w-md w-full p-6 sm:p-8 border border-gray-200 dark:border-navy-700 shadow-2xl space-y-4">
            <div className="flex items-center justify-between border-b border-gray-200 dark:border-navy-700 pb-3">
              <h3 className="font-display text-lg font-bold text-navy-800 dark:text-white">
                {formData.id ? "Modifier l'élément" : "Ajouter un élément"} ({currentTab})
              </h3>
              <button onClick={() => setShowModal(false)} className="text-gray-400 hover:text-white p-1">
                <X size={20} />
              </button>
            </div>

            <form onSubmit={handleSave} className="space-y-4 text-xs">
              <div>
                <label className="block font-semibold mb-1">Nom / Désignation *</label>
                <input
                  type="text"
                  required
                  value={formData.nom}
                  onChange={(e) => setFormData({ ...formData, nom: e.target.value })}
                  className="w-full px-3 py-2.5 rounded-xl bg-gray-50 dark:bg-navy-900 border border-gray-200 dark:border-navy-700 outline-none"
                />
              </div>

              {currentTab === "categories" && (
                <>
                  <div>
                    <label className="block font-semibold mb-1">Code abrégé</label>
                    <input
                      type="text"
                      placeholder="Ex: INFO-GL"
                      value={formData.code}
                      onChange={(e) => setFormData({ ...formData, code: e.target.value })}
                      className="w-full px-3 py-2.5 rounded-xl bg-gray-50 dark:bg-navy-900 border border-gray-200 dark:border-navy-700 outline-none font-mono"
                    />
                  </div>
                  <div>
                    <label className="block font-semibold mb-1">Description</label>
                    <textarea
                      rows="2"
                      value={formData.description}
                      onChange={(e) => setFormData({ ...formData, description: e.target.value })}
                      className="w-full p-3 rounded-xl bg-gray-50 dark:bg-navy-900 border border-gray-200 dark:border-navy-700 outline-none"
                    ></textarea>
                  </div>
                </>
              )}

              {currentTab === "publishers" && (
                <div className="grid grid-cols-2 gap-3">
                  {[
                    ["adresse1", "Adresse 1", "Rue, immeuble…", 2],
                    ["adresse2", "Adresse 2", "Boîte postale, complément…", 2],
                    ["code_postal", "Code postal (CP)", "01 BP 1234", 1],
                    ["ville", "Ville", "Abidjan", 1],
                    ["pays", "Pays", "Côte d'Ivoire", 1],
                    ["site_web", "Site web", "https://…", 1],
                  ].map(([k, label, ph, span]) => (
                    <div key={k} className={span === 2 ? "col-span-2" : ""}>
                      <label className="block font-semibold mb-1">{label}</label>
                      <input type="text" placeholder={ph} value={formData[k] || ""}
                        onChange={(e) => setFormData({ ...formData, [k]: e.target.value })}
                        className="w-full px-3 py-2.5 rounded-xl bg-gray-50 dark:bg-navy-900 border border-gray-200 dark:border-navy-700 outline-none" />
                    </div>
                  ))}
                </div>
              )}

              {currentTab === "locations" && (
                <div className="grid grid-cols-2 gap-3">
                  <div>
                    <label className="block font-semibold mb-1">Salle / Étage</label>
                    <input
                      type="text"
                      placeholder="Salle A"
                      value={formData.salle}
                      onChange={(e) => setFormData({ ...formData, salle: e.target.value })}
                      className="w-full px-3 py-2.5 rounded-xl bg-gray-50 dark:bg-navy-900 border border-gray-200 dark:border-navy-700 outline-none"
                    />
                  </div>
                  <div>
                    <label className="block font-semibold mb-1">Rayon / Étagère</label>
                    <input
                      type="text"
                      placeholder="Rayon 3"
                      value={formData.rayon}
                      onChange={(e) => setFormData({ ...formData, rayon: e.target.value })}
                      className="w-full px-3 py-2.5 rounded-xl bg-gray-50 dark:bg-navy-900 border border-gray-200 dark:border-navy-700 outline-none"
                    />
                  </div>
                </div>
              )}

              <div className="flex items-center justify-end gap-2 pt-4 border-t border-gray-200 dark:border-navy-700">
                <button
                  type="button"
                  onClick={() => setShowModal(false)}
                  className="px-4 py-2 rounded-xl text-gray-500 bg-gray-100 dark:bg-navy-700"
                >
                  Annuler
                </button>
                <button
                  type="submit"
                  className="px-5 py-2 rounded-xl bg-sky-brand hover:bg-sky-deep text-white font-bold"
                >
                  Enregistrer
                </button>
              </div>
            </form>
          </div>
        </div>
      )}
    </div>
  );
}
