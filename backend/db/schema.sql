-- =====================================================================
-- Servis AI - Supabase schema
-- Paste into: Supabase Dashboard -> SQL Editor -> New query -> Run
--
-- Reconstructed from how backend/ and frontend/ read and write data.
-- Safe to re-run: every statement is idempotent.
--
-- Design notes (driven by the code):
--   * user_id is TEXT, not a UUID. The Flutter app sends 'demo_user' and
--     the API defaults to 'anonymous'. It is NOT linked to auth.users.
--   * booking_id is a TEXT business key like 'SRV-1A2B3C4D'.
--   * No foreign keys on booking_id. The pipeline inserts notifications
--     BEFORE the bookings row exists, so a FK would make that insert fail.
--   * The backend should use the service_role key, which bypasses RLS.
--     RLS is enabled on every table so the public anon key cannot read
--     or write bookings, feedback, etc.
-- =====================================================================


-- ---------------------------------------------------------------------
-- 1. bookings  (backend/tools/booking_tool.py, scheduling_tool.py,
--               lifecycle_tool.py, routes/booking_routes.py)
-- ---------------------------------------------------------------------
create table if not exists public.bookings (
    id                          bigint generated always as identity primary key,
    booking_id                  text        not null unique,
    user_id                     text        not null default 'anonymous',

    provider_name               text,
    provider_phone              text,
    provider_rating             numeric,
    provider_distance_km        numeric,

    service_type                text,
    issue_description           text,
    location                    text,
    datetime_preference         text,

    booking_status              text        not null default 'confirmed',
    scheduling_status           text,
    assigned_slot               timestamptz,
    travel_buffer_minutes       integer,
    estimated_eta_minutes       integer,

    price                       numeric,
    currency                    text        not null default 'PKR',
    payment_status              text,

    calendar_event_created      boolean     not null default false,
    notification_status         text,
    provider_optimization_note  text,

    created_at                  timestamptz not null default now()
);

create index if not exists bookings_user_id_idx
    on public.bookings (user_id);
-- used by scheduling_tool.check_slot_conflict()
create index if not exists bookings_provider_slot_idx
    on public.bookings (provider_name, assigned_slot);


-- ---------------------------------------------------------------------
-- 2. booking_events  (lifecycle_tool.py; ordered by created_at)
-- ---------------------------------------------------------------------
create table if not exists public.booking_events (
    id          bigint generated always as identity primary key,
    booking_id  text        not null,
    event_type  text        not null,
    status      text,
    message     text,
    created_at  timestamptz not null default now()
);

create index if not exists booking_events_booking_idx
    on public.booking_events (booking_id, created_at);


-- ---------------------------------------------------------------------
-- 3. notifications  (notification_tool.py; ordered by created_at)
-- ---------------------------------------------------------------------
create table if not exists public.notifications (
    id              bigint generated always as identity primary key,
    booking_id      text        not null,
    recipient_type  text        not null,          -- 'user' | 'provider'
    channel         text        not null,          -- 'in_app' | 'whatsapp_simulated'
    title           text,
    message         text,
    status          text        not null default 'simulated',
    metadata        jsonb       not null default '{}'::jsonb,
    created_at      timestamptz not null default now()
);

create index if not exists notifications_booking_idx
    on public.notifications (booking_id, created_at);


-- ---------------------------------------------------------------------
-- 4. provider_reputation  (reputation_tool.py, matching_service.py)
--    One row per provider_name. Defaults match the code (score 0.75).
-- ---------------------------------------------------------------------
create table if not exists public.provider_reputation (
    id                      bigint generated always as identity primary key,
    provider_name           text        not null unique,
    total_feedback_count    integer     not null default 0,
    average_rating          numeric     not null default 0,
    reputation_score        numeric     not null default 0.75,
    future_matching_impact  numeric     not null default 0,
    last_feedback_summary   text,
    created_at              timestamptz not null default now(),
    updated_at              timestamptz not null default now()
);


-- ---------------------------------------------------------------------
-- 5. service_feedback  (feedback_tool.py)
-- ---------------------------------------------------------------------
create table if not exists public.service_feedback (
    id                          bigint generated always as identity primary key,
    booking_id                  text        not null,
    provider_name               text,
    rating                      integer     not null,
    feedback_text               text,
    sentiment                   text,
    complaint_type              text,              -- nullable: delay, price_dispute, provider_no_show, quality_issue
    dispute_severity            text        not null default 'none',
    escalation_required         boolean     not null default false,
    compensation_amount         numeric     not null default 0,
    provider_reputation_delta   numeric     not null default 0,
    future_matching_impact      numeric     not null default 0,
    resolution_status           text,
    created_at                  timestamptz not null default now()
);

