# Batterie de vérification de la sécurité et des déclencheurs.
#
# POURQUOI CE FICHIER EXISTE
# Les politiques RLS, les privilèges de colonne et les déclencheurs ne sont
# couverts par aucun test unitaire : ils vivent dans la base, pas dans le code.
# Deux failles ont déjà été introduites puis trouvées à la main — l'une parce
# qu'une politique borne les lignes et jamais les colonnes, l'autre parce qu'un
# déclencheur signait une demande au nom de quelqu'un d'autre. Ce script rejoue
# les scénarios correspondants pour qu'une régression se voie tout de suite.
#
# À LANCER APRÈS CHAQUE MIGRATION.
#
#   npm run qa:securite
#
# CE QU'IL FAIT À LA BASE
# Il crée des comptes jetables en @example.com (domaine réservé aux tests,
# jamais une adresse réelle), joue les scénarios, puis supprime EXACTEMENT les
# comptes qu'il a créés — il n'efface rien d'autre. Les commentaires et
# amitiés produits disparaissent en cascade avec eux.

$ErrorActionPreference = "Stop"

$racine = Split-Path -Parent $PSScriptRoot
$env:Path += ";C:\Program Files\nodejs"

$lignes = Get-Content (Join-Path $racine ".env.local")
function Lire($nom) { ($lignes | Where-Object { $_ -match "^$nom=" }) -replace "^$nom=", "" }

$url = Lire "NEXT_PUBLIC_SUPABASE_URL"
$anon = Lire "NEXT_PUBLIC_SUPABASE_ANON_KEY"
$srv = Lire "SUPABASE_SERVICE_ROLE_KEY"

if (-not $url -or -not $anon -or -not $srv) {
  throw "Variables manquantes dans .env.local (URL, clé anon, clé de service)."
}

$hs = @{ apikey = $srv; Authorization = "Bearer $srv"; "Content-Type" = "application/json" }

$script:total = 0
$script:echecs = 0
$script:creees = @()

function Verifier($nom, $attendu, $obtenu) {
  $script:total += 1
  if ("$attendu" -eq "$obtenu") {
    Write-Host "  OK    $nom" -ForegroundColor Green
  } else {
    $script:echecs += 1
    Write-Host "  ECHEC $nom" -ForegroundColor Red
    Write-Host "          attendu = [$attendu]" -ForegroundColor Red
    Write-Host "          obtenu  = [$obtenu]" -ForegroundColor Red
  }
}

function Appel($bloc) {
  try { & $bloc } catch {
    $r = $_.Exception.Response
    [pscustomobject]@{
      code  = [int]$r.StatusCode
      corps = (New-Object System.IO.StreamReader($r.GetResponseStream())).ReadToEnd()
    }
  }
}

function CodeErreur($reponse) {
  if (-not $reponse.corps) { return $reponse.code }
  try { ($reponse.corps | ConvertFrom-Json).code } catch { $reponse.code }
}

