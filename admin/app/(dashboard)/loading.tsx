// Affiché tout de suite au clic sur un onglet, pendant que la page charge ses
// données : sans lui, l'écran restait figé jusqu'à la fin des requêtes.
export default function Loading() {
  return (
    <div className="flex flex-col gap-6" aria-busy="true">
      <div className="h-24 animate-pulse rounded-2xl bg-slate-200/60" />
      <div className="grid grid-cols-2 gap-4 md:grid-cols-4">
        {Array.from({ length: 4 }).map((_, i) => (
          <div key={i} className="h-28 animate-pulse rounded-2xl bg-slate-200/60" />
        ))}
      </div>
      <div className="h-72 animate-pulse rounded-2xl bg-slate-200/60" />
    </div>
  );
}
