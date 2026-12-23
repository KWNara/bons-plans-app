// Fixtures partagées par les specs Playwright.
//
// Les comptes, commerçants et bons plans créés ici sont des VRAIES lignes
// dans le projet Supabase de développement — il n'existe pas d'instance de
// test séparée. Chaque fonction de création enregistre ce qu'elle a produit
// afin qu'une seule fonction de nettoyage, en fin de test, supprime
// exactement ce qui a été créé — jamais plus.
import { readFileSync } from "node:fs";
import { resolve } from "node:path";

// `@playwright/test` n'exporte pas de nom pour ce type : browser.newContext()
// l'attend en ligne. Ce type local reprend exactement la même forme.
type EtatStockage = {
  cookies: never[];
  origins: { origin: string; localStorage: { name: string; value: string }[] }[];
};

function chargerEnvLocal(): Record<string, string> {
  const chemin = resolve(__dirname, "../../.env.local");
  const contenu = readFileSync(chemin, "utf-8");
  const valeurs: Record<string, string> = {};

  for (const ligne of contenu.split("\n")) {
    const m = ligne.match(/^([A-Z0-9_]+)=(.*)$/);
    if (m) valeurs[m[1]] = m[2].trim();
  }

  return valeurs;
}

const env = chargerEnvLocal();

/** Même réglage que playwright.config.ts : une session injectée pour une autre
 * adresse que celle du site testé serait ignorée. */
const URL_SITE = process.env.E2E_URL ?? "http://localhost:3000";

const SUPABASE_URL = env.NEXT_PUBLIC_SUPABASE_URL;
const ANON_KEY = env.NEXT_PUBLIC_SUPABASE_ANON_KEY;
const SERVICE_KEY = env.SUPABASE_SERVICE_ROLE_KEY;

if (!SUPABASE_URL || !ANON_KEY || !SERVICE_KEY) {
  throw new Error("Variables Supabase manquantes dans .env.local.");
}

// La clé de stockage du client Supabase JS encode la référence du projet :
// sans le bon nom, une session injectée directement en `localStorage` est
// silencieusement ignorée au chargement de la page.
const REF_PROJET = new URL(SUPABASE_URL).hostname.split(".")[0];
const CLE_STOCKAGE = `sb-${REF_PROJET}-auth-token`;

const hs = {
  apikey: SERVICE_KEY,
  Authorization: `Bearer ${SERVICE_KEY}`,
  "Content-Type": "application/json",
};

function suffixeUnique(): string {
  return `${Date.now()}${Math.floor(Math.random() * 1000)}`;
}

export type CompteTest = {
  id: string;
  email: string;
  password: string;
  pseudo: string;
  /** Pour appeler directement les routes API de l'appli en son nom. */
  accessToken: string;
  storageState: EtatStockage;
};

/**
 * Crée un compte confirmé par l'API d'administration — jamais par
 * l'inscription publique, qui exige une confirmation par courriel et refuse
 * le domaine `example.com`. `storageState` peut être injecté directement dans
 * un contexte Playwright pour démarrer un test déjà connecté, sans repasser
 * par le formulaire à chaque fois.
 */
export async function creerCompte(prefixePseudo: string): Promise<CompteTest> {
  const suffixe = suffixeUnique();
  const pseudo = `${prefixePseudo}${suffixe}`;
  const email = `qa-${prefixePseudo.toLowerCase()}-${suffixe}@example.com`;
  const password = `Qa-${suffixe}Test!`;

  const resInscription = await fetch(`${SUPABASE_URL}/auth/v1/admin/users`, {
    method: "POST",
    headers: hs,
    body: JSON.stringify({ email, password, email_confirm: true, user_metadata: { pseudo } }),
  });

  if (!resInscription.ok) {
    throw new Error(`Création du compte de test échouée : ${await resInscription.text()}`);
  }

  const utilisateur = await resInscription.json();

  const resSession = await fetch(`${SUPABASE_URL}/auth/v1/token?grant_type=password`, {
    method: "POST",
    headers: { apikey: ANON_KEY, "Content-Type": "application/json" },
    body: JSON.stringify({ email, password }),
  });

  const session = await resSession.json();

  const valeurStockage = JSON.stringify({
    access_token: session.access_token,
    refresh_token: session.refresh_token,
    expires_at: Math.floor(Date.now() / 1000) + session.expires_in,
    expires_in: session.expires_in,
    token_type: session.token_type,
    user: session.user,
  });

  return {
    id: utilisateur.id,
    email,
    password,
    pseudo,
    accessToken: session.access_token,
    storageState: {
      cookies: [],
      origins: [
        {
          origin: URL_SITE,
          localStorage: [{ name: CLE_STOCKAGE, value: valeurStockage }],
        },
      ],
    },
  };
}

/** Retrouve un compte par son adresse — utile après une inscription pilotée
 * depuis l'UI, où le test ne connaît que l'e-mail qu'il a saisi. */
