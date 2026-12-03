// Mises à jour de l'appli Android : l'appli demande ici la dernière version publiée.
// Les APK sont publiés dans les « Releases » GitHub (tags etudiant-vX.Y.Z) par le workflow de build.
//  - Dépôt public : l'appli télécharge directement l'APK sur GitHub.
//  - Dépôt privé  : renseigner GITHUB_TOKEN (lecture seule) ; l'API relaie le téléchargement.
import { Router } from "express";
import { Readable } from "node:stream";
import { ah, fail } from "../errors.js";

const r = Router();
const REPO = process.env.ANDROID_RELEASES_REPO || "the-3lie/biblio";
const TOKEN = process.env.GITHUB_TOKEN || "";
const gh = (url, accept = "application/vnd.github+json") =>
  fetch(url, { headers: { Accept: accept, "User-Agent": "biblio-iua-api", ...(TOKEN ? { Authorization: `Bearer ${TOKEN}` } : {}) } });

let cache = { at: 0, data: null };

async function latestRelease() {
  if (Date.now() - cache.at < 10 * 60_000 && cache.data) return cache.data;
  const res = await gh(`https://api.github.com/repos/${REPO}/releases?per_page=15`);
  if (!res.ok) throw new Error(`GitHub ${res.status}`);
  const releases = await res.json();
  const rel = releases.find((x) => !x.draft && !x.prerelease && /^etudiant-v\d+\.\d+\.\d+$/.test(x.tag_name) && x.assets?.some((a) => a.name.endsWith(".apk")));
  const asset = rel?.assets.find((a) => a.name.endsWith(".apk"));
  const data = rel
    ? {
        version: rel.tag_name.replace("etudiant-v", ""),
        notes: String(rel.body || "").slice(0, 1500),
        published_at: rel.published_at,
        size: asset.size,
        asset_id: asset.id,
        // Lien direct si le dépôt est public, sinon téléchargement relayé par l'API
        url: TOKEN ? "/app/android/apk" : asset.browser_download_url,
      }
    : null;
  cache = { at: Date.now(), data };
  return data;
}

r.get("/app/android", ah(async (_req, res) => {
  try {
    const rel = await latestRelease();
    if (!rel) return res.json({ version: null });
    const { asset_id: _id, ...pub } = rel;
    res.json(pub);
  } catch {
    // GitHub indisponible : l'appli réessaiera plus tard, sans bloquer l'utilisateur
    res.json({ version: null });
  }
}));

r.get("/app/android/apk", ah(async (_req, res) => {
  if (!TOKEN) fail("Téléchargement direct depuis GitHub.", 404);
  const rel = await latestRelease();
  if (!rel) fail("Aucune version publiée.", 404);
  const file = await gh(`https://api.github.com/repos/${REPO}/releases/assets/${rel.asset_id}`, "application/octet-stream");
  if (!file.ok || !file.body) fail("Téléchargement impossible pour le moment.", 502);
  res.setHeader("Content-Type", "application/vnd.android.package-archive");
  res.setHeader("Content-Disposition", `attachment; filename="biblio-iua-${rel.version}.apk"`);
  if (file.headers.get("content-length")) res.setHeader("Content-Length", file.headers.get("content-length"));
  Readable.fromWeb(file.body).pipe(res);
}));

export default r;
