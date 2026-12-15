-- Luck'In · copie datée de la Carrière d'avant la bascule, pour TOUS les comptes, AVANT toute migration de données.
-- Ordre d'exécution : 1) security_fixes.sql  2) career.sql  3) ce fichier  4) seulement ensuite, la migration dans l'app.
-- Exécuté depuis l'éditeur SQL / le MCP (rôle postgres, la RLS ne s'applique pas) : copie data.jobs et data.contacts de chaque compte.
-- Rejouable : un compte déjà sauvegardé avec ce libellé n'est pas recopié. Les données restent dans la base, jamais dans git.
insert into public.career_backup (user_id, label, data)
select u.user_id, 'avant-bascule-carriere',
       jsonb_build_object('jobs', coalesce(u.data->'jobs','[]'::jsonb), 'contacts', coalesce(u.data->'contacts','[]'::jsonb))
  from public.user_data u
 where not exists (select 1 from public.career_backup b where b.user_id = u.user_id and b.label = 'avant-bascule-carriere');

-- Contrôle : une ligne par compte, mêmes comptages que dans user_data
select b.user_id,
       jsonb_array_length(b.data->'jobs')     as candidatures_sauvegardees,
       jsonb_array_length(u.data->'jobs')     as candidatures_dans_user_data,
       jsonb_array_length(b.data->'contacts') as contacts_sauvegardes,
       jsonb_array_length(u.data->'contacts') as contacts_dans_user_data
  from public.career_backup b join public.user_data u using (user_id)
 where b.label = 'avant-bascule-carriere';
