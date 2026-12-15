-- Luck'In · correctifs de sécurité signalés par les alertes Supabase (fonctions SECURITY DEFINER)
-- Code des 4 fonctions relu avant d'écrire ce fichier :
--   delete_me()               supprime auth.users où id = auth.uid()            → utile seulement connecté (Réglages › supprimer mon compte)
--   is_groupmate(other)       compare auth.uid() aux membres des groupes        → utilisée par les policies RLS, toujours avec une session
--   join_group(invite)        insère (groupe, auth.uid())                       → seulement connecté (rejoindre un groupe)
--   keep_user_data_history()  fonction de DÉCLENCHEUR sur user_data             → n'a jamais besoin d'être appelable depuis l'API
-- Sans connexion, auth.uid() est nul : ces appels ne faisaient rien d'utile (erreur ou aucun effet), donc aucun usage légitime sans connexion.
-- Effet à connaître : une requête sans connexion sur une table dont la policy appelle is_groupmate répondra « permission denied »
-- au lieu de « liste vide ». Aucune donnée n'est exposée dans les deux cas, et l'app interroge toujours avec une session.

-- delete_me, is_groupmate, join_group : connectés seulement
revoke execute on function public.delete_me()            from public, anon;
revoke execute on function public.is_groupmate(uuid)     from public, anon;
revoke execute on function public.join_group(text)       from public, anon;
grant  execute on function public.delete_me()            to authenticated;
grant  execute on function public.is_groupmate(uuid)     to authenticated;
grant  execute on function public.join_group(text)       to authenticated;

-- keep_user_data_history : personne ne l'appelle ; le déclencheur continue de fonctionner
-- (Postgres ne vérifie le droit EXECUTE d'une fonction de déclencheur qu'à la création du déclencheur, pas à chaque tir)
revoke execute on function public.keep_user_data_history() from public, anon, authenticated;

-- Vérification après exécution : doit renvoyer anon = false partout, et authenticated = false pour keep_user_data_history seulement
-- select p.proname,
--        has_function_privilege('anon', p.oid, 'execute') as anon,
--        has_function_privilege('authenticated', p.oid, 'execute') as authenticated
--   from pg_proc p join pg_namespace n on n.oid = p.pronamespace
--  where n.nspname = 'public' and p.proname in ('delete_me','is_groupmate','join_group','keep_user_data_history');
