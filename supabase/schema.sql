-- ============================================================
-- Reindeer Race Night: Supabase setup
-- Paste this whole file into Supabase > SQL Editor > New query, then Run.
-- Safe to run on a fresh project. It creates tables, security rules,
-- the betting functions and turns on live updates.
-- ============================================================

create extension if not exists pgcrypto with schema extensions;

-- ---------- tables ----------

create table if not exists public.meetings (
  id          uuid primary key default gen_random_uuid(),
  host_id     uuid not null default auth.uid(),
  title       text not null,
  join_code   text not null unique,
  start_bank  int  not null default 1000 check (start_bank > 0),
  owners_on   boolean not null default true,
  bookie      int  not null default 0,
  created_at  timestamptz not null default now()
);

create table if not exists public.players (
  id           uuid primary key default gen_random_uuid(),
  meeting_id   uuid not null references public.meetings on delete cascade,
  name         text not null check (char_length(name) between 1 and 40),
  bank         int  not null default 0 check (bank >= 0),
  bailouts     int  not null default 0,
  joined       boolean not null default false,   -- has set a PIN on a phone
  auth_user_id uuid,                              -- the phone that claimed this name
  sort         int  not null default 0,
  created_at   timestamptz not null default now()
);
create index if not exists players_meeting on public.players (meeting_id);

-- PINs live in their own table that nobody can read directly.
create table if not exists public.player_pins (
  player_id    uuid primary key references public.players on delete cascade,
  pin_hash     text not null,
  failed       int  not null default 0,
  locked_until timestamptz
);

create table if not exists public.syndicates (
  player_id   uuid primary key references public.players on delete cascade,
  meeting_id  uuid not null references public.meetings on delete cascade,
  reindeer_no int  not null check (reindeer_no between 0 and 11)
);

create table if not exists public.races (
  id            uuid primary key default gen_random_uuid(),
  meeting_id    uuid not null references public.meetings on delete cascade,
  idx           int  not null,
  name          text not null,
  furlongs      int  not null,
  is_gn         boolean not null default false,
  runners       int[] not null,
  weather       text,                          -- only filled in once revealed
  weather_shown boolean not null default false,
  news          jsonb not null default '[]',   -- only the revealed paddock news
  news_shown    int  not null default 0,
  status        text not null default 'upcoming'
                check (status in ('upcoming','open','running','settled')),
  odds          jsonb,   -- {"0":[5,2], ...} current fractional odds by reindeer number
  probs         jsonb,   -- {"0":0.21, ...} win chances, used for forecast odds
  prev_odds     jsonb,
  place_terms   jsonb,   -- {"k":3,"f":0.2} or null for win only
  result        jsonb,   -- finishing order, fallers, incidents, timings
  sp            jsonb,
  settled_at    timestamptz,
  unique (meeting_id, idx)
);

-- Weather and paddock news before they are revealed: host only.
create table if not exists public.race_secrets (
  race_id    uuid primary key references public.races on delete cascade,
  meeting_id uuid not null references public.meetings on delete cascade,
  weather    text not null,
  news       jsonb not null
);

create table if not exists public.bets (
  id          uuid primary key default gen_random_uuid(),
  meeting_id  uuid not null references public.meetings on delete cascade,
  race_id     uuid not null references public.races on delete cascade,
  player_id   uuid not null references public.players on delete cascade,
  type        text not null check (type in ('win','ew','fc')),
  sel         int[] not null,
  stake       int  not null check (stake > 0),
  odds        jsonb not null,   -- {"n":5,"d":2} or {"fc":24}
  place_terms jsonb,
  source      text not null default 'laptop',
  ret         int,              -- filled in when the race is settled
  created_at  timestamptz not null default now()
);
create index if not exists bets_race on public.bets (race_id);
create index if not exists bets_meeting on public.bets (meeting_id);

-- Every pound that moves gets a row here.
create table if not exists public.ledger (
  id          bigint generated always as identity primary key,
  meeting_id  uuid not null references public.meetings on delete cascade,
  player_id   uuid not null references public.players on delete cascade,
  race_id     uuid references public.races on delete cascade,
  amount      int  not null,
  reason      text not null check (reason in ('stake','refund','payout','owner_bonus','bailout','adjust')),
  created_at  timestamptz not null default now()
);
create index if not exists ledger_meeting on public.ledger (meeting_id);

-- ---------- helpers ----------

create or replace function public.is_host(m uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.meetings where id = m and host_id = auth.uid());
$$;

create or replace function public.is_me(p uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.players where id = p and auth_user_id = auth.uid());
$$;

-- ---------- security rules ----------

