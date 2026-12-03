// auth.js : jetons JWT (HS256) et contrôle d'accès par rôle.
//
//  Rôles du personnel :
//   - admin (DSI)       : tous les droits.
//   - bibliothecaire    : circulation (demandes, retours, retards, réservations), ajout et
//                         modification des livres et mémoires, rapports, lecture des
//                         référentiels et des paramètres.
//  Les droits sont vérifiés ici, côté serveur : masquer un menu dans l'interface ne suffit pas.
import jwt from "jsonwebtoken";
import { config } from "./config.js";
import { db } from "./db.js";
import { HttpError } from "./errors.js";

export const READER_ROLES = ["adherent", "visiteur"];
export const STAFF_ROLES = ["admin", "bibliothecaire"];

/** Droits accordés au bibliothécaire. L'administrateur a tous les droits. */
export const LIBRARIAN_PERMISSIONS = [
  "tableau_de_bord",
  "demandes",          // valider / refuser les demandes d'emprunt (= remise du livre)
  "retours",           // confirmer le dépôt d'un livre
  "retards",           // suivre les retards et relancer
  "reservations",
  "catalogue",         // ajouter / modifier livres et exemplaires
  "memoires",          // ajouter / modifier mémoires et thèses
  "referentiels_lecture",
  "rapports",
  "parametres_lecture",
];

export function createToken(user) {
  return jwt.sign(
    { user_id: Number(user.id), role: user.role, v: Number(user.token_version || 0) },
    config.jwtSecret,
    { algorithm: "HS256", expiresIn: config.jwtTtlSeconds }
  );
}

export const isStaff = (user) => !!user && STAFF_ROLES.includes(user.role);
export const isAdmin = (user) => !!user && user.role === "admin";

/** Un membre du personnel a-t-il ce droit ? */
export function can(user, permission) {
  if (isAdmin(user)) return true;
  return user?.role === "bibliothecaire" && LIBRARIAN_PERMISSIONS.includes(permission);
}

/**
 * Middleware global : lit le jeton (s'il y en a un) et charge l'utilisateur à jour depuis la base.
 * Le jeton est refusé si le compte a changé depuis sa création (mot de passe, rôle, suspension…)
 * ou si un membre du personnel a été suspendu.
 */
export async function loadUser(req, _res, next) {
  req.user = null;
  const m = /^Bearer\s+(\S+)$/i.exec(req.headers.authorization || "");
  if (!m) return next();
  try {
    const payload = jwt.verify(m[1], config.jwtSecret, { algorithms: ["HS256"] });
    if (payload?.user_id) {
      const u = await db.one(
        "SELECT id, nom, prenom, email, matricule, filiere, classe, role, statut, token_version, mdp_provisoire FROM users WHERE id = ?",
        [payload.user_id]
      );
      const versionOk = u && Number(u.token_version || 0) === Number(payload.v || 0);
      const staffBlocked = u && STAFF_ROLES.includes(u.role) && u.statut !== "actif";
      if (versionOk && !staffBlocked && u.role === payload.role) req.user = u;
    }
  } catch {
    req.user = null; // jeton expiré ou falsifié : traité comme non connecté
  }
  next();
}

/** À appeler après un changement de mot de passe, de rôle ou de statut : ferme toutes les sessions du compte. */
export async function revokeSessions(ex, userId) {
  await ex.run("UPDATE users SET token_version = token_version + 1 WHERE id = ?", [userId]);
}

export function requireAuth(req) {
  if (!req.user) throw new HttpError("Session expirée ou non connectée. Veuillez vous reconnecter.", 401);
  return req.user;
}

/**
 * Compte avec mot de passe provisoire (ex. lecteurs importés dont le mot de passe initial est le matricule) :
 * tant qu'il n'a pas choisi son propre mot de passe, seules la lecture du profil et le changement
 * de mot de passe sont permis.
 */
export function enforcePasswordChange(req, _res, next) {
  if (!req.user || Number(req.user.mdp_provisoire) !== 1) return next();
  const allowed = (req.method === "GET" && ["/me", "/settings", "/health", "/app/android"].includes(req.path)) || (req.method === "PUT" && req.path === "/members");
  if (allowed) return next();
  const err = new HttpError("Choisissez d'abord votre propre mot de passe (le mot de passe actuel est provisoire).", 403);
  err.code = "MDP_PROVISOIRE";
  next(err);
}

export function requireStaff(req) {
  const u = requireAuth(req);
  if (!isStaff(u)) throw new HttpError("Accès réservé au personnel de la bibliothèque.", 403);
  return u;
}

export function requireAdmin(req) {
  const u = requireAuth(req);
  if (!isAdmin(u)) throw new HttpError("Action réservée à l'administrateur (DSI).", 403);
  return u;
}

export function requirePermission(req, permission) {
  const u = requireStaff(req);
  if (!can(u, permission)) throw new HttpError("Votre rôle de bibliothécaire ne permet pas cette action : elle est réservée à l'administrateur.", 403);
  return u;
}

/** Lecteur : impose son propre identifiant. Personnel : accepte l'identifiant demandé (ou aucun = tous). */
export function resolveUserId(user, requested) {
  if (isStaff(user)) return requested ? Number(requested) || null : null;
  return Number(user.id);
}
