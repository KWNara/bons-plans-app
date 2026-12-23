import { test, expect } from "@playwright/test";
import { creerCompte, creerMerchant, supprimerComptes } from "./fixtures/donnees";

test("un SIRET déjà utilisé n'ouvre pas un second compte commerçant", async ({ request }) => {
  // Quatorze chiffres sans entreprise derrière : le refus doit venir de
  // Chiner, avant toute question au registre Sirene.
  const siret = `99${Date.now().toString().slice(-12)}`;
  const premier = await creerCompte("SiretUn");
  const second = await creerCompte("SiretDeux");

  try {
    await creerMerchant(premier.id, `Boutique SIRET ${Date.now()}`, "verifie", siret);

    const res = await request.post("/api/merchant/apply", {
      headers: { Authorization: `Bearer ${second.accessToken}` },
      data: { siret, nom_enseigne: "Copie" },
    });

    expect(res.status()).toBe(409);
    expect((await res.json()).error).toContain("déjà associé");
  } finally {
    await supprimerComptes(premier.id, second.id);
  }
});
