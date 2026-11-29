# Migrations Supabase

## Comment elles sont appliquées

**À la main, dans l'éditeur SQL de Supabase.** Il n'y a ni `supabase db push`,
ni table de suivi des migrations, ni CI qui les applique.

Conséquence à garder en tête en permanence : **ces fichiers ne sont pas la
source de vérité du schéma.** Ils décrivent ce qui *devrait* être en base.
Certains n'ont jamais été appliqués.

Preuve, relevée le 2026-11-29 : `0002_profiles_friendships.sql` déclare
`anon_read_profiles ... using (true)`, mais un sondage en lecture seule avec la
clé publiable renvoie zéro ligne sur `profiles`, `messages`, `friendships`,
`reports` et `analytics_events`. La base réelle est plus stricte que ses
fichiers.

**Donc : avant de conclure quoi que ce soit sur une permission, interroger la
base.** Un audit fondé sur ces seuls fichiers est non concluant.

```sql
-- L'état réel des policies
select tablename, policyname, cmd, roles,
       coalesce(qual, '—')       as using_expr,
       coalesce(with_check, '—') as check_expr
  from pg_policies
 where schemaname = 'public'
 order by tablename, cmd, policyname;

-- Les tables sans RLS (il ne devrait rien sortir)
select c.relname
  from pg_class c
  join pg_namespace n on n.oid = c.relnamespace
 where n.nspname = 'public' and c.relkind = 'r' and not c.relrowsecurity;

-- Les fonctions SECURITY DEFINER sans search_path figé
-- (vecteur classique d'élévation de privilèges ; il ne devrait rien sortir)
select p.proname
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public' and p.prosecdef
   and not exists (
     select 1 from unnest(coalesce(p.proconfig, '{}')) cfg
      where cfg like 'search_path=%'
   );
```

## Numéros en double

Quatre numéros portent deux fichiers chacun :

| Numéro | Fichiers |
|---|---|
| `0030` | `notification_targets_ios_voip.sql` · `profile_emojis.sql` |
| `0045` | `drop_missions.sql` · `push_token_single_owner.sql` |
| `0072` | `ai_levels.sql` · `country_counts.sql` |
| `0097` | `activity_signal_signed.sql` · `engaged_user.sql` |

**Ils ne sont volontairement pas renommés.** Renommer un fichier déjà appliqué
ferait perdre le seul lien entre ce qui est en base et ce qui est au dépôt —
et comme il n'existe aucune table de suivi, ce lien ne tient qu'au nom du
fichier et à la mémoire de qui l'a lancé. Le risque d'un renommage dépasse
largement la gêne du doublon.

Dans chaque paire, les deux fichiers touchent des objets **distincts**, donc
l'ordre entre deux homonymes est sans conséquence. Vérifié objet par objet :

| Numéro | Fichier A agit sur | Fichier B agit sur |
|---|---|---|
| `0030` | `notification_targets` | `profiles` |
| `0045` | `profiles` | fonction `notification_targets_claim_token` |
| `0072` | table `ai_levels` | index sur `profiles` + vue `country_counts` |
| `0097` | fonction `publish_activity` | `profiles` + fonctions `claim_engaged_user`, `confirm_engaged_user_sent` |

**Pour les prochaines :** prendre le numéro suivant le plus haut existant, et
vérifier qu'il est libre avant d'écrire :

```powershell
Get-ChildItem supabase\migrations\*.sql | Sort-Object Name -Descending | Select-Object -First 1
```

## En attente d'application

| Fichier | État | Pourquoi |
|---|---|---|
| `0048_profile_age_from_15.sql` | non appliqué | contrainte d'âge ; décision produit 16 ans partout, non tranchée en base |
| `0058_discover_feed_language.sql` | non appliqué | remplacé par les versions ultérieures de `discover_feed` |
| `0103_tighten_profiles_friendships_rls.sql` | **non appliqué, à relire** | referme l'écriture ouverte sur `profiles` et `friendships` ; lire la section « AVANT D'APPLIQUER » du fichier |

(Les deux premières lignes viennent de notes de session antérieures et
méritent d'être reconfirmées en base avec les requêtes ci-dessus.)

## Règles

- Jamais de migration destructive sur la base distante.
- Jamais de suppression de colonne ou de table sans avoir cherché tous ses
  usages dans `lib/`, `backend/` et `admin/`. Le service role ignore le RLS,
  donc une colonne « inutilisée côté app » peut être lue par le backend —
  c'est le cas de `profiles.email`, lue par `backend/ai_agents.js:175`.
- Tout fichier doit être rejouable : `create ... if not exists`,
  `drop policy if exists` avant `create policy`, `create or replace function`.
- Une policy restrictive ajoutée à côté d'une policy permissive ne restreint
  **rien** : plusieurs policies permissives se combinent en OU. Il faut
  supprimer l'ancienne.