alter table public.meetings     enable row level security;
alter table public.players      enable row level security;
alter table public.player_pins  enable row level security;
alter table public.syndicates   enable row level security;
alter table public.races        enable row level security;
alter table public.race_secrets enable row level security;
alter table public.bets         enable row level security;
alter table public.ledger       enable row level security;

drop policy if exists "read meetings" on public.meetings;
drop policy if exists "host creates meetings" on public.meetings;
drop policy if exists "host edits meetings" on public.meetings;
drop policy if exists "host deletes meetings" on public.meetings;
create policy "read meetings" on public.meetings for select to authenticated using (true);
create policy "host creates meetings" on public.meetings for insert to authenticated with check (host_id = auth.uid());
create policy "host edits meetings" on public.meetings for update to authenticated using (host_id = auth.uid());
create policy "host deletes meetings" on public.meetings for delete to authenticated using (host_id = auth.uid());

drop policy if exists "read players" on public.players;
drop policy if exists "host manages players" on public.players;
create policy "read players" on public.players for select to authenticated using (true);
create policy "host manages players" on public.players for all to authenticated
  using (public.is_host(meeting_id)) with check (public.is_host(meeting_id));

-- player_pins: no policies at all, so only the functions below can touch it.

drop policy if exists "read syndicates" on public.syndicates;
drop policy if exists "host manages syndicates" on public.syndicates;
create policy "read syndicates" on public.syndicates for select to authenticated using (true);
create policy "host manages syndicates" on public.syndicates for all to authenticated
  using (public.is_host(meeting_id)) with check (public.is_host(meeting_id));

drop policy if exists "read races" on public.races;
drop policy if exists "host manages races" on public.races;
create policy "read races" on public.races for select to authenticated using (true);
create policy "host manages races" on public.races for all to authenticated
  using (public.is_host(meeting_id)) with check (public.is_host(meeting_id));

drop policy if exists "host only secrets" on public.race_secrets;
create policy "host only secrets" on public.race_secrets for all to authenticated
  using (public.is_host(meeting_id)) with check (public.is_host(meeting_id));

-- Bets and the ledger: you see your own, the host sees everything.
-- Nobody writes them directly; the functions below do.
drop policy if exists "read own bets" on public.bets;
create policy "read own bets" on public.bets for select to authenticated
  using (public.is_host(meeting_id) or public.is_me(player_id));

drop policy if exists "read own ledger" on public.ledger;
create policy "read own ledger" on public.ledger for select to authenticated
  using (public.is_host(meeting_id) or public.is_me(player_id));

-- ---------- functions the app calls ----------

-- A phone claims a name with a 4-digit PIN (sets it the first time).
create or replace function public.claim_player(p_player uuid, p_pin text) returns boolean
language plpgsql security definer set search_path = public, extensions as $$
declare v_pin public.player_pins;
begin
  if auth.uid() is null then raise exception 'Not signed in'; end if;
  if p_pin !~ '^[0-9]{4}$' then raise exception 'Your PIN must be 4 digits'; end if;
  perform 1 from public.players where id = p_player for update;
  if not found then raise exception 'Player not found'; end if;

  select * into v_pin from public.player_pins where player_id = p_player;
  if not found then
    insert into public.player_pins (player_id, pin_hash) values (p_player, crypt(p_pin, gen_salt('bf')));
  else
    if v_pin.locked_until is not null and v_pin.locked_until > now() then
      raise exception 'Too many wrong PINs. Wait a minute and try again.';
    end if;
    if v_pin.pin_hash <> crypt(p_pin, v_pin.pin_hash) then
      update public.player_pins
         set failed = failed + 1,
             locked_until = case when failed + 1 >= 5 then now() + interval '1 minute' end
       where player_id = p_player;
      return false;
    end if;
    update public.player_pins set failed = 0, locked_until = null where player_id = p_player;
  end if;

  update public.players set joined = true, auth_user_id = auth.uid() where id = p_player;
  return true;
end $$;

-- Place a bet. Checks betting is open, the money is there and takes the odds
-- from the race itself, never from the phone.
create or replace function public.place_bet(p_race uuid, p_player uuid, p_type text, p_sel int[], p_stake int)
returns public.bets
language plpgsql security definer set search_path = public as $$
declare
  r public.races; p public.players; b public.bets;
  v_host boolean; v_odds jsonb; v_terms jsonb; pa float8; pb float8; q float8; n int;