create index if not exists service_feedback_booking_idx
    on public.service_feedback (booking_id);
create index if not exists service_feedback_provider_idx
    on public.service_feedback (provider_name);


-- ---------------------------------------------------------------------
-- 6. service_completion_evidence  (evidence_tool.py)
-- ---------------------------------------------------------------------
create table if not exists public.service_completion_evidence (
    id                       bigint generated always as identity primary key,
    booking_id               text        not null,
    completion_checklist     jsonb       not null default '{}'::jsonb,
    photo_evidence_required  boolean     not null default true,
    photo_evidence_url       text,
    video_evidence_url       text,
    evidence_status          text        not null default 'pending_upload',
    created_at               timestamptz not null default now()
);

create index if not exists service_completion_evidence_booking_idx
    on public.service_completion_evidence (booking_id);


-- ---------------------------------------------------------------------
-- 7. waitlist_queue  (cancellation_recovery_tool.py)
-- ---------------------------------------------------------------------
create table if not exists public.waitlist_queue (
    id                    bigint generated always as identity primary key,
    original_booking_id   text,
    user_id               text,
    cancelled_provider    text,
    replacement_provider  text,
    service_type          text,
    location              text,
    preferred_time        text,
    status                text,
    reason                text,
    created_at            timestamptz not null default now()
);


-- ---------------------------------------------------------------------
-- 8. profiles  (frontend: auth_gate.dart reads, username_screen.dart upserts)
--    This one IS tied to Supabase Auth. The Flutter app talks to it
--    directly with the anon key + the signed-in user's JWT.
-- ---------------------------------------------------------------------
create table if not exists public.profiles (
    id          uuid primary key references auth.users (id) on delete cascade,
    username    text,
    created_at  timestamptz not null default now(),
    updated_at  timestamptz not null default now()
);


-- =====================================================================
-- ROW LEVEL SECURITY
-- =====================================================================

-- Backend-only tables: RLS on, no policies => anon/authenticated roles get
-- no access. The backend's service_role key bypasses RLS automatically.
alter table public.bookings                    enable row level security;
alter table public.booking_events              enable row level security;
alter table public.notifications               enable row level security;
alter table public.provider_reputation         enable row level security;
alter table public.service_feedback            enable row level security;
alter table public.service_completion_evidence enable row level security;
alter table public.waitlist_queue              enable row level security;

-- profiles: each signed-in user can read/create/update only their own row.
alter table public.profiles enable row level security;

drop policy if exists "profiles_select_own" on public.profiles;
create policy "profiles_select_own" on public.profiles
    for select to authenticated
    using ((select auth.uid()) = id);

drop policy if exists "profiles_insert_own" on public.profiles;
create policy "profiles_insert_own" on public.profiles
    for insert to authenticated
    with check ((select auth.uid()) = id);

drop policy if exists "profiles_update_own" on public.profiles;
create policy "profiles_update_own" on public.profiles
    for update to authenticated
    using ((select auth.uid()) = id)
    with check ((select auth.uid()) = id);

-- Table privileges. Policies alone are not enough: without these GRANTs
-- every request fails with 42501 "permission denied" before RLS is checked.
-- Signed-in users read/write their own profile (RLS above limits them to
-- their own row). The backend's service_role key uses the other tables.
grant usage on schema public to anon, authenticated, service_role;
grant select, insert, update on public.profiles to authenticated;
grant all on all tables in schema public to service_role;
grant all on all sequences in schema public to service_role;


-- =====================================================================
-- OPTIONAL - ONLY if you put the ANON key (not service_role) in
-- backend/.env. This opens these tables to ANYONE who has your public
-- anon key, so use it for a throwaway local demo only. Uncomment to use.
-- =====================================================================
-- do $$
-- declare t text;
-- begin
--   foreach t in array array[
--     'bookings','booking_events','notifications','provider_reputation',
--     'service_feedback','service_completion_evidence','waitlist_queue'
--   ] loop
--     execute format('drop policy if exists "dev_anon_all" on public.%I', t);
--     execute format(
--       'create policy "dev_anon_all" on public.%I for all to anon using (true) with check (true)', t);
--   end loop;
-- end $$;

-- =====================================================================
-- MIGRATIONS (run after this file, in order)
--   db/migrations/002_customer_features.sql
--     favorites, provider_reviews, search_history, saved_searches,
--     recommendation_feedback, provider_reports (CONTRACT.md v1).
-- =====================================================================
