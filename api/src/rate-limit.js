// rate-limit.js : limite simple du nombre de requêtes par adresse IP (en mémoire).
// Protège la connexion, l'inscription publique et l'envoi de fichiers contre les abus
// (essais de mots de passe en rafale, création massive de comptes).
import { HttpError } from "./errors.js";

export function rateLimit({ windowMs, max, message }) {
  const hits = new Map();
  setInterval(() => {
    const now = Date.now();
    for (const [k, v] of hits) if (v.reset < now) hits.delete(k);
  }, windowMs).unref();

  return (req, res, next) => {
    const key = req.ip || "inconnue";
    const now = Date.now();
    let h = hits.get(key);
    if (!h || h.reset < now) {
      h = { count: 0, reset: now + windowMs };
      hits.set(key, h);
    }
    h.count++;
    res.setHeader("RateLimit-Remaining", Math.max(0, max - h.count));
    if (h.count > max) {
      res.setHeader("Retry-After", Math.ceil((h.reset - now) / 1000));
      return next(new HttpError(message || "Trop de requêtes. Patientez quelques minutes.", 429));
    }
    next();
  };
}