begin
  select * into r from public.races where id = p_race for share;
  if not found then raise exception 'Race not found'; end if;
  v_host := public.is_host(r.meeting_id);

  select * into p from public.players where id = p_player and meeting_id = r.meeting_id for update;
  if not found then raise exception 'Player not found'; end if;
  if not v_host and p.auth_user_id is distinct from auth.uid() then
    raise exception 'You can only bet with your own money';
  end if;

  if r.status not in ('upcoming','open') or (not v_host and r.status <> 'open') then
    raise exception 'Betting is closed for this race';
  end if;
  if exists (select 1 from public.races where meeting_id = r.meeting_id and idx < r.idx and status <> 'settled') then
    raise exception 'That is not the next race';
  end if;
  if p_stake is null or p_stake <= 0 then raise exception 'Enter a stake'; end if;
  if p_stake > p.bank then raise exception '% only has £%', p.name, p.bank; end if;
  if p_type not in ('win','ew','fc') then raise exception 'Unknown bet type'; end if;
  if coalesce(array_length(p_sel, 1), 0) <> (case when p_type = 'fc' then 2 else 1 end) then
    raise exception 'Pick % reindeer', case when p_type = 'fc' then 'two' else 'one' end;
  end if;
  if not (p_sel <@ r.runners) then raise exception 'That reindeer is not in this race'; end if;

  if p_type = 'fc' then
    if p_sel[1] = p_sel[2] then raise exception 'Pick two different reindeer'; end if;
    pa := (r.probs ->> p_sel[1]::text)::float8;
    pb := (r.probs ->> p_sel[2]::text)::float8;
    if pa is null or pb is null then raise exception 'Odds are not ready yet'; end if;
    q := pa * pb / (1 - pa);
    n := greatest(2, least(500, round((1 / (q * 1.3) - 1)::numeric)::int));
    v_odds := jsonb_build_object('fc', n);
  else
    if r.odds -> p_sel[1]::text is null then raise exception 'Odds are not ready yet'; end if;
    v_odds := jsonb_build_object('n', (r.odds -> p_sel[1]::text ->> 0)::int,
                                 'd', (r.odds -> p_sel[1]::text ->> 1)::int);
    if p_type = 'ew' then
      if r.place_terms is null then raise exception 'No each-way betting in this race'; end if;
      v_terms := r.place_terms;
    end if;
  end if;

  update public.players set bank = bank - p_stake where id = p.id;
  insert into public.bets (meeting_id, race_id, player_id, type, sel, stake, odds, place_terms, source)
       values (r.meeting_id, r.id, p.id, p_type, p_sel, p_stake, v_odds, v_terms,
               case when v_host then 'laptop' else 'phone' end)
    returning * into b;
  insert into public.ledger (meeting_id, player_id, race_id, amount, reason)
       values (r.meeting_id, p.id, r.id, -p_stake, 'stake');
  return b;
end $$;

-- Cancel a bet before the off (the host, or the punter on their own phone).
create or replace function public.undo_bet(p_bet uuid) returns void
language plpgsql security definer set search_path = public as $$
declare b public.bets; v_status text;
begin
  select * into b from public.bets where id = p_bet for update;
  if not found then raise exception 'Bet not found'; end if;
  if not public.is_host(b.meeting_id) and not public.is_me(b.player_id) then raise exception 'Not your bet'; end if;
  select status into v_status from public.races where id = b.race_id;
  if v_status not in ('upcoming','open') then raise exception 'Too late, they are already racing'; end if;
  update public.players set bank = bank + b.stake where id = b.player_id;
  insert into public.ledger (meeting_id, player_id, race_id, amount, reason)
       values (b.meeting_id, b.player_id, b.race_id, b.stake, 'refund');
  delete from public.bets where id = b.id;
end $$;

