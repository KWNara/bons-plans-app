import { test, expect } from "@playwright/test";
import {
  STRIPE_EN_MODE_TEST,
  clientStripeDe,
  creerCompte,
  creerMerchant,
  deposerAvatar,
  idCompteParEmail,
  stripeTest,
  supprimerComptes,
} from "./fixtures/donnees";

test("supprimer son compte efface le compte et ses photos", async ({ browser }) => {
  const compte = await creerCompte("Suppr");
  const photo = await deposerAvatar(compte);
  const contexte = await browser.newContext({ storageState: compte.storageState });
  const page = await contexte.newPage();

  try {
    await page.goto("/compte");
    await page.getByText("Supprimer mon compte").click();

    const bouton = page.getByRole("button", { name: "Supprimer définitivement" });
    await expect(bouton).toBeDisabled();
    await page.getByLabel(/pour confirmer/).fill("SUPPRIMER");
    await bouton.click();

    await expect(page).toHaveURL("/");
    expect(await idCompteParEmail(compte.email)).toBeNull();
    expect(await photo.existe()).toBe(false);
  } finally {
    await contexte.close();
    await supprimerComptes(compte.id);
  }
});

test("sans session, la suppression est refusée", async ({ request }) => {
  expect((await request.post("/api/compte/supprimer")).status()).toBe(401);
});

test("supprimer un compte commerçant arrête la facturation Stripe", async ({ request }) => {
  test.skip(!STRIPE_EN_MODE_TEST, "Clé Stripe absente ou du mode live.");
  const compte = await creerCompte("SupprPro");
  const merchantId = await creerMerchant(compte.id, `Boutique suppression ${Date.now()}`);
  const headers = { Authorization: `Bearer ${compte.accessToken}` };
  let client: string | null = null;

  try {
    // Crée le client Stripe et laisse une session de paiement ouverte.
    const paiement = await request.post("/api/stripe/checkout", { headers });
    expect(paiement.status()).toBe(200);
    const session = ((await paiement.json()).url as string).match(/(cs_test_[A-Za-z0-9]+)/)![1];
    client = await clientStripeDe(merchantId);
    expect(client).not.toBeNull();

    expect((await request.post("/api/compte/supprimer", { headers })).status()).toBe(200);

    expect((await stripeTest(`customers/${client}`)).deleted).toBe(true);
    expect((await stripeTest(`checkout/sessions/${session}`)).status).toBe("expired");
    expect(await idCompteParEmail(compte.email)).toBeNull();
  } finally {
    if (client) await stripeTest(`customers/${client}`, "DELETE");
    await supprimerComptes(compte.id);
  }
});