export async function idCompteParEmail(email: string): Promise<string | null> {
  const res = await fetch(`${SUPABASE_URL}/auth/v1/admin/users?per_page=200`, {
    headers: { apikey: SERVICE_KEY, Authorization: `Bearer ${SERVICE_KEY}` },
  });
  const { users } = (await res.json()) as { users: { id: string; email: string }[] };
  return users.find((u) => u.email === email)?.id ?? null;
}

/**
 * Promeut un compte en commerçant vérifié, avec une boutique prête à
 * publier. Contourne délibérément le formulaire d'adhésion (SIRET,
 * vérification) : ce que ces specs testent est ailleurs, cette étape n'est
 * que la mise en place du décor.
 */
export async function creerMerchant(
  userId: string,
  nomEnseigne: string,
  statut: "verifie" | "en_attente_verification" = "verifie",
  siret?: string
): Promise<string> {
  await fetch(`${SUPABASE_URL}/rest/v1/users?id=eq.${userId}`, {
    method: "PATCH",
    headers: hs,
    body: JSON.stringify({ role: "commercant" }),
  });

  const res = await fetch(`${SUPABASE_URL}/rest/v1/merchant_profiles`, {
    method: "POST",
    headers: { ...hs, Prefer: "return=representation" },
    body: JSON.stringify({
      user_id: userId,
      nom_enseigne: nomEnseigne,
      statut_verification: statut,
      siret,
    }),
  });

  const lignes = await res.json();
  return lignes[0].id;
}

/** Donne une adresse et une position au commerçant, sans passer par la
 * recherche d'adresse de son espace : seule la carte est testée ici. */
export async function placerCommerce(
  merchantId: string,
  latitude: number,
  longitude: number,
  adresse: string
) {
  await fetch(`${SUPABASE_URL}/rest/v1/merchant_profiles?id=eq.${merchantId}`, {
    method: "PATCH",
    headers: hs,
    body: JSON.stringify({ latitude, longitude, adresse }),
  });
}

/** Une ville quelconque déjà en base — utilisée comme ville de diffusion
 * dans les fixtures, jamais créée ni modifiée par les specs elles-mêmes. */
export async function recupererVille(): Promise<{ id: string; nom: string; code_postal: string }> {
  const res = await fetch(`${SUPABASE_URL}/rest/v1/cities?select=id,nom,code_postal&limit=1`, {
    headers: hs,
  });
  const lignes = await res.json();
  return lignes[0];
}

/** Enregistre une ville de diffusion pour un commerçant : DealForm.tsx
 * n'affiche le formulaire de publication que si au moins une existe. */
export async function ajouterVilleDiffusion(merchantId: string, cityId: string) {
  await fetch(`${SUPABASE_URL}/rest/v1/merchant_cities`, {
    method: "POST",
    headers: hs,
    body: JSON.stringify({ merchant_id: merchantId, city_id: cityId }),
  });
}

/** Retire une ville de diffusion — simule, côté base, ce qu'un second onglet
 * ferait pendant qu'un formulaire de publication est déjà rempli. */
export async function retirerVilleDiffusion(merchantId: string, cityId: string) {
  await fetch(
    `${SUPABASE_URL}/rest/v1/merchant_cities?merchant_id=eq.${merchantId}&city_id=eq.${cityId}`,
    { method: "DELETE", headers: hs }
  );
}

/** Nombre d'annonces d'un commerçant portant exactement ce titre — utilisé
 * pour prouver l'ABSENCE d'une annonce fantôme après un échec attendu. */
export async function compterDealsAvecTitre(merchantId: string, titre: string): Promise<number> {
  const res = await fetch(
    `${SUPABASE_URL}/rest/v1/deals?select=id&merchant_id=eq.${merchantId}&titre=eq.${encodeURIComponent(titre)}`,
    { headers: hs }
  );
  const lignes = await res.json();
  return lignes.length;
}

/** Publie un bon plan directement en base : la publication via le vrai
 * formulaire est son propre sujet, distinct de ce que ces specs vérifient. */
export async function creerDealPublie(
  merchantId: string,
  titre: string,
  options: { date_fin?: string; reduction_pourcentage?: number } = {}
): Promise<string> {
  const res = await fetch(`${SUPABASE_URL}/rest/v1/deals`, {
    method: "POST",
    headers: { ...hs, Prefer: "return=representation" },
    body: JSON.stringify({
      merchant_id: merchantId,
      titre,
      statut: "publie",
      photos: [],
      ...options,
    }),
  });

  const lignes = await res.json();
  return lignes[0].id;
}

/** Diffuse un bon plan dans une ville : le fil ne montre que les bons plans
 * rattachés à la ville choisie (deal_cities). */
export async function diffuserDans(dealId: string, cityId: string) {
  await fetch(`${SUPABASE_URL}/rest/v1/deal_cities`, {
    method: "POST",
    headers: hs,
    body: JSON.stringify({ deal_id: dealId, city_id: cityId }),
  });
}

