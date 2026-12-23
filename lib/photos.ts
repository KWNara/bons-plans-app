/** Chemin de stockage d'une photo envoyée. Le nom du fichier n'y figure pas :
 * Supabase refuse les accents dans un chemin, si bien que « été.png » ou
 * « Capture d'écran… » échouait à chaque fois. */
export function cheminPhoto(userId: string): string {
  return `${userId}/${Date.now()}-${Math.random().toString(36).slice(2, 10)}`;
}
