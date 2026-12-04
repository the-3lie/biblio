// Classification décimale de Dewey : la norme des bibliothèques pour ranger les livres par sujet.
// La cote d'un livre = indice Dewey + 3 premières lettres du nom de l'auteur (ex. 658.8 KOT).
// Liste des sujets courants à l'IUA ; l'indice reste modifiable à la main pour plus de précision.
export const DEWEY = [
  { indice: "000", sujet: "Généralités, ouvrages de référence" },
  { indice: "004", sujet: "Informatique (généralités, matériel)" },
  { indice: "005.1", sujet: "Programmation, génie logiciel" },
  { indice: "005.4", sujet: "Systèmes d'exploitation" },
  { indice: "005.7", sujet: "Bases de données" },
  { indice: "005.8", sujet: "Sécurité informatique" },
  { indice: "004.6", sujet: "Réseaux informatiques" },
  { indice: "006.3", sujet: "Intelligence artificielle" },
  { indice: "006.7", sujet: "Multimédia, web" },
  { indice: "020", sujet: "Bibliothéconomie, documentation" },
  { indice: "070", sujet: "Journalisme, médias, édition" },
  { indice: "100", sujet: "Philosophie, psychologie" },
  { indice: "150", sujet: "Psychologie" },
  { indice: "200", sujet: "Religion" },
  { indice: "300", sujet: "Sciences sociales" },
  { indice: "302.2", sujet: "Communication" },
  { indice: "302.23", sujet: "Médias de masse" },
  { indice: "305", sujet: "Sociologie, groupes sociaux" },
  { indice: "320", sujet: "Science politique" },
  { indice: "327", sujet: "Relations internationales" },
  { indice: "330", sujet: "Économie" },
  { indice: "332", sujet: "Finance, banque, monnaie" },
  { indice: "336", sujet: "Finances publiques, fiscalité" },
  { indice: "338", sujet: "Production, économie industrielle" },
  { indice: "340", sujet: "Droit" },
  { indice: "342", sujet: "Droit constitutionnel et administratif" },
  { indice: "343", sujet: "Droit des affaires, droit fiscal" },
  { indice: "344", sujet: "Droit du travail, droit social" },
  { indice: "345", sujet: "Droit pénal" },
  { indice: "346", sujet: "Droit civil, droit commercial" },
  { indice: "341", sujet: "Droit international" },
  { indice: "350", sujet: "Administration publique" },
  { indice: "355", sujet: "Science militaire" },
  { indice: "360", sujet: "Problèmes et services sociaux" },
  { indice: "370", sujet: "Éducation, enseignement" },
  { indice: "380", sujet: "Commerce, transports, télécommunications" },
  { indice: "382", sujet: "Commerce international" },
  { indice: "384", sujet: "Télécommunications" },
  { indice: "390", sujet: "Coutumes, traditions" },
  { indice: "400", sujet: "Langues" },
  { indice: "420", sujet: "Langue anglaise" },
  { indice: "440", sujet: "Langue française" },
  { indice: "500", sujet: "Sciences" },
  { indice: "510", sujet: "Mathématiques" },
  { indice: "519.5", sujet: "Statistiques" },
  { indice: "530", sujet: "Physique" },
  { indice: "540", sujet: "Chimie" },
  { indice: "570", sujet: "Biologie" },
  { indice: "577", sujet: "Écologie, environnement" },
  { indice: "600", sujet: "Technologie, sciences appliquées" },
  { indice: "610", sujet: "Médecine, santé" },
  { indice: "620", sujet: "Ingénierie" },
  { indice: "621.3", sujet: "Électricité, électronique" },
  { indice: "621.38", sujet: "Télécommunications (technique)" },
  { indice: "630", sujet: "Agriculture" },
  { indice: "640", sujet: "Économie domestique, hôtellerie" },
  { indice: "650", sujet: "Gestion, management (généralités)" },
  { indice: "651", sujet: "Secrétariat, bureautique" },
  { indice: "657", sujet: "Comptabilité" },
  { indice: "658", sujet: "Management des entreprises" },
  { indice: "658.15", sujet: "Gestion financière" },
  { indice: "658.3", sujet: "Ressources humaines" },
  { indice: "658.4", sujet: "Direction, stratégie, gestion de projet" },
  { indice: "658.5", sujet: "Gestion de la production" },
  { indice: "658.7", sujet: "Logistique, achats" },
  { indice: "658.8", sujet: "Marketing" },
  { indice: "659.1", sujet: "Publicité" },
  { indice: "659.2", sujet: "Relations publiques" },
  { indice: "660", sujet: "Génie chimique, industrie" },
  { indice: "690", sujet: "Bâtiment, construction" },
  { indice: "700", sujet: "Arts" },
  { indice: "720", sujet: "Architecture" },
  { indice: "741.6", sujet: "Design graphique" },
  { indice: "770", sujet: "Photographie" },
  { indice: "780", sujet: "Musique" },
  { indice: "790", sujet: "Loisirs, sports, spectacles" },
  { indice: "800", sujet: "Littérature (généralités)" },
  { indice: "808", sujet: "Rhétorique, art d'écrire" },
  { indice: "820", sujet: "Littérature anglaise" },
  { indice: "840", sujet: "Littérature française" },
  { indice: "896", sujet: "Littérature africaine" },
  { indice: "900", sujet: "Histoire et géographie" },
  { indice: "910", sujet: "Géographie, voyages" },
  { indice: "960", sujet: "Histoire de l'Afrique" },
  { indice: "966.68", sujet: "Histoire de la Côte d'Ivoire" },
];

const strip = (s) => String(s || "").normalize("NFD").replace(/[̀-ͯ]/g, "");

/** 3 premières lettres du nom de famille de l'auteur, en majuscules (« Philip Kotler » ou « KOTLER, Philip » → KOT). */
export function lettresAuteur(auteur) {
  const premier = String(auteur || "").split(/[;/]| et |,(?=\s*[A-ZÀ-Ý][a-zà-ÿ]+\s+[A-ZÀ-Ý])/)[0].trim();
  if (!premier) return "";
  let nom;
  if (premier.includes(",")) nom = premier.split(",")[0];
  else {
    const mots = premier.split(/\s+/).filter(Boolean);
    const enCapitales = mots.find((m) => m.length > 1 && m === m.toUpperCase() && /[A-Z]/.test(strip(m)));
    nom = enCapitales || mots[mots.length - 1];
  }
  return strip(nom).replace(/[^A-Za-z]/g, "").slice(0, 3).toUpperCase();
}

export const coteDewey = (indice, auteur) => [indice, lettresAuteur(auteur)].filter(Boolean).join(" ");

export function chercherSujet(q) {
  const t = strip(q).toLowerCase().trim();
  if (!t) return DEWEY;
  return DEWEY.filter((d) => d.indice.startsWith(t) || strip(d.sujet).toLowerCase().includes(t));
}
