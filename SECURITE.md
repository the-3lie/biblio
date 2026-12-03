# Analyse de sécurité et corrections — version 3

Analyse du projet reçu (`bibliothèque.rar`, dépôt `the-3lie/biblio`), le 3 décembre 2026.

## 1. Anomalies trouvées dans les fichiers reçus

| Fichier | Problème | Effet | Correction |
|---|---|---|---|
| `api/src/auth.js` | Fichier **vide** | L'API ne démarre pas (toutes les routes importent ce module) | Fichier réécrit (avec les nouveaux rôles) |
| `admin/postcss.config.js`, `mobile/postcss.config.js` | Fichiers **vides** | Tailwind n'est plus compilé : sites sans mise en page | Fichiers rétablis |
| `mobile/src/pages/CardPage.jsx` | Fichier **vide** | Le build du site mobile échoue | Fichier rétabli |
| `admin/.env.example`, `etudiant/LICENSE` | Vidés | Plus de modèle de configuration | Rétablis |
| `README.md` | Texte « b i b l i o » ajouté en UTF-16 (commande PowerShell `echo >>`) | Caractères parasites sur GitHub | Supprimé |
| `etudiant/` | Contient son propre dossier `.git` : GitHub l'enregistre comme un **lien vide** (sous-module sans `.gitmodules`) | Le code de l'appli Android n'est pas sur GitHub ; la construction de l'APK échoue | Voir « Remettre l'appli étudiant dans le dépôt » ci-dessous |
| `etudiant/app.json` | Permission `RECORD_AUDIO` demandée **et** bloquée | Contradiction, micro inutile | Retirée |
| `api/db/import_complet_bibliotheque_neon.sql` | Crée des tables **incomplètes** (pas de `users`, `loans`, `settings`… ; colonnes manquantes dans `documents`, `categories`) | Si ce script a été lancé en premier sur Neon, l'API et `seed.sql` échouent (« column does not exist ») | Le schéma se répare désormais tout seul (bloc « Mise à niveau » de `schema.sql`) ; lancer `mise-a-jour-neon-v3.sql` |
| Tableau de bord | Chiffres **inventés** affichés quand la vraie valeur est 0 (`|| 9`, `|| 18`) | Statistiques fausses | Tableau de bord refait, chiffres réels uniquement |
| Catalogue (admin) | Cote « ROM-01 » et emplacement « Section Centrale » affichés quand ils sont vides | Fausses informations | « — » |
| Catalogue | Les 3 448 notices chargées d'un coup (tous les résumés) | Pages lentes, appli mobile lourde | Liste paginée côté serveur, recherche sur le serveur |
| Exemplaires | Le statut « Emprunté / Réservé » pouvait être posé à la main | Exemplaire bloqué sans prêt | Réservé à la circulation |
| Modification d'une notice | La disponibilité saisie écrasait celle des exemplaires | Livre affiché disponible alors qu'il est sorti | Recalculée d'après les exemplaires |

## 2. Failles de sécurité corrigées

| Gravité | Faille | Correction |
|---|---|---|
| Haute | **Secrets dans l'archive** : `api/.env` contient le mot de passe Neon et `JWT_SECRET` | Le fichier n'est pas dans Git (vérifié dans tout l'historique), mais l'archive a circulé : **changez le mot de passe Neon et `JWT_SECRET`** (voir §4) |
| Haute | Comptes importés par CSV : mot de passe = matricule, **définitif** (le matricule figure sur la carte et le QR code) | Mot de passe **provisoire** : l'API refuse tout tant que le lecteur ne l'a pas changé ; les applis l'y envoient directement |
| Haute | Mot de passe administrateur connu de tous (`iuabibliotheque`) créé par défaut | `db:init` génère un mot de passe aléatoire affiché une seule fois (sauf base de démonstration) |
| Haute | Connexion Microsoft 365 : jetons d'un autre locataire Microsoft acceptés (une organisation tierce peut présenter une adresse `@iua.ci`) | Vérification du locataire (`tid`) ; `SSO_TENANT_ID` doit être l'identifiant du locataire de l'IUA |
| Moyenne | Sessions jamais fermées : après un changement de mot de passe, de rôle ou une suspension, l'ancien jeton restait valable 12 h | Version de session : tout changement ferme les sessions ouvertes ; un membre du personnel suspendu perd l'accès immédiatement |
| Moyenne | Le bibliothécaire avait presque tous les droits de l'administrateur | Rôles séparés et **vérifiés par l'API** (voir §3) |
| Moyenne | Liens enregistrés sans contrôle (`javascript:` dans une couverture ou un PDF de mémoire) | Seuls les fichiers déposés sur le serveur ou les adresses `https` sont acceptés |
| Moyenne | Essais de mots de passe : blocage seulement par couple IP + identifiant | Blocage aussi par compte et par adresse IP, limite de débit sur connexion, inscription et envois de fichiers |
| Faible | Différence de temps de réponse selon que le compte existe ou non | Temps constant |
| Faible | Mots de passe de 6 caractères | 8 caractères minimum, avec lettre et chiffre |
| Faible | Mot de passe initial d'un nouveau lecteur généré avec `Math.random` (« iua1234 ») | Générateur cryptographique |
| Faible | Pas de politique de sécurité du contenu sur les sites | CSP sur l'admin et le site mobile (seul le code de l'appli s'exécute) |
| Faible | Appli Windows : permissions du navigateur (caméra, micro…) accordables | Toutes refusées ; téléchargements enregistrés dans « Téléchargements » |
| Faible | Dépendances | `npm audit` : 0 vulnérabilité (API, admin, mobile, Windows). Appli Android : 3 alertes modérées dans les outils de build Expo (pas dans l'APK) |

## 3. Rôles

L'administrateur (DSI) a tous les droits. Le bibliothécaire a les droits suivants, et l'API refuse le reste :

| Fonction | Bibliothécaire | Administrateur |
|---|---|---|
| Tableau de bord | ✓ | ✓ |
| Demandes (valider = remettre le livre, refuser) | ✓ | ✓ |
| Retours (confirmer / contester un dépôt) | ✓ | ✓ |
| Retards (voir, relancer) | ✓ | ✓ + bloquer un compte |
| Réservations | ✓ | ✓ |
| Livres, exemplaires, mémoires : ajouter, modifier | ✓ | ✓ + supprimer |
| Référentiels et codes | consultation | modification |
| Rapports jour / semaine / mois / année + Excel | ✓ | ✓ |
| Paramètres | consultation | modification |
| Prêt direct au comptoir, adhérents, visiteurs, comptes du personnel, journal, traitement des retards, import CSV | — | ✓ |

## 4. À faire de votre côté

1. **Changer le mot de passe Neon** : console.neon.tech → votre projet → *Roles* → `neondb_owner` → *Reset password*, puis mettre la nouvelle chaîne dans `DATABASE_URL` sur Render.
2. **Changer `JWT_SECRET`** sur Render (64 caractères aléatoires) : `node -e "console.log(require('crypto').randomBytes(48).toString('hex'))"`. Tout le monde devra se reconnecter.
3. **Changer le mot de passe administrateur** s'il vaut encore `iuabibliotheque`.
4. Lancer `mise-a-jour-neon-v3.sql` dans le SQL Editor de Neon.
5. Remettre l'appli étudiant dans le dépôt : supprimez le dossier caché `etudiant/.git` (il n'est pas dans cette version), puis :
   ```
   cd biblio
   git rm --cached etudiant
   git add etudiant
   git commit -m "Appli étudiant : fichiers suivis normalement"
   git push
   ```
6. Ne plus envoyer d'archive contenant les fichiers `.env`.
