-- =====================================================================
-- Servis AI - migration 002: customer features (CONTRACT.md v1)
-- Paste into: Supabase Dashboard -> SQL Editor -> New query -> Run
-- Requires schema.sql (profiles table) to have been run first.
-- Safe to re-run: every statement is idempotent.
--
-- Tables: favorites, provider_reviews, search_history, saved_searches,
--         recommendation_feedback, provider_reports
--
-- * user_id is the Supabase Auth user (uuid). Rows are deleted with the user.
-- * Providers are external (Google Places); place_id is a TEXT identifier.
-- * The backend uses the service_role key (bypasses RLS). RLS policies below
--   limit direct client access to the signed-in user's own rows.
-- * search_history never stores GPS coordinates, only location text.
-- =====================================================================


-- ---------------------------------------------------------------------
-- 1. favorites (trusted providers): snapshot of the provider at save time
-- ---------------------------------------------------------------------
create table if not exists public.favorites (
    id                      bigint generated always as identity primary key,
    user_id                 uuid        not null references auth.users (id) on delete cascade,
    place_id                text        not null,
    name                    text        not null,
    category_label          text,
    address                 text,
    phone                   text,
    phone_dial              text,
    website                 text,
    maps_url                text,
    external_rating         numeric,
    external_rating_count   integer,
    source                  text        not null default 'google_places',
    notes                   text        not null default '',
    created_at              timestamptz not null default now(),
    updated_at              timestamptz not null default now(),
    constraint favorites_user_place_key unique (user_id, place_id),
    constraint favorites_notes_len check (char_length(notes) <= 1000),
    constraint favorites_place_id_len check (char_length(place_id) between 1 and 512)
);

create index if not exists favorites_user_created_idx
    on public.favorites (user_id, created_at desc);


-- ---------------------------------------------------------------------
-- 2. provider_reviews (community reviews, always self-reported)
-- ---------------------------------------------------------------------
create table if not exists public.provider_reviews (
    id                  bigint generated always as identity primary key,
    user_id             uuid        not null references auth.users (id) on delete cascade,
    place_id            text        not null,
    provider_name       text        not null,
    category_label      text,
    overall             smallint    not null,
    quality             smallint,
    professionalism     smallint,
    punctuality         smallint,
    pricing_fairness    smallint,
    problem_resolved    boolean,
    body                text        not null default '',
    verification        text        not null default 'self_reported',
    created_at          timestamptz not null default now(),
    updated_at          timestamptz not null default now(),
    constraint provider_reviews_user_place_key unique (user_id, place_id),
    constraint provider_reviews_overall_range check (overall between 1 and 5),
    constraint provider_reviews_quality_range check (quality is null or quality between 1 and 5),
    constraint provider_reviews_professionalism_range
        check (professionalism is null or professionalism between 1 and 5),
    constraint provider_reviews_punctuality_range check (punctuality is null or punctuality between 1 and 5),
    constraint provider_reviews_pricing_fairness_range
        check (pricing_fairness is null or pricing_fairness between 1 and 5),
    constraint provider_reviews_body_len check (char_length(body) <= 2000),
    constraint provider_reviews_verification check (verification in ('self_reported'))
);

create index if not exists provider_reviews_place_idx
    on public.provider_reviews (place_id, created_at desc);
create index if not exists provider_reviews_user_idx
    on public.provider_reviews (user_id, created_at desc);


-- ---------------------------------------------------------------------
-- 3. search_history (written by POST /api/orchestrate for signed-in users)
-- ---------------------------------------------------------------------
create table if not exists public.search_history (
    id                  bigint generated always as identity primary key,
    user_id             uuid        not null references auth.users (id) on delete cascade,
    query_text          text        not null,
    service_type        text,
    location_text       text,
    status              text,
    result_place_ids    text[]      not null default '{}',
    created_at          timestamptz not null default now(),
    constraint search_history_query_len check (char_length(query_text) <= 2000),
    constraint search_history_result_ids_max check (coalesce(array_length(result_place_ids, 1), 0) <= 10)
);

create index if not exists search_history_user_created_idx
    on public.search_history (user_id, created_at desc);


-- ---------------------------------------------------------------------
-- 4. saved_searches
-- ---------------------------------------------------------------------
create table if not exists public.saved_searches (
    id          bigint generated always as identity primary key,
    user_id     uuid        not null references auth.users (id) on delete cascade,
    query_text  text        not null,
    label       text,
    created_at  timestamptz not null default now(),
    constraint saved_searches_user_query_key unique (user_id, query_text),
    constraint saved_searches_query_len check (char_length(query_text) between 1 and 2000),
    constraint saved_searches_label_len check (label is null or char_length(label) <= 200)
);

create index if not exists saved_searches_user_created_idx
    on public.saved_searches (user_id, created_at desc);


