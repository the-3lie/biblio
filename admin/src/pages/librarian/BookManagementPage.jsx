import React, { useState, useEffect } from "react";
import {
  BookOpen,
  Plus,
  Search,
  Edit,
  Trash2,
  Layers,
  Barcode,
  X,
  MapPin,
  CheckCircle2,
  Tag,
  FileText,
} from "lucide-react";
import api from "../../services/api";
import StatusBadge from "../../components/common/StatusBadge";
import { showToast } from "../../components/common/Toast";
import { useAuth } from "../../context/AuthContext";
import DocumentForm, { EMPTY_DOC } from "../../components/librarian/DocumentForm";

// Les 24 derniers mois, pour consulter les ajouts récents ou plus anciens
const MOIS = Array.from({ length: 24 }, (_, i) => {
  const d = new Date();
  d.setDate(1);
  d.setMonth(d.getMonth() - i);
  const v = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}`;
  const l = d.toLocaleDateString("fr-FR", { month: "long", year: "numeric" });
  return { v, l: l.charAt(0).toUpperCase() + l.slice(1) };
});

const PAGE = 100;

export default function BookManagementPage() {
  const { isAdmin } = useAuth();
  const [documents, setDocuments] = useState([]);
  const [total, setTotal] = useState(0);
  const [categories, setCategories] = useState([]);
  const [loading, setLoading] = useState(true);
  const [search, setSearch] = useState("");

  // Formulaire de catalogage (création / modification)
  const [docForm, setDocForm] = useState(null);
  // Ajouts par mois : « » = tous, sinon AAAA-MM ; tri récent → ancien ou l'inverse
  const [mois, setMois] = useState("");
  const [tri, setTri] = useState("recent");

  // Modal Manage Copies (Exemplaires)
  const [copiesModalDoc, setCopiesModalDoc] = useState(null); // Selected document
  const [docCopies, setDocCopies] = useState([]);
  const [newCopyState, setNewCopyState] = useState("neuf");

  useEffect(() => {
    api.getTaxonomies("categories").then((c) => setCategories(Array.isArray(c) ? c : [])).catch(() => setCategories([]));
  }, []);

  // Recherche côté serveur (le catalogue compte plusieurs milliers de notices), 300 ms après la frappe
  useEffect(() => {
    const t = setTimeout(() => loadDocs(), 300);
    return () => clearTimeout(t);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [search, mois, tri]);

  const loadDocs = async (more = false) => {
    setLoading(true);
    try {
      const { items, total: n } = await api.searchDocuments({ q: search.trim(), mois, tri, limit: PAGE, offset: more ? documents.length : 0 });
      setDocuments((prev) => (more ? [...prev, ...items] : items));
      setTotal(n);
    } catch (e) {
      showToast(e.message || "Erreur de chargement des documents", "error");
    } finally {
      setLoading(false);
    }
  };

  const openDocModal = async (row = null) => {
    if (!row) {
      setDocForm({ ...EMPTY_DOC, categorie: categories[0]?.nom || "" });
      return;
    }
    // La liste ne contient qu'un résumé abrégé : on charge la notice complète avant de la modifier
    try {
      const doc = await api.getDocumentById(row.id);
      const clean = Object.fromEntries(Object.keys(EMPTY_DOC).map((k) => [k, doc[k] ?? EMPTY_DOC[k]]));
      setDocForm({ ...clean, id: doc.id, nb_exemplaires: 1 });
    } catch (e) {
      showToast(e.message || "Notice introuvable", "error");
    }
  };

  const handleSaveDoc = async (data) => {
    try {
      if (data.id) {
        await api.updateDocument(data);
        showToast("Notice modifiée", "success");
      } else {
        await api.createDocument(data);
        showToast(`« ${data.titre} » ajouté au catalogue`, "success");
      }
      setDocForm(null);
      loadDocs();
    } catch (err) {
      showToast(err.message || "Erreur lors de l'enregistrement", "error");
    }
  };

  const handleDeleteDoc = async (id) => {
    if (!confirm("Êtes-vous sûr de vouloir supprimer définitivement cet ouvrage et tous ses exemplaires ?"))
      return;
    try {
      await api.deleteDocument(id);
      showToast("Document supprimé avec succès.", "info");
      loadDocs();
    } catch (err) {
      showToast(err.message || "Erreur lors de la suppression", "error");
    }
  };

  // Manage Copies methods
  const openCopiesModal = async (doc) => {
    setCopiesModalDoc(doc);
    try {
      const copies = await api.getCopiesByDocument(doc.id);
      setDocCopies(Array.isArray(copies) ? copies : []);
    } catch (e) {
      showToast("Erreur lors de la récupération des exemplaires", "error");
    }
  };

  const handleAddCopy = async () => {
    if (!copiesModalDoc) return;
    try {
      await api.createCopy({
        document_id: copiesModalDoc.id,
        etat: newCopyState,
        statut: "disponible",
      });
      showToast("Nouvel exemplaire physique ajouté avec succès !", "success");
      const updated = await api.getCopiesByDocument(copiesModalDoc.id);
      setDocCopies(updated);
      loadDocs();
    } catch (err) {
      showToast(err.message || "Erreur", "error");
    }
  };

  const handleUpdateCopyStatus = async (copyId, newStatut, newEtat) => {
    try {
      await api.updateCopy({ id: copyId, statut: newStatut, etat: newEtat });
      showToast("Statut de l'exemplaire mis à jour", "success");
      const updated = await api.getCopiesByDocument(copiesModalDoc.id);
      setDocCopies(updated);
      loadDocs();
    } catch (err) {
      showToast(err.message || "Erreur", "error");
    }
  };

  const handleDeleteCopy = async (copyId) => {
    if (!confirm("Supprimer cet exemplaire ?")) return;
    try {
      await api.deleteCopy(copyId);
      showToast("Exemplaire supprimé", "info");
      const updated = await api.getCopiesByDocument(copiesModalDoc.id);
      setDocCopies(updated);
      loadDocs();
    } catch (e) {
      showToast("Erreur", "error");
    }
  };

  const filtered = documents;

  return (
    <div className="space-y-8">
      {/* Header */}
      <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-4">
        <div>
          <h1 className="font-display text-2xl sm:text-3xl font-bold text-navy-800 dark:text-white">
            Livres et exemplaires
          </h1>
          <p className="text-xs sm:text-sm text-gray-500 dark:text-gray-400 mt-1">
            Enregistrez les notices documentaires, gérez les cotes et suivez l'état physique de chaque exemplaire.
          </p>
        </div>
        <button
          onClick={() => openDocModal()}
          className="px-5 py-2.5 rounded-xl bg-sky-brand hover:bg-sky-deep text-white text-xs font-bold uppercase tracking-wider shadow-md flex items-center gap-1.5 transition-all self-start sm:self-auto"
        >
          <Plus size={16} /> Ajouter un document
        </button>
      </div>

      {/* Search and Table */}
      <div className="bg-white dark:bg-navy-800 rounded-3xl border border-gray-200 dark:border-navy-700/80 shadow-sm overflow-hidden">
        <div className="p-6 border-b border-gray-200 dark:border-navy-700 flex flex-wrap items-center justify-between gap-4">
          <div className="relative w-full max-w-md">
            <Search size={16} className="absolute left-3.5 top-1/2 -translate-y-1/2 text-gray-400" />
            <input
              type="text"
              value={search}
              onChange={(e) => setSearch(e.target.value)}
              placeholder="Rechercher par titre, auteur, ISBN, cote..."
              className="w-full pl-10 pr-4 py-2.5 rounded-xl bg-gray-50 dark:bg-navy-900 border border-gray-200 dark:border-navy-700 text-xs text-navy-800 dark:text-white outline-none"
            />
          </div>
          <div className="flex items-center gap-2 flex-wrap">
            <select value={mois} onChange={(e) => setMois(e.target.value)} aria-label="Mois d'ajout"
              className="px-3 py-2.5 rounded-xl bg-gray-50 dark:bg-navy-900 border border-gray-200 dark:border-navy-700 text-xs text-navy-800 dark:text-white outline-none">
              <option value="">Tous les ajouts</option>
              {MOIS.map((m) => <option key={m.v} value={m.v}>Ajoutés en {m.l}</option>)}
            </select>
            <select value={tri} onChange={(e) => setTri(e.target.value)} aria-label="Ordre"
              className="px-3 py-2.5 rounded-xl bg-gray-50 dark:bg-navy-900 border border-gray-200 dark:border-navy-700 text-xs text-navy-800 dark:text-white outline-none">
              <option value="recent">Plus récents d'abord</option>
              <option value="ancien">Plus anciens d'abord</option>
            </select>
          </div>
          <span className="text-xs text-gray-500 font-medium">
            {loading ? "Recherche…" : `${total.toLocaleString("fr-FR")} document${total > 1 ? "s" : ""}${search ? " trouvé" + (total > 1 ? "s" : "") : " au catalogue"}`}
          </span>
        </div>

        <div className="overflow-x-auto">
          <table className="w-full text-left text-xs">
            <thead className="bg-gray-50 dark:bg-navy-900 text-gray-500 dark:text-gray-400 uppercase tracking-wider font-bold border-b border-gray-200 dark:border-navy-700">
              <tr>
                <th className="px-6 py-4">Titre & Auteur</th>
                <th className="px-6 py-4">Catégorie</th>
                <th className="px-6 py-4">Cote / Rayon</th>
                <th className="px-6 py-4">Exemplaires</th>
                <th className="px-6 py-4">Disponibilité</th>
                <th className="px-6 py-4">Ajouté le</th>
                <th className="px-6 py-4 text-right">Actions</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-gray-100 dark:divide-navy-700/60 text-gray-600 dark:text-gray-300">
              {filtered.map((d) => (
                <tr key={d.id} className="hover:bg-gray-50/60 dark:hover:bg-navy-700/30 transition-colors">
                  <td className="px-6 py-4">
                    <p className="font-bold text-navy-800 dark:text-white text-sm">{d.titre}</p>
                    {d.sous_titre && <p className="text-[11px] text-gray-500 italic">{d.sous_titre}</p>}
                    <p className="text-[11px] text-gray-400">
                      {d.auteur} {d.annee ? `• ${d.annee}` : ""} {d.isbn ? `• ISBN: ${d.isbn}` : ""}
                    </p>
                  </td>
                  <td className="px-6 py-4">
                    <span className="px-2.5 py-1 rounded-full bg-gray-100 dark:bg-navy-700 text-gray-700 dark:text-gray-300 font-medium text-[11px]">
                      {d.categorie}
                    </span>
                  </td>
                  <td className="px-6 py-4">
                    <span className="font-mono font-bold text-navy-800 dark:text-white block">
                      {d.cote || "—"}
                    </span>
                    <span className="text-[10px] text-gray-400 block truncate max-w-[160px]">
                      {d.localisation || "Emplacement non renseigné"}
                    </span>
                  </td>
                  <td className="px-6 py-4">
                    <button
                      onClick={() => openCopiesModal(d)}
                      className="px-3 py-1.5 rounded-xl bg-sky-pale dark:bg-navy-700 text-sky-deep dark:text-sky-brand font-bold text-xs hover:bg-sky-100 flex items-center gap-1.5 transition-colors"
                      title="Gérer les exemplaires physiques de cet ouvrage"
                    >
                      <Layers size={14} />
                      <span>{d.copies_disponibles || 0} / {d.total_copies || 1} dispo</span>
                    </button>
                  </td>
                  <td className="px-6 py-4">
                    <StatusBadge status={d.disponible == 1 || (d.copies_disponibles > 0) ? "disponible" : "emprunte"} />
                  </td>
                  <td className="px-6 py-4 whitespace-nowrap text-gray-500">
                    {d.date_ajout ? new Date(d.date_ajout).toLocaleDateString("fr-FR", { day: "2-digit", month: "short", year: "numeric" }) : "—"}
                  </td>
                  <td className="px-6 py-4 text-right">
                    <div className="flex items-center justify-end gap-2">
                      <button
                        onClick={() => openDocModal(d)}
                        className="p-1.5 rounded-lg text-sky-600 hover:bg-sky-50 dark:hover:bg-navy-700 transition-colors"
                        title="Modifier la notice"
                      >
                        <Edit size={16} />
                      </button>
                      {isAdmin && (
                        <button
                          onClick={() => handleDeleteDoc(d.id)}
                          className="p-1.5 rounded-lg text-rose-500 hover:bg-rose-50 dark:hover:bg-navy-700 transition-colors"
                          title="Supprimer l'ouvrage"
                          aria-label={`Supprimer ${d.titre}`}
                        >
                          <Trash2 size={16} />
                        </button>
                      )}
                    </div>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>

          {!loading && filtered.length === 0 && (
            <div className="p-12 text-center text-sm text-gray-500">
              {search ? `Aucun document ne correspond à « ${search} ».` : mois ? "Aucun document ajouté ce mois-là." : "Le catalogue est vide : ajoutez un premier document."}
            </div>
          )}
          {documents.length < total && (
            <div className="p-4 text-center border-t border-gray-100 dark:border-navy-700">
              <button onClick={() => loadDocs(true)} disabled={loading} className="px-4 py-2 rounded-xl text-sm font-semibold text-sky-deep dark:text-sky-light hover:bg-sky-pale dark:hover:bg-navy-700 disabled:opacity-50">
                Afficher {Math.min(PAGE, total - documents.length)} documents de plus ({documents.length} sur {total.toLocaleString("fr-FR")})
              </button>
            </div>
          )}
        </div>
      </div>

      {docForm && (
        <DocumentForm initial={docForm} categories={categories} onCancel={() => setDocForm(null)} onSubmit={handleSaveDoc} />
      )}

      {/* Modal Manage Copies (Exemplaires multiples) */}
      {copiesModalDoc && (
        <div className="fixed inset-0 z-50 bg-black/60 backdrop-blur-sm flex items-center justify-center p-4">
          <div className="bg-white dark:bg-navy-800 rounded-3xl max-w-3xl w-full p-6 sm:p-8 border border-gray-200 dark:border-navy-700 shadow-2xl space-y-6 max-h-[90vh] overflow-y-auto">
            <div className="flex items-center justify-between border-b border-gray-200 dark:border-navy-700 pb-4">
              <div>
                <h3 className="font-display text-xl font-bold text-navy-800 dark:text-white">
                  Exemplaires Physiques — {copiesModalDoc.titre}
                </h3>
                <p className="text-xs text-gray-500">
                  Auteur : {copiesModalDoc.auteur} • Cote : {copiesModalDoc.cote || "ROM"}
                </p>
              </div>
              <button onClick={() => setCopiesModalDoc(null)} className="text-gray-400 hover:text-white p-1">
                <X size={20} />
              </button>
            </div>

            {/* Add New Copy form */}
            <div className="p-4 rounded-2xl bg-gray-50 dark:bg-navy-900 border border-gray-100 dark:border-navy-700/60 flex items-center justify-between gap-4 flex-wrap text-xs">
              <span className="font-bold text-navy-800 dark:text-white">
                Ajouter un nouvel exemplaire physique :
              </span>
              <div className="flex items-center gap-3">
                <select
                  value={newCopyState}
                  onChange={(e) => setNewCopyState(e.target.value)}
                  className="px-3 py-2 rounded-xl bg-white dark:bg-navy-800 border border-gray-200 dark:border-navy-700 outline-none"
                >
                  <option value="neuf">État : Neuf</option>
                  <option value="bon">État : Bon</option>
                  <option value="moyen">État : Moyen</option>
                  <option value="abime">État : Abîmé</option>
                </select>
                <button
                  onClick={handleAddCopy}
                  className="px-4 py-2 rounded-xl bg-emerald-600 hover:bg-emerald-700 text-white font-bold transition-all shadow-sm"
                >
                  + Ajouter exemplaire
                </button>
              </div>
            </div>

            {/* Copies list */}
            <div className="rounded-2xl border border-gray-200 dark:border-navy-700 overflow-hidden">
              <table className="w-full text-left text-xs">
                <thead className="bg-gray-50 dark:bg-navy-900 text-gray-500 uppercase tracking-wider font-bold border-b border-gray-200 dark:border-navy-700">
                  <tr>
                    <th className="px-4 py-3">N° Ex.</th>
                    <th className="px-4 py-3">Code-barre</th>
                    <th className="px-4 py-3">État physique</th>
                    <th className="px-4 py-3">Statut actuel</th>
                    <th className="px-4 py-3 text-right">Actions</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-gray-100 dark:divide-navy-700 text-gray-600 dark:text-gray-300">
                  {docCopies.map((c) => (
                    <tr key={c.id}>
                      <td className="px-4 py-3 font-bold text-navy-800 dark:text-white">
                        Exemplaire #{c.numero_exemplaire}
                      </td>
                      <td className="px-4 py-3 font-mono text-sky-deep dark:text-sky-brand">
                        {c.code_barre}
                      </td>
                      <td className="px-4 py-3">
                        <select
                          value={c.etat}
                          onChange={(e) => handleUpdateCopyStatus(c.id, c.statut, e.target.value)}
                          className="px-2 py-1 rounded bg-gray-50 dark:bg-navy-900 border border-gray-200 dark:border-navy-700"
                        >
                          <option value="neuf">Neuf</option>
                          <option value="bon">Bon</option>
                          <option value="moyen">Moyen</option>
                          <option value="abime">Abîmé</option>
                        </select>
                      </td>
                      <td className="px-4 py-3">
                        <select
                          value={c.statut}
                          onChange={(e) => handleUpdateCopyStatus(c.id, e.target.value, c.etat)}
                          className="px-2 py-1 rounded bg-gray-50 dark:bg-navy-900 border border-gray-200 dark:border-navy-700"
                        >
                          <option value="disponible">Disponible</option>
                          {/* Attribués automatiquement par la circulation */}
                          <option value="emprunte" disabled={c.statut !== "emprunte"}>Emprunté</option>
                          <option value="reserve" disabled={c.statut !== "reserve"}>Réservé</option>
                          <option value="maintenance">Maintenance</option>
                          <option value="perdu">Perdu</option>
                        </select>
                      </td>
                      <td className="px-4 py-3 text-right">
                        {isAdmin && (
                          <button
                            onClick={() => handleDeleteCopy(c.id)}
                            className="p-1 text-rose-500 hover:text-rose-700"
                            title="Supprimer cet exemplaire"
                            aria-label={`Supprimer l'exemplaire ${c.code_barre}`}
                          >
                            <Trash2 size={15} />
                          </button>
                        )}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>

              {docCopies.length === 0 && (
                <div className="p-6 text-center text-xs text-gray-500">
                  Aucun exemplaire physique renseigné pour ce titre.
                </div>
              )}
            </div>

            <div className="flex justify-end pt-2">
              <button
                onClick={() => setCopiesModalDoc(null)}
                className="px-5 py-2 rounded-xl bg-gray-100 dark:bg-navy-700 text-xs font-semibold"
              >
                Fermer
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
