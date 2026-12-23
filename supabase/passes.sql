-- ============================================================
-- Reindeer Race Night: owners' passes (PassKit) add-on
-- Run once in Supabase > SQL Editor, after schema.sql.
-- ============================================================

create table if not exists public.passes (
  player_id  uuid primary key references public.players on delete cascade,
  meeting_id uuid not null references public.meetings on delete cascade,
  passkit_id text not null,          -- PassKit member id
  url        text not null,          -- https://pub1.pskt.io/<id>
  updated_at timestamptz not null default now()
);

alter table public.passes enable row level security;

-- You can see your own pass link; the bookie sees everyone's.
-- Only the owner-pass Edge Function writes here.
drop policy if exists "read own pass" on public.passes;
create policy "read own pass" on public.passes for select to authenticated
  using (public.is_host(meeting_id) or public.is_me(player_id));

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    begin
      alter publication supabase_realtime add table public.passes;
    exception when duplicate_object then null;
    end;
  end if;
end $$;