/** Contexte de navigateur où une ville est déjà choisie, comme après un
 * passage par /ville (cf. lib/cityContext.tsx). */
export function etatAvecVille(ville: { id: string; nom: string; code_postal: string }) {
  return {
    cookies: [],
    origins: [
      {
        origin: URL_SITE,
        localStorage: [{ name: "bons-plans:selected-city", value: JSON.stringify(ville) }],
      },
    ],
  };
}

/** Crée directement une amitié acceptée entre deux comptes — la demande puis
 * l'acceptation via l'UI ont leur propre spec (amis-messagerie), ce que
 * blocage.spec teste est en aval de cet état, pas ce chemin lui-même. */
export async function creerAmitie(unId: string, deuxId: string) {
  const [user_a, user_b] = [unId, deuxId].sort();
  await fetch(`${SUPABASE_URL}/rest/v1/friendships`, {
    method: "POST",
    headers: hs,
    body: JSON.stringify({ user_a, user_b, demandeur: unId, statut: "acceptee" }),
  });
}

// Stripe : uniquement en mode test. Une clé live ne sera jamais utilisée par
// les specs, qui se désactivent alors d'elles-mêmes.
const CLE_STRIPE = env.STRIPE_SECRET_KEY?.startsWith("sk_test_") ? env.STRIPE_SECRET_KEY : null;
export const STRIPE_EN_MODE_TEST = CLE_STRIPE !== null;

export async function stripeTest(chemin: string, methode: "GET" | "DELETE" = "GET") {
  if (!CLE_STRIPE) throw new Error("Clé Stripe de test absente.");
  const res = await fetch(`https://api.stripe.com/v1/${chemin}`, {
    method: methode,
    headers: { Authorization: `Bearer ${CLE_STRIPE}` },
  });
  return res.json();
}

/** Identifiant du client Stripe enregistré pour ce commerçant, s'il y en a un. */
export async function clientStripeDe(merchantId: string): Promise<string | null> {
  const res = await fetch(`${SUPABASE_URL}/rest/v1/merchant_profiles?select=stripe_customer_id&id=eq.${merchantId}`, {
    headers: hs,
  });
  const lignes = (await res.json()) as { stripe_customer_id: string | null }[];
  return lignes[0]?.stripe_customer_id ?? null;
}

/** Supprime des comptes par identifiant — la cascade des clés étrangères
 * emporte merchant_profiles, deals, comments, messages, friendships, etc. */
export async function supprimerComptes(...ids: (string | null | undefined)[]) {
  for (const id of ids) {
    if (!id) continue;
    await fetch(`${SUPABASE_URL}/auth/v1/admin/users/${id}`, {
      method: "DELETE",
      headers: { apikey: SERVICE_KEY, Authorization: `Bearer ${SERVICE_KEY}` },
    }).catch(() => {});
  }
}

/** Supprime les comptes des commerçants dont l'enseigne commence par ce
 * préfixe — les restes d'un passage précédent interrompu avant son
 * nettoyage, qui fausseraient une spec sensible aux positions. */
export async function supprimerCommercesParPrefixe(prefixe: string) {
  const res = await fetch(
    `${SUPABASE_URL}/rest/v1/merchant_profiles?select=user_id&nom_enseigne=like.${encodeURIComponent(prefixe)}*`,
    { headers: hs }
  );
  const lignes = (await res.json()) as { user_id: string }[];
  await supprimerComptes(...lignes.map((l) => l.user_id));
}

export async function supprimerCompteParEmail(email: string) {
  const id = await idCompteParEmail(email);
  if (id) await supprimerComptes(id);
}

/** Dépose une vraie photo de profil au nom du compte, comme le fait l'appli,
 * et permet de vérifier ensuite si elle est toujours stockée. */
export async function deposerAvatar(compte: CompteTest) {
  const res = await fetch(`${SUPABASE_URL}/storage/v1/object/avatars/${compte.id}/photo.png`, {
    method: "POST",
    headers: { apikey: ANON_KEY, Authorization: `Bearer ${compte.accessToken}`, "Content-Type": "image/png" },
    body: Buffer.from(
      "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==",
      "base64"
    ),
  });
  if (!res.ok) throw new Error(`Dépôt de la photo échoué : ${await res.text()}`);

  return {
    async existe(): Promise<boolean> {
      const liste = await fetch(`${SUPABASE_URL}/storage/v1/object/list/avatars`, {
        method: "POST",
        headers: hs,
        body: JSON.stringify({ prefix: compte.id }),
      });
      if (!liste.ok) throw new Error(`Liste des photos illisible : ${await liste.text()}`);
      return ((await liste.json()) as unknown[]).length > 0;
    },
  };
}

/** Donne à un compte de test l'accès à la modération. */
export async function promouvoirAdmin(userId: string) {
  await fetch(`${SUPABASE_URL}/rest/v1/users?id=eq.${userId}`, {
    method: "PATCH",
    headers: hs,
    body: JSON.stringify({ role: "admin" }),
  });
}