# L'inscription publique exige une confirmation par courriel et refuse
# example.com ; l'API d'administration accepte les deux, ce qui garantit
# qu'aucun message ne part vers une adresse réelle.
function Creer($pseudo, $mail, $parrain) {
  $mdp = "Qa-" + [guid]::NewGuid().ToString("N")
  $meta = @{ pseudo = $pseudo }
  if ($parrain) { $meta.parrain = $parrain }

  $u = Invoke-RestMethod -Method Post -Uri "$url/auth/v1/admin/users" -Headers $hs `
    -Body (@{ email = $mail; password = $mdp; email_confirm = $true; user_metadata = $meta } | ConvertTo-Json -Depth 4)

  $script:creees += $u.id

  $s = Invoke-RestMethod -Method Post -Uri "$url/auth/v1/token?grant_type=password" `
    -Headers @{ apikey = $anon; "Content-Type" = "application/json" } `
    -Body (@{ email = $mail; password = $mdp } | ConvertTo-Json)

  @{ id = $u.id; h = @{ apikey = $anon; Authorization = "Bearer $($s.access_token)"; "Content-Type" = "application/json" } }
}

function Alertes($id, $type) {
  (Invoke-RestMethod -Uri "$url/rest/v1/alerts?select=id&user_id=eq.$id&type=eq.$type" -Headers $hs).Count
}

$suffixe = [guid]::NewGuid().ToString("N").Substring(0, 8)
$hsRep = $hs.Clone(); $hsRep["Prefer"] = "return=representation"

try {
  # Un bon plan jetable : les commentaires des essais notifient son commercant,
  # un vrai recevait trois fausses notifications a chaque passage.
  $vendeur = Creer "qaVendeur$suffixe" "qa-vendeur-$suffixe@example.com" $null
  $boutique = (Invoke-RestMethod -Method Post -Uri "$url/rest/v1/merchant_profiles" -Headers $hsRep -Body (@{ user_id = $vendeur.id; nom_enseigne = "QA Vendeur $suffixe"; statut_verification = "verifie" } | ConvertTo-Json))[0].id
  $deal = (Invoke-RestMethod -Method Post -Uri "$url/rest/v1/deals" -Headers $hsRep -Body (@{ merchant_id = $boutique; titre = "Bon plan QA $suffixe"; statut = "publie" } | ConvertTo-Json))[0].id

  # =========================================================================
  Write-Host "`nAmities : une demande ne peut pas etre signee d'autrui" -ForegroundColor Cyan
  # =========================================================================
  # Le parrainage posait la demande AU NOM du parrain, a partir d'un
  # identifiant public. N'importe qui pouvait donc fabriquer une demande signee
  # de sa cible, puis l'accepter lui-meme, et ouvrir la messagerie privee.
  $alice = Creer "qaAlice$suffixe" "qa-alice-$suffixe@example.com" $null
  $mallory = Creer "qaMallory$suffixe" "qa-mallory-$suffixe@example.com" $alice.id

  $rel = Invoke-RestMethod -Uri "$url/rest/v1/friendships?select=id,demandeur,statut&or=(user_a.eq.$($mallory.id),user_b.eq.$($mallory.id))" -Headers $hs
  Verifier "La demande est au nom du filleul" $mallory.id $rel[0].demandeur

  Appel { Invoke-RestMethod -Method Patch -Uri "$url/rest/v1/friendships?id=eq.$($rel[0].id)" -Headers $mallory.h -Body '{"statut":"acceptee"}' } | Out-Null
  $statut = (Invoke-RestMethod -Uri "$url/rest/v1/friendships?select=statut&id=eq.$($rel[0].id)" -Headers $hs)[0].statut
  Verifier "On n'accepte pas sa propre demande" "en_attente" $statut

  $r = Appel { Invoke-RestMethod -Method Post -Uri "$url/rest/v1/messages" -Headers $mallory.h -Body (@{ expediteur = $mallory.id; destinataire = $alice.id; texte = "test" } | ConvertTo-Json) }
  Verifier "La messagerie reste fermee entre inconnus" 42501 (CodeErreur $r)

  Verifier "La personne invitee est la seule prevenue" 1 (Alertes $alice.id "demande_ami")

  # =========================================================================
  Write-Host "`nAmities : l'interlocuteur ne peut pas etre reecrit" -ForegroundColor Cyan
  # =========================================================================
  # Une politique RLS borne les lignes, jamais les colonnes : sans revoke, le
  # destinataire pouvait remplacer user_a/user_b et se fabriquer une amitie.
  $bob = Creer "qaBob$suffixe" "qa-bob-$suffixe@example.com" $null
  $victime = Creer "qaVictime$suffixe" "qa-victime-$suffixe@example.com" $null

  $ua = if ($bob.id -lt $mallory.id) { $bob.id } else { $mallory.id }
  $ub = if ($bob.id -lt $mallory.id) { $mallory.id } else { $bob.id }
  $hb = $bob.h.Clone(); $hb["Prefer"] = "return=representation"
  $lig = Invoke-RestMethod -Method Post -Uri "$url/rest/v1/friendships" -Headers $hb -Body (@{ user_a = $ua; user_b = $ub; demandeur = $bob.id } | ConvertTo-Json)

  $na = if ($victime.id -lt $mallory.id) { $victime.id } else { $mallory.id }
  $nb = if ($victime.id -lt $mallory.id) { $mallory.id } else { $victime.id }
  $r = Appel { Invoke-RestMethod -Method Patch -Uri "$url/rest/v1/friendships?id=eq.$($lig[0].id)" -Headers $mallory.h -Body (@{ user_a = $na; user_b = $nb; statut = "acceptee" } | ConvertTo-Json) }
  Verifier "Reecrire user_a / user_b est refuse" 42501 (CodeErreur $r)

  Invoke-RestMethod -Method Patch -Uri "$url/rest/v1/friendships?id=eq.$($lig[0].id)" -Headers $mallory.h -Body '{"statut":"acceptee"}' | Out-Null
  $ok = (Invoke-RestMethod -Uri "$url/rest/v1/friendships?select=statut&id=eq.$($lig[0].id)" -Headers $hs)[0].statut
  Verifier "Accepter reste possible (non-regression)" "acceptee" $ok

  # =========================================================================
  Write-Host "`nMessagerie et participations" -ForegroundColor Cyan
  # =========================================================================
  $r = Appel { Invoke-RestMethod -Method Patch -Uri "$url/rest/v1/messages?expediteur=eq.$($bob.id)" -Headers $bob.h -Body '{"texte":"reecrit"}' }
  Verifier "Le texte d'un message ne se reecrit pas" 42501 (CodeErreur $r)

  Invoke-RestMethod -Method Post -Uri "$url/rest/v1/deal_participations" -Headers $alice.h -Body (@{ deal_id = $deal; user_id = $alice.id } | ConvertTo-Json) | Out-Null
  $r = Appel { Invoke-RestMethod -Method Post -Uri "$url/rest/v1/deal_participations" -Headers $mallory.h -Body (@{ deal_id = $deal; user_id = $alice.id } | ConvertTo-Json) }
  Verifier "On n'inscrit pas quelqu'un d'autre a un bon plan" 42501 (CodeErreur $r)

  $vues = Invoke-RestMethod -Uri "$url/rest/v1/deal_participations?select=user_id&deal_id=eq.$deal" -Headers $victime.h
  Verifier "Un inconnu ne voit pas qui participe" 0 $vues.Count

  # Surtout pas `$total` : au niveau du script, ce nom désigne le compteur de
  # vérifications, et l'écraser faisait mentir le décompte final.
  $totalParticipants = Invoke-RestMethod -Method Post -Uri "$url/rest/v1/rpc/compte_participants" -Headers $victime.h -Body (@{ p_deal_id = $deal } | ConvertTo-Json)
  Verifier "Le total public reste juste" 1 $totalParticipants

  # =========================================================================
  Write-Host "`nMentions" -ForegroundColor Cyan
  # =========================================================================
  $zoe = Creer "qaZoe$suffixe" "qa-zoe-$suffixe@example.com" $null

  Invoke-RestMethod -Method Post -Uri "$url/rest/v1/comments" -Headers $bob.h -Body (@{ user_id = $bob.id; deal_id = $deal; texte = "Merci @qaZoe$suffixe." } | ConvertTo-Json) | Out-Null
  Verifier "Un point final n'empeche pas la citation" 1 (Alertes $zoe.id "mention")

  Invoke-RestMethod -Method Post -Uri "$url/rest/v1/comments" -Headers $bob.h -Body (@{ user_id = $bob.id; deal_id = $deal; texte = "ecris a qaZoe$suffixe@exemple.fr" } | ConvertTo-Json) | Out-Null
  Verifier "Une adresse e-mail ne cite personne" 1 (Alertes $zoe.id "mention")

  Invoke-RestMethod -Method Post -Uri "$url/rest/v1/comments" -Headers $bob.h -Body (@{ user_id = $bob.id; deal_id = $deal; texte = "je me cite @qaBob$suffixe" } | ConvertTo-Json) | Out-Null
  Verifier "S'auto-citer ne se notifie pas" 0 (Alertes $bob.id "mention")

  # =========================================================================
  Write-Host "`nPseudo" -ForegroundColor Cyan
  # =========================================================================
  $r = Appel { Invoke-RestMethod -Method Patch -Uri "$url/rest/v1/users?id=eq.$($bob.id)" -Headers $hs -Body '{"pseudo":"avec espace"}' }
  Verifier "Un pseudo avec espace est refuse" 23514 (CodeErreur $r)

  $d1 = Creer "qaDoublon$suffixe" "qa-d1-$suffixe@example.com" $null
  $d2 = Creer "qaDoublon$suffixe" "qa-d2-$suffixe@example.com" $null
  $p2 = (Invoke-RestMethod -Uri "$url/rest/v1/users?select=pseudo&id=eq.$($d2.id)" -Headers $hs)[0].pseudo
  Verifier "Une collision de pseudo ne casse pas l'inscription" "qaDoublon${suffixe}2" $p2

  # =========================================================================
  Write-Host "`nAbonnements push" -ForegroundColor Cyan
  # =========================================================================
  $pointDeTerminaison = "https://exemple.test/qa-$suffixe"
  Invoke-RestMethod -Method Post -Uri "$url/rest/v1/rpc/enregistrer_abonnement_push" -Headers $bob.h -Body (@{ p_endpoint = $pointDeTerminaison; p_p256dh = "cle"; p_auth = "auth"; p_user_agent = "qa" } | ConvertTo-Json) | Out-Null
  Verifier "Enregistrement d'un abonnement" 1 (Invoke-RestMethod -Uri "$url/rest/v1/push_subscriptions?select=id&user_id=eq.$($bob.id)" -Headers $hs).Count

  Invoke-RestMethod -Method Post -Uri "$url/rest/v1/rpc/enregistrer_abonnement_push" -Headers $bob.h -Body (@{ p_endpoint = $pointDeTerminaison; p_p256dh = "cle2"; p_auth = "auth2"; p_user_agent = "qa" } | ConvertTo-Json) | Out-Null
  Verifier "Un reabonnement ne cree pas de doublon" 1 (Invoke-RestMethod -Uri "$url/rest/v1/push_subscriptions?select=id&user_id=eq.$($bob.id)" -Headers $hs).Count

  Invoke-RestMethod -Method Post -Uri "$url/rest/v1/rpc/enregistrer_abonnement_push" -Headers $mallory.h -Body (@{ p_endpoint = $pointDeTerminaison; p_p256dh = "cle3"; p_auth = "auth3"; p_user_agent = "qa" } | ConvertTo-Json) | Out-Null
  Verifier "Un autre compte reprend l'appareil" 0 (Invoke-RestMethod -Uri "$url/rest/v1/push_subscriptions?select=id&user_id=eq.$($bob.id)" -Headers $hs).Count

  $vus = Invoke-RestMethod -Uri "$url/rest/v1/push_subscriptions?select=id" -Headers $victime.h
  Verifier "Un tiers ne voit pas les abonnements d'autrui" 0 $vus.Count

  # =========================================================================
  Write-Host "`nCoordonnees" -ForegroundColor Cyan
  # =========================================================================
  $m = $boutique
  $r = Appel { Invoke-RestMethod -Method Patch -Uri "$url/rest/v1/merchant_profiles?id=eq.$m" -Headers $hs -Body '{"latitude":47.2,"longitude":null}' }
  Verifier "Une paire de coordonnees incomplete est refusee" 23514 (CodeErreur $r)

  $r = Appel { Invoke-RestMethod -Method Patch -Uri "$url/rest/v1/merchant_profiles?id=eq.$m" -Headers $hs -Body '{"latitude":999,"longitude":12}' }
  Verifier "Une latitude hors domaine est refusee" 23514 (CodeErreur $r)

  $avant = (Invoke-RestMethod -Uri "$url/rest/v1/merchant_profiles?select=adresse&id=eq.$m" -Headers $hs)[0].adresse
  $r = Appel { Invoke-RestMethod -Method Patch -Uri "$url/rest/v1/merchant_profiles?id=eq.$m" -Headers $victime.h -Body '{"adresse":"adresse pirate"}' }
  $reste = (Invoke-RestMethod -Uri "$url/rest/v1/merchant_profiles?select=adresse&id=eq.$m" -Headers $hs)[0].adresse
  Verifier "Un tiers ne modifie pas l'adresse d'un commercant" "$avant" "$reste"

  # =========================================================================
  Write-Host "`nBlocage" -ForegroundColor Cyan
  # =========================================================================
  # Bob et Mallory sont deja amis a ce stade (section precedente).
  $r = Appel { Invoke-RestMethod -Method Post -Uri "$url/rest/v1/blocked_users" -Headers $bob.h -Body (@{ blocker_id = $bob.id; blocked_id = $bob.id } | ConvertTo-Json) }
  Verifier "On ne peut pas se bloquer soi-meme" 23514 (CodeErreur $r)

  Invoke-RestMethod -Method Post -Uri "$url/rest/v1/blocked_users" -Headers $bob.h -Body (@{ blocker_id = $bob.id; blocked_id = $mallory.id } | ConvertTo-Json) | Out-Null

  $amitieRestante = Invoke-RestMethod -Uri "$url/rest/v1/friendships?select=id&or=(and(user_a.eq.$($bob.id),user_b.eq.$($mallory.id)),and(user_a.eq.$($mallory.id),user_b.eq.$($bob.id)))" -Headers $hs
  Verifier "Bloquer rompt l'amitie existante" 0 $amitieRestante.Count

  $r = Appel { Invoke-RestMethod -Method Post -Uri "$url/rest/v1/messages" -Headers $mallory.h -Body (@{ expediteur = $mallory.id; destinataire = $bob.id; texte = "coucou" } | ConvertTo-Json) }
  Verifier "La personne bloquee ne peut plus ecrire" 42501 (CodeErreur $r)

  $ua = if ($bob.id -lt $mallory.id) { $bob.id } else { $mallory.id }
  $ub = if ($bob.id -lt $mallory.id) { $mallory.id } else { $bob.id }
  $r = Appel { Invoke-RestMethod -Method Post -Uri "$url/rest/v1/friendships" -Headers $mallory.h -Body (@{ user_a = $ua; user_b = $ub; demandeur = $mallory.id } | ConvertTo-Json) }
  Verifier "Une nouvelle demande d'ami est refusee apres blocage" 42501 (CodeErreur $r)

  $vuParMallory = Invoke-RestMethod -Uri "$url/rest/v1/blocked_users?select=id" -Headers $mallory.h
  Verifier "La personne bloquee ne voit pas qu'elle l'est" 0 $vuParMallory.Count

  $vuParBob = Invoke-RestMethod -Uri "$url/rest/v1/blocked_users?select=id&blocked_id=eq.$($mallory.id)" -Headers $bob.h
  Verifier "Qui bloque voit son propre blocage" 1 $vuParBob.Count

  Invoke-RestMethod -Method Delete -Uri "$url/rest/v1/blocked_users?blocker_id=eq.$($bob.id)&blocked_id=eq.$($mallory.id)" -Headers $bob.h | Out-Null
  Invoke-RestMethod -Method Post -Uri "$url/rest/v1/friendships" -Headers $mallory.h -Body (@{ user_a = $ua; user_b = $ub; demandeur = $mallory.id } | ConvertTo-Json) | Out-Null
  $reouverte = Invoke-RestMethod -Uri "$url/rest/v1/friendships?select=statut&user_a=eq.$ua&user_b=eq.$ub" -Headers $hs
  Verifier "Debloquer rouvre la possibilite d'une demande" "en_attente" $reouverte[0].statut

  # =========================================================================
  Write-Host "`nSignalement d'un message" -ForegroundColor Cyan
  # =========================================================================
  $camille = Creer "qaCamille$suffixe" "qa-camille-$suffixe@example.com" $null
  $david = Creer "qaDavid$suffixe" "qa-david-$suffixe@example.com" $null
  $ua2 = if ($camille.id -lt $david.id) { $camille.id } else { $david.id }
  $ub2 = if ($camille.id -lt $david.id) { $david.id } else { $camille.id }
  Invoke-RestMethod -Method Post -Uri "$url/rest/v1/friendships" -Headers $hs -Body (@{ user_a = $ua2; user_b = $ub2; demandeur = $camille.id; statut = "acceptee" } | ConvertTo-Json) | Out-Null

  $hc = $camille.h.Clone(); $hc["Prefer"] = "return=representation"
  $msg = Invoke-RestMethod -Method Post -Uri "$url/rest/v1/messages" -Headers $hc -Body (@{ expediteur = $camille.id; destinataire = $david.id; texte = "message a signaler" } | ConvertTo-Json)
  $msgId = $msg[0].id

  Invoke-RestMethod -Method Post -Uri "$url/rest/v1/reports" -Headers $david.h -Body (@{ reporter_id = $david.id; target_type = "message"; message_id = $msgId; motif = "contenu_inapproprie" } | ConvertTo-Json) | Out-Null

  # Le code Postgres d'une violation d'unicite (23505), comme partout ailleurs
  # dans ce script — pas le statut HTTP, que CodeErreur ignore des que le corps
  # porte un `.code` structure.
  $r = Appel { Invoke-RestMethod -Method Post -Uri "$url/rest/v1/reports" -Headers $david.h -Body (@{ reporter_id = $david.id; target_type = "message"; message_id = $msgId; motif = "autre" } | ConvertTo-Json) }
  Verifier "Un meme message ne se signale pas deux fois" 23505 (CodeErreur $r)

  $moderateur = Creer "qaModerateur$suffixe" "qa-moderateur-$suffixe@example.com" $null
  Invoke-RestMethod -Method Patch -Uri "$url/rest/v1/users?id=eq.$($moderateur.id)" -Headers $hs -Body '{"role":"admin"}' | Out-Null

  $vuParAdmin = Invoke-RestMethod -Uri "$url/rest/v1/messages?select=id&id=eq.$msgId" -Headers $moderateur.h
  Verifier "Un admin lit un message signale" 1 $vuParAdmin.Count

  $vuParTiers = Invoke-RestMethod -Uri "$url/rest/v1/messages?select=id&id=eq.$msgId" -Headers $victime.h
  Verifier "Un tiers non admin ne lit pas ce message" 0 $vuParTiers.Count

  Invoke-RestMethod -Method Delete -Uri "$url/rest/v1/messages?id=eq.$msgId" -Headers $moderateur.h | Out-Null
  $apresSuppression = Invoke-RestMethod -Uri "$url/rest/v1/messages?select=id&id=eq.$msgId" -Headers $hs
  Verifier "Un admin supprime un message signale" 0 $apresSuppression.Count

  # =========================================================================
  Write-Host "`nAvis sur les commercants" -ForegroundColor Cyan
  # =========================================================================
  # Un commercant jetable : en emprunter un existant faisait dependre les
  # moyennes attendues des avis deja en base.
  $proprietaire = Creer "QaAvisPro$suffixe" "qa-avispro-$suffixe@example.com" $null
  $proprietaireId = $proprietaire.id
  $merchantId = (Invoke-RestMethod -Method Post -Uri "$url/rest/v1/merchant_profiles" -Headers $hsRep -Body (@{ user_id = $proprietaireId; nom_enseigne = "QA Avis $suffixe"; statut_verification = "verifie" } | ConvertTo-Json))[0].id

  Invoke-RestMethod -Method Post -Uri "$url/rest/v1/merchant_reviews" -Headers $bob.h -Body (@{ merchant_id = $merchantId; user_id = $bob.id; note = 5; commentaire = "Tres bon accueil" } | ConvertTo-Json) | Out-Null

  # `round(avg(note), 1)` renvoie un numeric a une decimale ("5.0", pas "5") :
  # c'est la forme reelle du JSON renvoye, pas une approximation du test.
  $resume1 = Invoke-RestMethod -Method Post -Uri "$url/rest/v1/rpc/avis_resume" -Headers $victime.h -Body (@{ p_merchant_id = $merchantId } | ConvertTo-Json)
  Verifier "Le resume public reflete le premier avis" "5.0|1" "$($resume1[0].moyenne)|$($resume1[0].total)"

  $r = Appel { Invoke-RestMethod -Method Post -Uri "$url/rest/v1/merchant_reviews" -Headers $bob.h -Body (@{ merchant_id = $merchantId; user_id = $bob.id; note = 3 } | ConvertTo-Json) }
  Verifier "Un meme commercant ne se note pas deux fois" 23505 (CodeErreur $r)

  Invoke-RestMethod -Method Patch -Uri "$url/rest/v1/merchant_reviews?merchant_id=eq.$merchantId&user_id=eq.$($bob.id)" -Headers $bob.h -Body '{"note":3,"commentaire":"Finalement moyen"}' | Out-Null
  $resume2 = Invoke-RestMethod -Method Post -Uri "$url/rest/v1/rpc/avis_resume" -Headers $victime.h -Body (@{ p_merchant_id = $merchantId } | ConvertTo-Json)
  Verifier "Modifier son avis change la moyenne" "3.0|1" "$($resume2[0].moyenne)|$($resume2[0].total)"

  # Le declencheur regarde la correspondance merchant_profiles.user_id, pas
  # auth.uid() : il s'applique donc aussi via la cle de service, ce qui evite
  # d'avoir a se connecter comme le vrai proprietaire pour verifier ce cas.
  # Le message d'erreur contient un caractere accentue ; PowerShell 5.1 lit ce
  # fichier .ps1 en ANSI, donc comparer sur un tel caractere echoue pour de
  # mauvaises raisons (deja vu sur generate-og-image.ps1). On teste plutot le
  # code Postgres de l'exception (P0001 = raise exception explicite) et
  # l'absence de toute ligne creee.
  $r = Appel { Invoke-RestMethod -Method Post -Uri "$url/rest/v1/merchant_reviews" -Headers $hs -Body (@{ merchant_id = $merchantId; user_id = $proprietaireId; note = 5 } | ConvertTo-Json) }
  Verifier "Un commercant ne note pas sa propre boutique (exception levee)" "P0001" (CodeErreur $r)
  $aucunAvisProprietaire = Invoke-RestMethod -Uri "$url/rest/v1/merchant_reviews?select=id&merchant_id=eq.$merchantId&user_id=eq.$proprietaireId" -Headers $hs
  Verifier "... et aucune ligne n'a ete creee" 0 $aucunAvisProprietaire.Count

  Invoke-RestMethod -Method Delete -Uri "$url/rest/v1/merchant_reviews?merchant_id=eq.$merchantId&user_id=eq.$($bob.id)" -Headers $bob.h | Out-Null
  $apresRetrait = Invoke-RestMethod -Method Post -Uri "$url/rest/v1/rpc/avis_resume" -Headers $victime.h -Body (@{ p_merchant_id = $merchantId } | ConvertTo-Json)
  Verifier "Retirer son avis revient a zero" "0|0" "$($apresRetrait[0].moyenne)|$($apresRetrait[0].total)"

  # =========================================================================
  Write-Host "`nPublication d'un bon plan" -ForegroundColor Cyan
  # =========================================================================
  $villes = Invoke-RestMethod -Uri "$url/rest/v1/cities?select=id&limit=2" -Headers $hs
  $villeA = $villes[0].id
  $villeB = $villes[1].id

  $commercant = Creer "QaCommercant$suffixe" "qa-commercant-$suffixe@example.com" $null
  Invoke-RestMethod -Method Patch -Uri "$url/rest/v1/users?id=eq.$($commercant.id)" -Headers $hs -Body '{"role":"commercant"}' | Out-Null
  $merchant = Invoke-RestMethod -Method Post -Uri "$url/rest/v1/merchant_profiles" -Headers $hsRep -Body (@{ user_id = $commercant.id; nom_enseigne = "QA Commerce $suffixe"; statut_verification = "verifie" } | ConvertTo-Json)
  $merchantId = $merchant[0].id
  Invoke-RestMethod -Method Post -Uri "$url/rest/v1/merchant_cities" -Headers $hs -Body (@{ merchant_id = $merchantId; city_id = $villeA } | ConvertTo-Json) | Out-Null

  # Un commercant encore "en_attente_verification" (statut par defaut) ne doit
  # pas pouvoir publier, meme s'il forge sa propre annonce en son propre nom.
  $commercantNonVerifie = Creer "QaNonVerifie$suffixe" "qa-nonverifie-$suffixe@example.com" $null
  Invoke-RestMethod -Method Patch -Uri "$url/rest/v1/users?id=eq.$($commercantNonVerifie.id)" -Headers $hs -Body '{"role":"commercant"}' | Out-Null
  $merchantNonVerifie = Invoke-RestMethod -Method Post -Uri "$url/rest/v1/merchant_profiles" -Headers $hsRep -Body (@{ user_id = $commercantNonVerifie.id; nom_enseigne = "QA Non verifie $suffixe" } | ConvertTo-Json)
  $merchantNonVerifieId = $merchantNonVerifie[0].id

  $r = Appel { Invoke-RestMethod -Method Post -Uri "$url/rest/v1/deals" -Headers $commercantNonVerifie.h -Body (@{ merchant_id = $merchantNonVerifieId; titre = "Annonce non verifiee $suffixe"; statut = "publie" } | ConvertTo-Json) }
  Verifier "Un commercant non verifie ne peut pas publier" 42501 (CodeErreur $r)

  # date_debut ne doit avoir aucun effet sur la visibilite avant elle-meme :
  # une annonce programmee pour plus tard reste invisible publiquement tant
  # que sa date de debut n'est pas atteinte, mais son proprietaire la voit
  # toujours (pour la retrouver dans "Mes bons plans").
  $dealFutur = Invoke-RestMethod -Method Post -Uri "$url/rest/v1/deals" -Headers $hsRep -Body (@{ merchant_id = $merchantId; titre = "Bon plan quota 1 $suffixe"; statut = "publie"; date_debut = (Get-Date).AddDays(5).ToString("o") } | ConvertTo-Json)
  $dealFuturId = $dealFutur[0].id
  $visiblePublic = Invoke-RestMethod -Uri "$url/rest/v1/deals?select=id&id=eq.$dealFuturId" -Headers $victime.h
  Verifier "Une annonce a date de debut future reste invisible publiquement" 0 $visiblePublic.Count
  $visibleProprietaire = Invoke-RestMethod -Uri "$url/rest/v1/deals?select=id&id=eq.$dealFuturId" -Headers $commercant.h
  Verifier "...mais reste visible pour son proprietaire" 1 $visibleProprietaire.Count

  # Quota du plan gratuit : 3 annonces actives passent (dealFutur en fait
  # deja partie), la 4e est refusee.
  for ($i = 2; $i -le 3; $i++) {
    Invoke-RestMethod -Method Post -Uri "$url/rest/v1/deals" -Headers $commercant.h -Body (@{ merchant_id = $merchantId; titre = "Bon plan quota $i $suffixe"; statut = "publie" } | ConvertTo-Json) | Out-Null
  }
  $r = Appel { Invoke-RestMethod -Method Post -Uri "$url/rest/v1/deals" -Headers $commercant.h -Body (@{ merchant_id = $merchantId; titre = "Bon plan quota 4 $suffixe"; statut = "publie" } | ConvertTo-Json) }
  Verifier "Le quota de 3 annonces actives est applique" "P0001" (CodeErreur $r)

  $dealsCommercant = Invoke-RestMethod -Uri "$url/rest/v1/deals?select=id&merchant_id=eq.$merchantId&statut=eq.publie" -Headers $hs
  Verifier "Exactement 3 annonces actives existent, pas 4" 3 $dealsCommercant.Count
  $premierDeal = $dealsCommercant[0].id

  # Diffuser hors des villes enregistrees par le commercant (deal_cities) :
  # une requete forgee ne doit pas pouvoir pousser une annonce sur le fil
  # d'une ville a laquelle il n'est pas abonne.
  $r = Appel { Invoke-RestMethod -Method Post -Uri "$url/rest/v1/deal_cities" -Headers $commercant.h -Body (@{ deal_id = $premierDeal; city_id = $villeB } | ConvertTo-Json) }
  Verifier "Diffuser hors de ses villes enregistrees est refuse" 42501 (CodeErreur $r)

  Invoke-RestMethod -Method Post -Uri "$url/rest/v1/deal_cities" -Headers $commercant.h -Body (@{ deal_id = $premierDeal; city_id = $villeA } | ConvertTo-Json) | Out-Null
  $diffusion = Invoke-RestMethod -Uri "$url/rest/v1/deal_cities?select=id&deal_id=eq.$premierDeal" -Headers $hs
  Verifier "Diffuser dans une de ses propres villes reussit" 1 $diffusion.Count

  # Stockage des photos : le bucket borne desormais le type MIME et la taille
  # (cf. migration 20260908120000) apres qu'un fichier arbitraire ait pu y
  # etre heberge sans controle. On rejoue le scenario qui avait motive ce
  # correctif : un fichier hors image doit etre refuse, meme dans son propre
  # dossier (la politique RLS d'ecriture, elle, est respectee).
  $r = Appel { Invoke-RestMethod -Method Post -Uri "$url/storage/v1/object/deal-photos/$($commercant.id)/pirate.txt" -Headers @{ apikey = $anon; Authorization = $commercant.h.Authorization } -ContentType "text/plain" -Body "contenu arbitraire" }
  Verifier "Un fichier hors image est refuse au stockage" 400 (CodeErreur $r)

  # Retirer une ville de diffusion doit purger les deal_cities existants pour
  # cette ville : sans ca, une annonce restait diffusee dans une ville que le
  # commercant venait explicitement de quitter, sans aucun moyen de l'en
  # retirer depuis le formulaire (qui ne propose plus que les villes encore
  # enregistrees).
  $mcVilleA = Invoke-RestMethod -Uri "$url/rest/v1/merchant_cities?select=id&merchant_id=eq.$merchantId&city_id=eq.$villeA" -Headers $hs
  Invoke-RestMethod -Method Delete -Uri "$url/rest/v1/merchant_cities?id=eq.$($mcVilleA[0].id)" -Headers $commercant.h | Out-Null
  $diffusionApresRetrait = Invoke-RestMethod -Uri "$url/rest/v1/deal_cities?select=id&deal_id=eq.$premierDeal" -Headers $hs
  Verifier "Retirer une ville de diffusion purge les deal_cities existants" 0 $diffusionApresRetrait.Count

  # =========================================================================
  Write-Host "`nQuota : course entre deux publications concurrentes" -ForegroundColor Cyan
  # =========================================================================
  # Sans verrou, deux publications lancees au meme instant lisent chacune le
  # meme compte avant que l'autre ne committe et passent toutes les deux sous
  # la barre de 3. Un second commercant, isole du premier, part avec
  # exactement 2 annonces actives puis tente d'en publier 2 de plus en
  # parallele : une seule doit reussir.
  $commercantCourse = Creer "QaCourse$suffixe" "qa-course-$suffixe@example.com" $null
  Invoke-RestMethod -Method Patch -Uri "$url/rest/v1/users?id=eq.$($commercantCourse.id)" -Headers $hs -Body '{"role":"commercant"}' | Out-Null
  $merchantCourse = Invoke-RestMethod -Method Post -Uri "$url/rest/v1/merchant_profiles" -Headers $hsRep -Body (@{ user_id = $commercantCourse.id; nom_enseigne = "QA Course $suffixe"; statut_verification = "verifie" } | ConvertTo-Json)
  $merchantCourseId = $merchantCourse[0].id
  Invoke-RestMethod -Method Post -Uri "$url/rest/v1/merchant_cities" -Headers $hs -Body (@{ merchant_id = $merchantCourseId; city_id = $villeA } | ConvertTo-Json) | Out-Null

  for ($i = 1; $i -le 2; $i++) {
    Invoke-RestMethod -Method Post -Uri "$url/rest/v1/deals" -Headers $commercantCourse.h -Body (@{ merchant_id = $merchantCourseId; titre = "Bon plan course $i $suffixe"; statut = "publie" } | ConvertTo-Json) | Out-Null
  }

  $coursePublish = {
    param($url, $auth, $anon, $merchantId, $titre)
    try {
      Invoke-RestMethod -Method Post -Uri "$url/rest/v1/deals" -Headers @{ apikey = $anon; Authorization = $auth; "Content-Type" = "application/json" } -Body (@{ merchant_id = $merchantId; titre = $titre; statut = "publie" } | ConvertTo-Json) | Out-Null
      "ok"
    } catch {
      "refuse"
    }
  }

  $jobA = Start-Job -ScriptBlock $coursePublish -ArgumentList $url, $commercantCourse.h.Authorization, $anon, $merchantCourseId, "Course concurrente A $suffixe"
  $jobB = Start-Job -ScriptBlock $coursePublish -ArgumentList $url, $commercantCourse.h.Authorization, $anon, $merchantCourseId, "Course concurrente B $suffixe"
  $resultatsCourse = @($jobA, $jobB) | Wait-Job | Receive-Job
  Remove-Job $jobA, $jobB

  $succesCourse = ($resultatsCourse | Where-Object { $_ -eq "ok" }).Count
  Verifier "Exactement une des deux publications concurrentes reussit" 1 $succesCourse

  $actifsApresCourse = (Invoke-RestMethod -Uri "$url/rest/v1/deals?select=id&merchant_id=eq.$merchantCourseId&statut=eq.publie" -Headers $hs).Count
  Verifier "Le total actif reste a 3 apres la course, jamais 4" 3 $actifsApresCourse

  # =========================================================================
  Write-Host "`nQuota apres resiliation : pas de prolongation au-dela" -ForegroundColor Cyan
  # =========================================================================
  # Un commercant Pro publie 4 annonces, puis resilie : il revient au plan
  # gratuit avec 4 annonces actives. Elles restent en ligne (on ne depublie
  # jamais dans son dos), mais il ne doit pas pouvoir les prolonger sans fin :
  # un mois de Pro donnait sinon des emplacements illimites pour toujours.
  $resilie = Creer "QaResilie$suffixe" "qa-resilie-$suffixe@example.com" $null
  Invoke-RestMethod -Method Patch -Uri "$url/rest/v1/users?id=eq.$($resilie.id)" -Headers $hs -Body '{"role":"commercant"}' | Out-Null
  $merchantResilie = (Invoke-RestMethod -Method Post -Uri "$url/rest/v1/merchant_profiles" -Headers $hsRep -Body (@{ user_id = $resilie.id; nom_enseigne = "QA Resilie $suffixe"; statut_verification = "verifie"; plan = "payant" } | ConvertTo-Json))[0].id
  $dealDate = (Invoke-RestMethod -Method Post -Uri "$url/rest/v1/deals" -Headers $hsRep -Body (@{ merchant_id = $merchantResilie; titre = "Resilie 1 $suffixe"; statut = "publie"; date_fin = (Get-Date).AddDays(5).ToUniversalTime().ToString("o") } | ConvertTo-Json))[0].id
  for ($i = 2; $i -le 4; $i++) {
    Invoke-RestMethod -Method Post -Uri "$url/rest/v1/deals" -Headers $hs -Body (@{ merchant_id = $merchantResilie; titre = "Resilie $i $suffixe"; statut = "publie" } | ConvertTo-Json) | Out-Null
  }
  Invoke-RestMethod -Method Patch -Uri "$url/rest/v1/merchant_profiles?id=eq.$merchantResilie" -Headers $hs -Body '{"plan":"gratuit"}' | Out-Null

  $r = Appel { Invoke-RestMethod -Method Patch -Uri "$url/rest/v1/deals?id=eq.$dealDate" -Headers $resilie.h -Body (@{ date_fin = (Get-Date).AddDays(60).ToUniversalTime().ToString("o") } | ConvertTo-Json) }
  Verifier "Au-dela du quota, une annonce active ne se prolonge pas" "P0001" (CodeErreur $r)

  $r = Appel { Invoke-RestMethod -Method Patch -Uri "$url/rest/v1/deals?id=eq.$dealDate" -Headers $resilie.h -Body '{"date_fin":null}' }
  Verifier "...ni ne devient permanente" "P0001" (CodeErreur $r)

  $r = Appel { Invoke-RestMethod -Method Patch -Uri "$url/rest/v1/deals?id=eq.$dealDate" -Headers $resilie.h -Body (@{ titre = "Resilie corrige $suffixe" } | ConvertTo-Json) }
  $titreApres = (Invoke-RestMethod -Uri "$url/rest/v1/deals?select=titre&id=eq.$dealDate" -Headers $hs)[0].titre
  Verifier "Corriger une annonce active reste permis" "Resilie corrige $suffixe" $titreApres

  # =========================================================================
  Write-Host "`nAbonnement : statut de paiement prive" -ForegroundColor Cyan
  # =========================================================================
  $abo = Invoke-RestMethod -Method Post -Uri "$url/rest/v1/rpc/mon_abonnement" -Headers $resilie.h -Body '{}'
  Verifier "Un commercant lit son propre abonnement" "gratuit" $abo[0].plan

  $r = Appel { Invoke-RestMethod -Method Post -Uri "$url/rest/v1/rpc/mon_abonnement" -Headers @{ apikey = $anon; "Content-Type" = "application/json" } -Body '{}' }
  Verifier "Un visiteur ne lit aucun abonnement" 42501 (CodeErreur $r)

  $r = Appel { Invoke-RestMethod -Uri "$url/rest/v1/merchant_profiles?select=stripe_subscription_status&limit=1" -Headers @{ apikey = $anon } }
  Verifier "Le statut de paiement d'un commercant n'est pas public" 42501 (CodeErreur $r)

  # =========================================================================
  Write-Host "`nAlertes a la publication" -ForegroundColor Cyan
  # =========================================================================
  # Un brouillon porte deja ses villes : le publier ne declenchait aucune
  # alerte, et depublier puis republier prevenait les abonnes a chaque fois
  # (cf. migration 20261222120000). La categorie choisie n'est suivie par
  # personne, pour ne prevenir aucun vrai compte.
  $suivies = (Invoke-RestMethod -Uri "$url/rest/v1/alert_rules?select=category_id" -Headers $hs).category_id
  $categories = Invoke-RestMethod -Uri "$url/rest/v1/categories?select=id" -Headers $hs
  $categorie = @($categories | Where-Object { $suivies -notcontains $_.id })[0].id

  Invoke-RestMethod -Method Patch -Uri "$url/rest/v1/merchant_profiles?id=eq.$merchantCourseId" -Headers $hs -Body '{"plan":"payant"}' | Out-Null
  Invoke-RestMethod -Method Post -Uri "$url/rest/v1/alert_rules" -Headers $hs -Body (@{ user_id = $camille.id; city_id = $villeA; category_id = $categorie } | ConvertTo-Json) | Out-Null
  Invoke-RestMethod -Method Post -Uri "$url/rest/v1/follows" -Headers $hs -Body (@{ follower_id = $david.id; followed_merchant_id = $merchantCourseId } | ConvertTo-Json) | Out-Null

  $brouillon = (Invoke-RestMethod -Method Post -Uri "$url/rest/v1/deals" -Headers $hsRep -Body (@{ merchant_id = $merchantCourseId; titre = "Brouillon $suffixe"; statut = "brouillon"; category_id = $categorie } | ConvertTo-Json))[0].id
  Invoke-RestMethod -Method Post -Uri "$url/rest/v1/deal_cities" -Headers $hs -Body (@{ deal_id = $brouillon; city_id = $villeA } | ConvertTo-Json) | Out-Null
  Verifier "Un brouillon ne previent personne" 0 (Alertes $camille.id "alerte_declenchee")

  foreach ($statut in "publie", "brouillon", "publie") {
    Invoke-RestMethod -Method Patch -Uri "$url/rest/v1/deals?id=eq.$brouillon" -Headers $commercantCourse.h -Body (@{ statut = $statut } | ConvertTo-Json) | Out-Null
  }
  Verifier "Publier un brouillon previent une fois les personnes en alerte" 1 (Alertes $camille.id "alerte_declenchee")
  Verifier "Republier ne previent pas les abonnes une seconde fois" 1 (Alertes $david.id "nouveau_deal_commercant_suivi")

  # Sur le bon plan jetable, pour ne prevenir aucun vrai commercant.
  $commentaireId = (Invoke-RestMethod -Method Post -Uri "$url/rest/v1/comments" -Headers $hc -Body (@{ user_id = $camille.id; deal_id = $brouillon; texte = "commentaire a signaler" } | ConvertTo-Json))[0].id
  Invoke-RestMethod -Method Post -Uri "$url/rest/v1/reports" -Headers $david.h -Body (@{ reporter_id = $david.id; target_type = "comment"; comment_id = $commentaireId; motif = "contenu_inapproprie" } | ConvertTo-Json) | Out-Null
  Invoke-RestMethod -Method Delete -Uri "$url/rest/v1/comments?id=eq.$commentaireId" -Headers $david.h | Out-Null
  Verifier "Un tiers ne supprime pas le commentaire d'autrui" 1 (Invoke-RestMethod -Uri "$url/rest/v1/comments?select=id&id=eq.$commentaireId" -Headers $hs).Count
  Invoke-RestMethod -Method Delete -Uri "$url/rest/v1/comments?id=eq.$commentaireId" -Headers $moderateur.h | Out-Null
  Verifier "Un admin supprime un commentaire" 0 (Invoke-RestMethod -Uri "$url/rest/v1/comments?select=id&id=eq.$commentaireId" -Headers $hs).Count

} finally {
  # =========================================================================
  Write-Host "`nMenage" -ForegroundColor Cyan
  # =========================================================================
  # Seuls les comptes créés par CE passage sont supprimés : le script ne touche
  # à rien d'autre, même si d'anciens comptes de test traînent.
  foreach ($id in $script:creees) {
    try { Invoke-RestMethod -Method Delete -Uri "$url/auth/v1/admin/users/$id" -Headers $hs | Out-Null } catch { }
  }
  Write-Host "  $($script:creees.Count) compte(s) de test supprime(s)"

  $restes = (Invoke-RestMethod -Uri "$url/rest/v1/push_subscriptions?select=id&endpoint=like.*qa-$suffixe*" -Headers $hs).Count
  Write-Host "  abonnements de test restants : $restes"
}

Write-Host ""
if ($script:echecs -eq 0) {
  Write-Host "===== $($script:total)/$($script:total) verifications passees =====" -ForegroundColor Green
  exit 0
} else {
  Write-Host "===== $($script:total - $script:echecs)/$($script:total) verifications passees, $($script:echecs) ECHEC(S) =====" -ForegroundColor Red
  exit 1
}
