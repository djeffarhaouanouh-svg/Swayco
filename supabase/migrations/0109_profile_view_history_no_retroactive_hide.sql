-- 0109_profile_view_history_no_retroactive_hide.sql
--
-- La 0108 corrigeait la vraie suppression (0100) mais introduisait un trou :
-- la visibilité d'une visite dépendait du réglage ACTUEL du visiteur, pas de
-- celui qu'il avait au moment de visiter. Résultat gameable : Alice visite
-- Bob avec l'historique ON, puis le coupe aussitôt après — sa visite
-- disparaissait rétroactivement de la liste de Bob alors qu'elle avait bien
-- eu lieu pendant qu'elle traçait ses visites. Injuste : une fois vue, une
-- visite ne doit plus pouvoir être effacée autrement qu'en l'effaçant pour de
-- vrai (clear_profile_views).
--
-- L'écriture est déjà bloquée pendant que l'historique du visiteur est coupé
-- (policy "profile views own insert", 0100, inchangée) : aucune ligne n'est
-- jamais créée pendant que quelqu'un est OFF. Donc une ligne qui existe a
-- forcément été créée pendant que son visiteur était ON, et elle doit rester
-- visible pour toujours, quoi que le visiteur fasse ensuite de son réglage.
--
-- Seul le réglage de la personne VISITÉE doit gater la lecture de sa propre
-- liste (réciprocité : couper son historique, c'est aussi renoncer à voir qui
-- vous a visité — et la rallumer fait réapparaître tout ce qui n'a jamais été
-- supprimé, puisque rien n'est jamais supprimé par le simple fait de couper).
--
-- Demande la 0099, la 0100 et la 0108. À appliquer dans l'éditeur SQL de
-- Supabase. Peut être rejoué sans risque.

drop policy if exists "profile views read" on public.profile_views;
create policy "profile views read"
  on public.profile_views for select to authenticated
  using (
    viewer_id = auth.uid()
    or (
      viewed_id = auth.uid()
      and not exists (
        select 1 from public.profile_view_settings s
        where s.user_id = auth.uid() and not s.history
      )
    )
  );

notify pgrst, 'reload schema';
