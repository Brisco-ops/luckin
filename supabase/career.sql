-- Luck'In · Carrière sur de vraies tables (lot 1)
-- À exécuter une seule fois dans Supabase › SQL Editor. Rejouable sans dégât (if not exists / drop policy if exists).
-- Aucune donnée personnelle ici : la migration des données se fait dans l'app, avec la session de chaque utilisateur.
--
-- Qui peut quoi :
--   propriétaire (user_id = auth.uid())      : lit, écrit, supprime ses lignes career_*
--   délégué (compte « pipeline », career_delegates) : idem, pour les seuls propriétaires qui l'ont autorisé, sur les 8 tables career_*
--   career_delegates, career_backup          : propriétaire seul (le délégué n'y a aucun accès)
--   anon (sans connexion)                    : rien
--   user_data, user_data_history, profiles, groups, pay_*, bucket brain : inchangés, le délégué n'y a aucune policy

-- ---------- schéma privé (non exposé par l'API) pour la fonction des policies ----------
create schema if not exists private;
revoke all on schema private from public, anon;
grant usage on schema private to authenticated;

-- ---------- délégations : « ce compte peut gérer ma Carrière » ----------
create table if not exists public.career_delegates (
  owner      uuid not null references auth.users(id) on delete cascade default auth.uid(),
  delegate   uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (owner, delegate),
  check (owner <> delegate)
);
alter table public.career_delegates enable row level security;
drop policy if exists "délégués: le propriétaire lit" on public.career_delegates;
drop policy if exists "délégués: le propriétaire ajoute" on public.career_delegates;
drop policy if exists "délégués: le propriétaire retire" on public.career_delegates;
create policy "délégués: le propriétaire lit"    on public.career_delegates for select to authenticated using (owner = auth.uid());
create policy "délégués: le propriétaire ajoute" on public.career_delegates for insert to authenticated with check (owner = auth.uid() and delegate <> owner);
create policy "délégués: le propriétaire retire" on public.career_delegates for delete to authenticated using (owner = auth.uid());
-- pas de policy update : on retire puis on ajoute. Le délégué ne peut ni lire, ni s'ajouter, ni s'autoriser.
revoke all on public.career_delegates from anon;

-- Règle pour toute fonction SECURITY DEFINER de ce fichier : search_path = '' (noms entièrement qualifiés),
-- revoke execute from public, anon, puis grant execute to authenticated.
-- Vrai si l'appelant est le propriétaire, ou un délégué que ce propriétaire a autorisé.
-- SECURITY DEFINER pour lire career_delegates, que le délégué n'a pas le droit de lire lui-même.
create or replace function private.career_allowed(p_owner uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select p_owner is not null and auth.uid() is not null and (
    p_owner = auth.uid()
    or exists (select 1 from public.career_delegates d where d.owner = p_owner and d.delegate = auth.uid()));
$$;
revoke all on function private.career_allowed(uuid) from public, anon;
grant execute on function private.career_allowed(uuid) to authenticated;

create or replace function private.career_touch() returns trigger
language plpgsql set search_path = '' as $$
begin new.updated_at := pg_catalog.now(); return new; end $$;
revoke all on function private.career_touch() from public, anon, authenticated;  -- fonction de déclencheur, jamais appelée à la main

-- ---------- comptes cibles (flux spontané, SPEC §4.2) ----------
create table if not exists public.career_target_accounts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade default auth.uid(),
  company text not null,
  family text check (family in ('A','B','C')),
  country text, city text,
  careers_site text,
  trigger_signal text, signal_source_url text, signal_date date,
  approach_status text not null default 'identifie'
    check (approach_status in ('identifie','contact_trouve','message_pret','envoye','reponse','clos')),
  priority int, notes text,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(), deleted_at timestamptz
);

-- ---------- candidatures (champs actuels de db.jobs + SPEC §4.1) ----------
create table if not exists public.career_applications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade default auth.uid(),
  legacy_id text,                       -- ancien id de db.jobs (7 caractères), sert à la migration rejouable
  -- champs de l'app
  company text not null default '', role text not null default '', contract text not null default '',
  location text not null default '', link text not null default '',
  applied_on date,                      -- db.jobs[].date
  status text not null default 'envoyee' check (status in ('envoyee','entretien','offre','refus','silence')),
  contact text not null default '',     -- texte libre de l'app
  note text not null default '',        -- note libre de Fabrice (pas le score)
  stage text not null default '', reason text not null default '',
  extra jsonb not null default '{}',    -- tout champ inconnu de l'ancien journal : rien n'est perdu à la migration
  -- champs du pipeline (SPEC §4.1)
  pipeline_status text check (pipeline_status in ('trouvee','ecartee','qualifiee','en_reserve','dossier_en_cours','controle_qa','a_corriger','a_revoir_fabrice','pret_a_valider','valide','abandonnee','candidature_en_cours','attente_fabrice','envoyee','relancee_1','relancee_2','silence','entretien','offre','refus')),
  family text check (family in ('A','B','C')),
  source text,
  dedup_key text,
  score int, score_detail jsonb,
  gap_reason text,
  lang text check (lang in ('fr','en','es')),
  sheet jsonb,
  cv_version text, cv_url text, letter_url text,
  qa_result jsonb,
  flow_type text not null default 'offre' check (flow_type in ('offre','spontane')),
  target_account_id uuid references public.career_target_accounts(id) on delete set null,
  deadline date,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(), deleted_at timestamptz
);
create unique index if not exists career_applications_legacy on public.career_applications (user_id, legacy_id) where legacy_id is not null;
create unique index if not exists career_applications_dedup  on public.career_applications (user_id, dedup_key) where dedup_key is not null and deleted_at is null;

-- ---------- entretiens et relances (éclatés de jobs[].interviews / jobs[].relances) ----------
create table if not exists public.career_interviews (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade default auth.uid(),
  application_id uuid not null references public.career_applications(id) on delete cascade,
  legacy_key text,                      -- <ancien id candidature>:<rang>, migration rejouable
  date date, time text not null default '', kind text not null default 'visio', note text not null default '',
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(), deleted_at timestamptz
);
create unique index if not exists career_interviews_legacy on public.career_interviews (user_id, legacy_key) where legacy_key is not null;

create table if not exists public.career_followups (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade default auth.uid(),
  application_id uuid not null references public.career_applications(id) on delete cascade,
  legacy_key text,
  date date not null, note text not null default '',
  sent_by text not null default 'user' check (sent_by in ('user','agent')),
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(), deleted_at timestamptz
);
create unique index if not exists career_followups_legacy on public.career_followups (user_id, legacy_key) where legacy_key is not null;

-- ---------- contacts (champs actuels de db.contacts + SPEC §4.3) ----------
create table if not exists public.career_contacts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade default auth.uid(),
  legacy_id text,
  name text not null default '', company text not null default '', role text not null default '',
  email text not null default '', linkedin text not null default '', phone text not null default '',
  met text not null default '', notes text not null default '',
  next_on date,                         -- db.contacts[].next : à recontacter le
  last_on date,                         -- db.contacts[].last
  msgs jsonb not null default '[]',     -- messages écrits depuis l'app (30 max)
  extra jsonb not null default '{}',
  link_type text check (link_type in ('1er degré','alumni ICN','alumni Albert School','alumni Paris 1','ex-Natixis','2e degré','inconnu')),
  probability numeric check (probability between 0 and 1),
  path text, ready_message text,
  proposed_channel text check (proposed_channel in ('LinkedIn','email pro')),
  approach_status text, source_info text,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(), deleted_at timestamptz
);
create unique index if not exists career_contacts_legacy on public.career_contacts (user_id, legacy_id) where legacy_id is not null;

