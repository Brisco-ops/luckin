-- Luck'In · liste des comptes pour lesquels la Carrière passe sur les tables career_* (bascule ouverte compte par compte)
-- Sans ligne ici, un compte reste sur l'ancien fonctionnement (journal user_data). L'app et la fonction push lisent cette liste.
-- Chaque compte ne voit que sa propre ligne ; personne ne peut s'ajouter : on ajoute une ligne depuis l'éditeur SQL (ou le MCP) :
--   insert into public.career_enabled (user_id) values ('<uuid du compte>') on conflict do nothing;
-- Pour fermer la bascule d'un compte : delete from public.career_enabled where user_id = '<uuid>';
create table if not exists public.career_enabled (
  user_id uuid primary key references auth.users(id) on delete cascade,
  enabled_at timestamptz not null default now()
);
alter table public.career_enabled enable row level security;
drop policy if exists "bascule: voir la sienne" on public.career_enabled;
create policy "bascule: voir la sienne" on public.career_enabled for select to authenticated using (user_id = auth.uid());
revoke all on public.career_enabled from anon;
revoke insert, update, delete on public.career_enabled from authenticated;
