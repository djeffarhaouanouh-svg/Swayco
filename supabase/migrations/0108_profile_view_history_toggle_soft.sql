-- 0108_profile_view_history_toggle_soft.sql
--
-- Couper « Historique des vues » (migration 0100) supprimait VRAIMENT les
-- lignes `profile_views` où j'étais le visiteur (trigger
-- profile_view_history_off). Ça masquait bien ma présence chez les autres
-- pendant que c'est coupé, mais une fois réactivé il n'y avait plus rien à
-- revoir : les anciennes visites étaient perdues pour de bon, pas juste
-- cachées.
--
-- On passe du DELETE à un filtrage : la ligne reste en base, et sa visibilité
-- chez la personne visitée dépend du réglage ACTUEL du visiteur (pas d'un
-- instantané figé au moment de la désactivation). Couper l'historique fait
-- donc toujours disparaître mes passages des autres pages tant que c'est
-- coupé, et les réactiver les fait réapparaître — aucune donnée n'est jamais
-- perdue, « Effacer l'historique » (clear_profile_views) reste le seul geste
-- destructeur.
--
-- Demande la 0099 et la 0100. À appliquer dans l'éditeur SQL de Supabase.
-- Peut être rejoué sans risque.

drop trigger if exists profile_view_history_off on public.profile_view_settings;
drop function if exists public.profile_view_history_off();

drop policy if exists "profile views read" on public.profile_views;
create policy "profile views read"
  on public.profile_views for select to authenticated
  using (
    viewer_id = auth.uid()
    or (
      viewed_id = auth.uid()
      and not exists (
        select 1 from public.profile_view_settings s
        where s.user_id = viewer_id and not s.history
      )
    )
  );

notify pgrst, 'reload schema';
