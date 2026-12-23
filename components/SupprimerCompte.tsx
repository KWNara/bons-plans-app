"use client";

import { useState } from "react";
import { supabase } from "@/lib/supabase";

const MOT = "SUPPRIMER";

/** Suppression définitive du compte, repliée par défaut et confirmée par un
 * mot à recopier : un clic malheureux ne doit rien pouvoir effacer. */
export function SupprimerCompte({ commercant, onSupprime }: { commercant: boolean; onSupprime: () => void }) {
  const [saisie, setSaisie] = useState("");
  const [enCours, setEnCours] = useState(false);
  const [erreur, setErreur] = useState<string | null>(null);

  async function supprimer(e: React.FormEvent) {
    e.preventDefault();
    setErreur(null);
    setEnCours(true);

    try {
      const {
        data: { session },
      } = await supabase.auth.getSession();
      const res = await fetch("/api/compte/supprimer", {
        method: "POST",
        headers: { Authorization: `Bearer ${session?.access_token ?? ""}` },
      });

      if (!res.ok) {
        const corps = await res.json();
        setErreur(corps.error ?? "Une erreur est survenue.");
        setEnCours(false);
        return;
      }

      onSupprime();
    } catch {
      setErreur("La connexion au serveur a échoué. Réessaie.");
      setEnCours(false);
    }
  }

  return (
    <details className="mt-6">
      <summary className="cursor-pointer text-center text-sm text-ink/60 py-2">Supprimer mon compte</summary>
      <form onSubmit={supprimer} className="mt-2 rounded-card border border-tag/40 bg-surface p-4">
        <p className="text-sm text-ink mb-3">
          Ton profil, tes messages, tes commentaires et tes photos seront effacés définitivement.
          {commercant && " Tes bons plans disparaîtront et ton abonnement Pro sera résilié tout de suite."}
        </p>
        <label className="block text-sm text-ink mb-3">
          Écris {MOT} pour confirmer
          <input
            value={saisie}
            onChange={(e) => setSaisie(e.target.value)}
            autoComplete="off"
            className="mt-1.5 w-full rounded-control border border-ink/15 px-3 py-2"
          />
        </label>
        {erreur && (
          <p role="alert" className="text-sm text-tag mb-3">
            {erreur}
          </p>
        )}
        <button
          type="submit"
          disabled={saisie.trim() !== MOT || enCours}
          className="press w-full rounded-control bg-tag text-white py-2.5 font-medium disabled:opacity-50"
        >
          {enCours ? "Suppression..." : "Supprimer définitivement"}
        </button>
      </form>
    </details>
  );
}
