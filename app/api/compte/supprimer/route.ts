import Stripe from "stripe";
import * as Sentry from "@sentry/nextjs";
import { stripe } from "@/lib/stripe";
import { supabaseAdmin } from "@/lib/supabaseAdmin";
import { getAuthenticatedUser } from "@/lib/authenticatedUser";

const BUCKETS = ["avatars", "logos", "deal-photos"] as const;

/** Arrête toute facturation. Supprimer le client Stripe résilie ses
 * abonnements immédiatement ; Stripe conserve les factures déjà émises. */
async function arreterFacturation(customerId: string) {
  try {
    // Une session de paiement ouverte dans un autre onglet resterait payable.
    const { data: ouvertes } = await stripe.checkout.sessions.list({
      customer: customerId,
      status: "open",
      limit: 100,
    });
    await Promise.all(ouvertes.map((s) => stripe.checkout.sessions.expire(s.id)));
    await stripe.customers.del(customerId);
  } catch (err) {
    if (err instanceof Stripe.errors.StripeError && err.code === "resource_missing") return;
    throw err;
  }
}

/** Les fichiers ne suivent pas la cascade SQL : ils sont rangés dans un
 * dossier au nom de l'utilisateur, dans chaque espace de stockage. */
async function supprimerFichiers(userId: string) {
  for (const bucket of BUCKETS) {
    for (;;) {
      const { data, error } = await supabaseAdmin.storage.from(bucket).list(userId, { limit: 100 });
      if (error) throw error;
      if (data.length === 0) break;

      const { data: retires, error: erreurRetrait } = await supabaseAdmin.storage
        .from(bucket)
        .remove(data.map((f) => `${userId}/${f.name}`));
      if (erreurRetrait) throw erreurRetrait;
      // Rien de retiré alors qu'il reste des entrées : on s'arrête, plutôt que
      // de reboucler sans fin sur la même liste.
      if (retires.length === 0) throw new Error(`Fichiers non supprimables dans ${bucket}.`);
    }
  }
}

export async function POST(req: Request) {
  const user = await getAuthenticatedUser(req);
  if (!user) {
    return Response.json({ error: "Non authentifié." }, { status: 401 });
  }

  const echec = (err: unknown) => {
    Sentry.captureException(err, { extra: { userId: user.id } });
    return Response.json(
      { error: "Ton compte n'a pas pu être supprimé. Réessaie dans quelques minutes." },
      { status: 502 }
    );
  };

  const { data: merchant, error: merchantError } = await supabaseAdmin
    .from("merchant_profiles")
    .select("stripe_customer_id")
    .eq("user_id", user.id)
    .maybeSingle();

  // Sans cette lecture, on ignorerait un abonnement encore prélevé.
  if (merchantError) return echec(merchantError);

  // La facturation d'abord : si elle ne s'arrête pas, le compte doit rester,
  // sinon le commerçant serait prélevé sans plus pouvoir résilier.
  if (merchant?.stripe_customer_id) {
    try {
      await arreterFacturation(merchant.stripe_customer_id);
    } catch (err) {
      return echec(err);
    }
  }

  const { error } = await supabaseAdmin.auth.admin.deleteUser(user.id);
  if (error) return echec(error);

  // Le compte n'existe plus : un échec ici se signale à l'équipe, pas à la
  // personne, qui ne pourrait plus rien y faire.
  try {
    await supprimerFichiers(user.id);
  } catch (err) {
    Sentry.captureException(err, { extra: { userId: user.id } });
    console.error("[compte] fichiers non supprimés", user.id, err);
  }

  return Response.json({ supprime: true });
}