-- Pay out a finished race: every bet plus owners' bonuses, in one go.
create or replace function public.settle_race(p_race uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  r public.races; o int[]; b public.bets; s record;
  ret numeric; n int; d int; k int; f numeric; m int; v_ret int; total int := 0;
begin
  select * into r from public.races where id = p_race for update;
  if not found then raise exception 'Race not found'; end if;
  if not public.is_host(r.meeting_id) then raise exception 'Only the bookie can settle races'; end if;
  if r.status = 'settled' then return jsonb_build_object('already', true); end if;
  if r.result is null or r.result -> 'order' is null then raise exception 'This race has no result yet'; end if;

  select array_agg(x::int order by i) into o
    from jsonb_array_elements_text(r.result -> 'order') with ordinality as t(x, i);

  for b in select * from public.bets where race_id = r.id for update loop
    ret := 0;
    if b.type in ('win','ew') then n := (b.odds ->> 'n')::int; d := (b.odds ->> 'd')::int; end if;
    if b.type = 'win' and o[1] = b.sel[1] then ret := b.stake * (1 + n::numeric / d); end if;
    if b.type = 'ew' then
      if o[1] = b.sel[1] then ret := ret + b.stake / 2.0 * (1 + n::numeric / d); end if;
      k := (b.place_terms ->> 'k')::int; f := (b.place_terms ->> 'f')::numeric;
      if b.sel[1] = any (o[1:k]) then ret := ret + b.stake / 2.0 * (1 + n::numeric / d * f); end if;
    end if;
    if b.type = 'fc' and o[1] = b.sel[1] and o[2] = b.sel[2] then
      ret := b.stake * ((b.odds ->> 'fc')::int + 1);
    end if;
    v_ret := round(ret);
    update public.bets set ret = v_ret where id = b.id;
    if v_ret > 0 then
      update public.players set bank = bank + v_ret where id = b.player_id;
      insert into public.ledger (meeting_id, player_id, race_id, amount, reason)
           values (r.meeting_id, b.player_id, r.id, v_ret, 'payout');
    end if;
    total := total + b.stake - v_ret;
  end loop;

  if (select owners_on from public.meetings where id = r.meeting_id) then
    m := case when r.is_gn then 2 else 1 end;
    for k in 1 .. least(3, coalesce(array_length(o, 1), 0)) loop
      for s in select player_id from public.syndicates
                where meeting_id = r.meeting_id and reindeer_no = o[k] loop
        update public.players set bank = bank + (case when k = 1 then 100 else 40 end) * m where id = s.player_id;
        insert into public.ledger (meeting_id, player_id, race_id, amount, reason)
             values (r.meeting_id, s.player_id, r.id, (case when k = 1 then 100 else 40 end) * m, 'owner_bonus');
      end loop;
    end loop;
  end if;

  update public.meetings set bookie = bookie + total where id = r.meeting_id;
  update public.races set status = 'settled', settled_at = now() where id = r.id;
  return jsonb_build_object('bookie', total);
end $$;

-- Bailouts and manual +/- from the bookie.
create or replace function public.adjust_bank(p_player uuid, p_amount int, p_reason text default 'adjust') returns int
language plpgsql security definer set search_path = public as $$
declare p public.players; v_new int;
begin
  select * into p from public.players where id = p_player for update;
  if not found then raise exception 'Player not found'; end if;
  if not public.is_host(p.meeting_id) then raise exception 'Only the bookie can do that'; end if;
  if p_reason not in ('bailout','adjust') then raise exception 'Unknown reason'; end if;
  v_new := greatest(0, p.bank + p_amount);
  update public.players
     set bank = v_new, bailouts = bailouts + (case when p_reason = 'bailout' then 1 else 0 end)
   where id = p.id;
  insert into public.ledger (meeting_id, player_id, amount, reason) values (p.meeting_id, p.id, v_new - p.bank, p_reason);
  return v_new;
end $$;

-- Let someone choose a new PIN (also frees the name from their old phone).
create or replace function public.reset_pin(p_player uuid) returns void
language plpgsql security definer set search_path = public as $$
declare v_m uuid;
begin
  select meeting_id into v_m from public.players where id = p_player;
  if not public.is_host(v_m) then raise exception 'Only the bookie can do that'; end if;
  delete from public.player_pins where player_id = p_player;
  update public.players set joined = false, auth_user_id = null where id = p_player;
end $$;

-- Wipe races, bets and money but keep players, PINs and syndicates.
create or replace function public.reset_meeting(p_meeting uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_host(p_meeting) then raise exception 'Only the bookie can do that'; end if;
  delete from public.races  where meeting_id = p_meeting;   -- cascades to bets and secrets
  delete from public.ledger where meeting_id = p_meeting;
  update public.players p set bank = m.start_bank, bailouts = 0
    from public.meetings m where m.id = p_meeting and p.meeting_id = m.id;
  update public.meetings set bookie = 0 where id = p_meeting;
end $$;

revoke execute on function public.claim_player(uuid, text), public.place_bet(uuid, uuid, text, int[], int),
  public.undo_bet(uuid), public.settle_race(uuid), public.adjust_bank(uuid, int, text),
  public.reset_pin(uuid), public.reset_meeting(uuid) from public, anon;
grant execute on function public.claim_player(uuid, text), public.place_bet(uuid, uuid, text, int[], int),
  public.undo_bet(uuid), public.settle_race(uuid), public.adjust_bank(uuid, int, text),
  public.reset_pin(uuid), public.reset_meeting(uuid) to authenticated;

-- ---------- live updates ----------

do $$
declare t text;
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    foreach t in array array['meetings','players','syndicates','races','bets'] loop
      begin
        execute format('alter publication supabase_realtime add table public.%I', t);
      exception when duplicate_object then null;
      end;
    end loop;
  end if;
end $$;