create table if not exists public.career_contact_links (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade default auth.uid(),
  contact_id uuid not null references public.career_contacts(id) on delete cascade,
  application_id uuid not null references public.career_applications(id) on delete cascade,
  role text not null check (role in ('recruteur','manager','référent interne','intermédiaire')),
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(), deleted_at timestamptz,
  unique (contact_id, application_id, role)
);

-- ---------- journal du pipeline (ajout seul, SPEC §4.4) ----------
create table if not exists public.career_pipeline_log (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade default auth.uid(),
  application_id uuid references public.career_applications(id) on delete set null,
  from_status text, to_status text,
  agent text,
  written_by uuid not null,             -- compte qui a écrit la ligne : imposé par le serveur, non falsifiable
  at timestamptz not null default now(),
  details jsonb not null default '{}'
);
create or replace function private.career_log_stamp() returns trigger
language plpgsql set search_path = '' as $$
begin new.written_by := auth.uid(); return new; end $$;
revoke all on function private.career_log_stamp() from public, anon, authenticated;  -- fonction de déclencheur
drop trigger if exists career_pipeline_log_stamp on public.career_pipeline_log;
create trigger career_pipeline_log_stamp before insert on public.career_pipeline_log
  for each row execute function private.career_log_stamp();

-- ---------- règles apprises (SPEC §4.5) ----------
create table if not exists public.career_learned_rules (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade default auth.uid(),
  agent text not null, rule text not null,
  origin text not null default 'correction' check (origin in ('correction','analyse_hebdo')),
  date date not null default current_date,
  active boolean not null default true,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(), deleted_at timestamptz
);

