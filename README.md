# Chiner

Les bons plans des commerçants de ta ville. Next.js 14, Supabase, Stripe, hébergé sur Vercel :
https://bons-plans-app.vercel.app

## Démarrer

```bash
npm ci
npm run dev
```

Il faut un fichier `.env.local` : copie `.env.example` et remplis les valeurs. Ne le partage et ne le
versionne jamais.

## Vérifier

| Commande | Ce qu'elle fait |
|---|---|
| `npm test` | Tests unitaires, sans réseau |
| `npx tsc --noEmit` | Types |
| `npm run lint` | Règles de code |
| `npm run build` | Build de production (arrête d'abord le serveur de dev) |
| `npm run qa:securite` | Droits d'accès et déclencheurs de la base |
| `npm run test:e2e` | Parcours complets dans un navigateur |

`qa:securite` et `test:e2e` agissent sur la **vraie base Supabase** configurée dans `.env.local` : ils
créent des comptes jetables en `@example.com`, puis les suppriment.

## Base de données

Les migrations de `supabase/migrations/` s'appliquent à la main, dans l'ordre, dans l'éditeur SQL de
Supabase. Lance `npm run qa:securite` après chacune.

## Organisation

- `app/` : pages et routes API
- `components/` : composants d'interface
- `lib/` : logique métier et ses tests
- `e2e/` : parcours Playwright
- `supabase/migrations/` : schéma, droits d'accès et déclencheurs
