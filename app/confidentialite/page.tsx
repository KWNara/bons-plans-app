import { ShieldCheck } from "lucide-react";
import { LegalShell, Fill } from "@/components/ui/LegalContent";

export const metadata = {
  title: "Politique de confidentialité — Chiner",
};

export default function ConfidentialitePage() {
  return (
    <LegalShell
      icon={ShieldCheck}
      title="Politique de confidentialité (RGPD)"
      intro="Ceci est un template de départ, pas un document validé juridiquement. Les emplacements entre crochets [ ] sont à remplir dès que le statut (micro-entreprise ou société) est créé. Une relecture par un professionnel avant mise en ligne est recommandée, en particulier pour la partie RGPD."
    >
      <h3>Données collectées</h3>
      <div className="legal-table-wrap">
        <table>
          <thead>
            <tr>
              <th>Donnée</th>
              <th>Utilisateur particulier</th>
              <th>Commerçant</th>
            </tr>
          </thead>
          <tbody>
            <tr>
              <td>Email</td>
              <td>Oui</td>
              <td>Oui</td>
            </tr>
            <tr>
              <td>Mot de passe (haché)</td>
              <td>Oui</td>
              <td>Oui</td>
            </tr>
            <tr>
              <td>Pseudo / nom</td>
              <td>Oui</td>
              <td>Oui (nom d&apos;enseigne)</td>
            </tr>
            <tr>
              <td>Ville(s) suivie(s)</td>
              <td>Oui</td>
              <td>Oui (villes de diffusion)</td>
            </tr>
            <tr>
              <td>Géolocalisation (si autorisée)</td>
              <td>Optionnel</td>
              <td>Optionnel</td>
            </tr>
            <tr>
              <td>SIRET</td>
              <td>—</td>
              <td>Oui</td>
            </tr>
            <tr>
              <td>Messages privés, commentaires, avis, amis</td>
              <td>Oui (si utilisés)</td>
              <td>Oui (si utilisés)</td>
            </tr>
            <tr>
              <td>Identifiant de notification de l&apos;appareil</td>
              <td>Optionnel</td>
              <td>Optionnel</td>
            </tr>
            <tr>
              <td>Données de paiement</td>
              <td>—</td>
              <td>Gérées uniquement par Stripe, jamais stockées par nous</td>
            </tr>
          </tbody>
        </table>
      </div>

      <h3>Finalité du traitement</h3>
      <p>
        Ces données sont utilisées pour : créer et gérer le compte, afficher le fil de bons plans localisé,
        permettre les interactions sociales (like, commentaire, partage), envoyer des notifications d&apos;alertes
        personnalisées, et pour les commerçants, vérifier l&apos;authenticité de l&apos;activité (SIRET) et gérer
        l&apos;abonnement.
      </p>

      <h3>Base légale</h3>
      <ul>
        <li>Exécution du contrat (utilisation du service)</li>
        <li>Consentement (géolocalisation, notifications par email)</li>
        <li>Intérêt légitime (lutte anti-arnaque, modération)</li>
      </ul>

      <h3>Durée de conservation</h3>
      <p>
        Les données sont conservées tant que le compte existe. Elles sont effacées lorsque l&apos;utilisateur
        supprime son compte depuis la page « Mon compte ». Les factures des commerçants restent conservées par
        Stripe pendant la durée légale.
      </p>

      <h3>Destinataires des données</h3>
      <ul>
        <li>
          Chiner (accès interne limité aux besoins de modération/support)
        </li>
        <li>
          Supabase (hébergement base de données, Union Européenne ou clause de transfert adaptée — à vérifier
          selon la région du projet Supabase choisie)
        </li>
        <li>Vercel (hébergement du site)</li>
        <li>Stripe (paiement, commerçants uniquement)</li>
        <li>Resend ou équivalent (envoi d&apos;emails transactionnels et d&apos;alertes)</li>
      </ul>

      <h3>Droits des utilisateurs</h3>
      <p>
        Conformément au RGPD, chaque utilisateur dispose d&apos;un droit d&apos;accès, de rectification, de
        suppression, de portabilité et d&apos;opposition sur ses données. La suppression se fait directement
        depuis la page « Mon compte ». Les autres demandes peuvent être adressées à{" "}
        <Fill>[EMAIL DE CONTACT DPO/RESPONSABLE]</Fill>.
      </p>

      <h3>Cookies</h3>
      <p>
        Le site n&apos;utilise ni cookie publicitaire ni mesure d&apos;audience. Il enregistre dans le navigateur
        uniquement ce qui est nécessaire à son fonctionnement : la session de connexion, la ville choisie et le
        thème clair ou sombre.
      </p>

      <h3>Sécurité</h3>
      <p>
        Les mots de passe sont hachés (jamais stockés en clair). Les échanges sont chiffrés (HTTPS). L&apos;accès
        aux données est limité aux personnes habilitées.
      </p>
    </LegalShell>
  );
}
