import type { Metadata, Viewport } from "next";
import localFont from "next/font/local";
import "./globals.css";
import { CityProvider } from "@/lib/cityContext";
import { Footer } from "@/components/Footer";
import { ServiceWorkerRegister } from "@/components/ServiceWorkerRegister";
import { PasswordRecoveryRedirect } from "@/components/PasswordRecoveryRedirect";

// Plus Jakarta Sans (SIL Open Font License 1.1, https://openfontlicense.org).
// Le fichier est dans le dépôt : téléchargée chez Google à chaque mise en
// ligne, la police changeait de nom d'un côté seulement (page ou feuille de
// style), et tout le site s'affichait en Times New Roman.
const bodyFont = localFont({
  src: "./fonts/plus-jakarta-sans-latin.woff2",
  weight: "200 800",
  variable: "--font-body",
  display: "swap",
});

const siteUrl = "https://bons-plans-app.vercel.app";
const title = "Chiner — les offres de ta ville";
const description = "Retrouve les bons plans des commerçants près de chez toi.";

export const metadata: Metadata = {
  metadataBase: new URL(siteUrl),
  title,
  description,
  manifest: "/manifest.json",
  icons: {
    icon: [
      { url: "/icons/icon-192.png", sizes: "192x192", type: "image/png" },
      { url: "/icons/icon-512.png", sizes: "512x512", type: "image/png" },
    ],
    apple: [{ url: "/apple-touch-icon.png", sizes: "180x180", type: "image/png" }],
  },
  appleWebApp: {
    capable: true,
    statusBarStyle: "default",
    title: "Chiner",
  },
  // Next.js 15 n'émet plus que « mobile-web-app-capable ». L'ancien nom reste
  // le seul que lisent les iPhone les plus anciens pour ouvrir en plein écran.
  other: { "apple-mobile-web-app-capable": "yes" },
  openGraph: {
    title,
    description,
    url: siteUrl,
    siteName: "Chiner",
    locale: "fr_FR",
    type: "website",
    images: [{ url: "/og-image.png", width: 1200, height: 630, alt: "Chiner" }],
  },
  twitter: {
    card: "summary_large_image",
    title,
    description,
    images: ["/og-image.png"],
  },
};

export const viewport: Viewport = {
  width: "device-width",
  initialScale: 1,
  themeColor: "#1B2340",
};

export default function RootLayout({
  children,
}: {
  children: React.ReactNode;
}) {
  return (
    <html lang="fr" className={bodyFont.variable} suppressHydrationWarning>
      <head>
        {/* Appliqué avant le premier rendu : sans ça, une page sombre
            s'afficherait une fraction de seconde en clair au chargement. */}
        <script
          dangerouslySetInnerHTML={{
            __html: `(function(){try{var t=localStorage.getItem('chiner:theme');if(t==='sombre'||((!t||t==='systeme')&&window.matchMedia('(prefers-color-scheme: dark)').matches)){document.documentElement.classList.add('dark')}}catch(e){}})()`,
          }}
        />
      </head>
      <body>
        <CityProvider>{children}</CityProvider>
        <Footer />
        <ServiceWorkerRegister />
        <PasswordRecoveryRedirect />
      </body>
    </html>
  );
}