-- ---------- sauvegarde datée de la Carrière d'avant la bascule (propriétaire seul) ----------
create table if not exists public.career_backup (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade default auth.uid(),
  taken_at timestamptz not null default now(),
  label text not null default '',
  data jsonb not null                   -- {jobs:[…], contacts:[…]} tels qu'ils étaient dans user_data
);
alter table public.career_backup enable row level security;
drop policy if exists "backup: le propriétaire lit" on public.career_backup;
drop policy if exists "backup: le propriétaire ajoute" on public.career_backup;
create policy "backup: le propriétaire lit"    on public.career_backup for select to authenticated using (user_id = auth.uid());
create policy "backup: le propriétaire ajoute" on public.career_backup for insert to authenticated with check (user_id = auth.uid());
revoke all on public.career_backup from anon;
-- ni update ni delete : une sauvegarde ne se modifie pas

-- ---------- déclencheurs updated_at, index, RLS, droits : les 8 tables career_* ----------
do $$
declare t text;
begin
  foreach t in array array['career_applications','career_interviews','career_followups','career_contacts',
                           'career_contact_links','career_target_accounts','career_pipeline_log','career_learned_rules'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon', t);
    execute format('create index if not exists %I on public.%I (user_id)', t||'_user', t);
    if t <> 'career_pipeline_log' then
      execute format('create index if not exists %I on public.%I (user_id, updated_at)', t||'_upd', t);
      execute format('drop trigger if exists %I on public.%I', t||'_touch', t);
      execute format('create trigger %I before update on public.%I for each row execute function private.career_touch()', t||'_touch', t);
      execute format('drop policy if exists "career: propriétaire ou délégué" on public.%I', t);
      execute format('create policy "career: propriétaire ou délégué" on public.%I for all to authenticated using (private.career_allowed(user_id)) with check (private.career_allowed(user_id))', t);
    end if;
  end loop;
end $$;
create index if not exists career_interviews_app on public.career_interviews (application_id);
create index if not exists career_followups_app  on public.career_followups (application_id);
create index if not exists career_pipeline_log_app on public.career_pipeline_log (application_id, at);

-- journal : lecture et ajout seulement (jamais de modification ni de suppression)
drop policy if exists "journal: lire" on public.career_pipeline_log;
drop policy if exists "journal: ajouter" on public.career_pipeline_log;
create policy "journal: lire"    on public.career_pipeline_log for select to authenticated using (private.career_allowed(user_id));
create policy "journal: ajouter" on public.career_pipeline_log for insert to authenticated with check (private.career_allowed(user_id));
