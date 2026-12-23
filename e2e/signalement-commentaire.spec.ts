import { test, expect } from "@playwright/test";
import {
  creerCompte,
  creerDealPublie,
  creerMerchant,
  promouvoirAdmin,
  supprimerComptes,
  type CompteTest,
} from "./fixtures/donnees";

// La suppression par l'administrateur dépend d'une règle de la base : elle est
// vérifiée par scripts/qa-securite.ps1.
test("un commentaire signalé arrive à la modération", async ({ browser }) => {
  const [enseigne, auteur, lecteur, admin] = await Promise.all(
    ["SignalEnseigne", "SignalAuteur", "SignalLecteur", "SignalAdmin"].map(creerCompte)
  );
  const ouvrir = async (compte: CompteTest, url: string) => {
    const page = await (await browser.newContext({ storageState: compte.storageState })).newPage();
    await page.goto(url);
    return page;
  };

  try {
    await promouvoirAdmin(admin.id);
    const merchantId = await creerMerchant(enseigne.id, "Boutique de test Playwright");
    const annonce = `/bons-plans/${await creerDealPublie(merchantId, "Bon plan de test pour le signalement")}`;
    const texte = `Commentaire à signaler ${Date.now()}`;

    const chezAuteur = await ouvrir(auteur, annonce);
    await chezAuteur.getByLabel("Ajouter un commentaire").fill(texte);
    await chezAuteur.getByRole("button", { name: "Publier" }).click();
    const sien = chezAuteur.getByRole("listitem").filter({ hasText: texte });
    await expect(sien.getByRole("button", { name: "Supprimer" })).toBeVisible();
    await expect(sien.getByRole("button", { name: "Signaler" })).toHaveCount(0);

    const chezLecteur = await ouvrir(lecteur, annonce);
    await chezLecteur
      .getByRole("listitem")
      .filter({ hasText: texte })
      .getByRole("button", { name: "Signaler" })
      .click();
    const fenetre = chezLecteur.getByRole("dialog");
    await fenetre.getByRole("button", { name: "Contenu inapproprié" }).click();
    await fenetre.getByRole("button", { name: "Envoyer" }).click();
    await expect(fenetre.getByText("Merci, ton signalement a été transmis")).toBeVisible();

    const chezAdmin = await ouvrir(admin, "/admin/signalements");
    const signalement = chezAdmin.getByRole("listitem").filter({ hasText: texte });
    await expect(signalement.getByText(auteur.pseudo)).toBeVisible();
    await expect(signalement.getByRole("button", { name: "Supprimer le commentaire" })).toBeVisible();
  } finally {
    await supprimerComptes(enseigne.id, auteur.id, lecteur.id, admin.id);
  }
});