-- ---------------------------------------------------------------------
-- 5. recommendation_feedback (stored only; does not change ranking)
-- ---------------------------------------------------------------------
create table if not exists public.recommendation_feedback (
    id              bigint generated always as identity primary key,
    user_id         uuid        not null references auth.users (id) on delete cascade,
    query_text      text        not null,
    service_type    text,
    location_text   text,
    verdict         text        not null,
    comment         text,
    place_ids       text[]      not null default '{}',
    created_at      timestamptz not null default now(),
    constraint recommendation_feedback_verdict
        check (verdict in ('relevant', 'partly_relevant', 'not_suitable')),
    constraint recommendation_feedback_comment_len check (comment is null or char_length(comment) <= 1000)
);

create index if not exists recommendation_feedback_user_created_idx
    on public.recommendation_feedback (user_id, created_at desc);


-- ---------------------------------------------------------------------
-- 6. provider_reports (never change provider data)
-- ---------------------------------------------------------------------
create table if not exists public.provider_reports (
    id                  bigint generated always as identity primary key,
    user_id             uuid        not null references auth.users (id) on delete cascade,
    place_id            text        not null,
    provider_name       text        not null,
    provider_snapshot   jsonb       not null default '{}'::jsonb,
    reason              text        not null,
    details             text,
    status              text        not null default 'open',
    created_at          timestamptz not null default now(),
    constraint provider_reports_reason check (reason in (
        'incorrect_phone', 'incorrect_address', 'permanently_closed',
        'incorrect_category', 'duplicate_listing')),
    constraint provider_reports_status check (status in ('open', 'resolved', 'dismissed')),
    constraint provider_reports_details_len check (details is null or char_length(details) <= 1000)
);

create index if not exists provider_reports_place_idx
    on public.provider_reports (place_id);
create index if not exists provider_reports_user_idx
    on public.provider_reports (user_id, created_at desc);


-- =====================================================================
-- ROW LEVEL SECURITY: signed-in users can only touch their own rows.
-- =====================================================================
alter table public.favorites               enable row level security;
alter table public.provider_reviews        enable row level security;
alter table public.search_history          enable row level security;
alter table public.saved_searches          enable row level security;
alter table public.recommendation_feedback enable row level security;
alter table public.provider_reports        enable row level security;

-- Full own-row access: favorites, provider_reviews, search_history, saved_searches.
do $$
declare t text;
begin
  foreach t in array array['favorites', 'provider_reviews', 'search_history', 'saved_searches'] loop
    execute format('drop policy if exists "%s_select_own" on public.%I', t, t);
    execute format('create policy "%s_select_own" on public.%I for select to authenticated '
                   'using ((select auth.uid()) = user_id)', t, t);
    execute format('drop policy if exists "%s_insert_own" on public.%I', t, t);
    execute format('create policy "%s_insert_own" on public.%I for insert to authenticated '
                   'with check ((select auth.uid()) = user_id)', t, t);
    execute format('drop policy if exists "%s_update_own" on public.%I', t, t);
    execute format('create policy "%s_update_own" on public.%I for update to authenticated '
                   'using ((select auth.uid()) = user_id) with check ((select auth.uid()) = user_id)', t, t);
    execute format('drop policy if exists "%s_delete_own" on public.%I', t, t);
    execute format('create policy "%s_delete_own" on public.%I for delete to authenticated '
                   'using ((select auth.uid()) = user_id)', t, t);
  end loop;
end $$;

-- Insert + read own: recommendation_feedback, provider_reports.
do $$
declare t text;
begin
  foreach t in array array['recommendation_feedback', 'provider_reports'] loop
    execute format('drop policy if exists "%s_select_own" on public.%I', t, t);
    execute format('create policy "%s_select_own" on public.%I for select to authenticated '
                   'using ((select auth.uid()) = user_id)', t, t);
    execute format('drop policy if exists "%s_insert_own" on public.%I', t, t);
    execute format('create policy "%s_insert_own" on public.%I for insert to authenticated '
                   'with check ((select auth.uid()) = user_id)', t, t);
  end loop;
end $$;

-- Table privileges (policies alone are not enough; see schema.sql).
grant usage on schema public to authenticated, service_role;

grant select, insert, update, delete on public.favorites        to authenticated;
grant select, insert, update, delete on public.provider_reviews to authenticated;
grant select, insert, update, delete on public.search_history   to authenticated;
grant select, insert, update, delete on public.saved_searches   to authenticated;
grant select, insert on public.recommendation_feedback to authenticated;
grant select, insert on public.provider_reports        to authenticated;

grant all on public.favorites, public.provider_reviews, public.search_history,
             public.saved_searches, public.recommendation_feedback, public.provider_reports
    to service_role;
grant all on all sequences in schema public to service_role;
