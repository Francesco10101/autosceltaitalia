-- AutoScelta Aste: schema iniziale Supabase
-- Eseguire nel SQL Editor di un progetto Supabase vuoto.
-- Nessuna chiave segreta deve essere inserita in questo file.

create extension if not exists pgcrypto;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  account_type text not null check (account_type in ('private','business')),
  first_name text,
  last_name text,
  phone text,
  company_name text,
  vat_number text,
  pec text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint profile_required_fields check (
    (account_type = 'private' and nullif(trim(first_name),'') is not null and nullif(trim(last_name),'') is not null)
    or
    (account_type = 'business' and nullif(trim(company_name),'') is not null and nullif(trim(vat_number),'') is not null)
  )
);

create table if not exists public.auctions (
  id uuid primary key default gen_random_uuid(),
  seller_id uuid references auth.users(id),
  title text not null,
  vehicle_data jsonb not null default '{}'::jsonb,
  report_url text,
  starting_price numeric(12,2) not null check (starting_price > 0),
  current_price numeric(12,2) not null check (current_price >= 0),
  min_increment numeric(12,2) not null default 100 check (min_increment > 0),
  reserve_price numeric(12,2),
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  status text not null default 'draft'
    check (status in ('draft','scheduled','active','closed','reserve_not_met')),
  winner_id uuid references auth.users(id),
  winning_price numeric(12,2),
  bids_count integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint auction_dates check (ends_at > starts_at)
);

create table if not exists public.bids (
  id bigint generated always as identity primary key,
  auction_id uuid not null references public.auctions(id) on delete cascade,
  bidder_id uuid not null references auth.users(id),
  amount numeric(12,2) not null check (amount > 0),
  created_at timestamptz not null default now()
);

create index if not exists bids_auction_amount_idx
  on public.bids (auction_id, amount desc, created_at asc);
create index if not exists auctions_status_ends_idx
  on public.auctions (status, ends_at);

create table if not exists public.watchlist (
  user_id uuid not null references auth.users(id) on delete cascade,
  auction_id uuid not null references public.auctions(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, auction_id)
);

-- Crea il profilo al momento della registrazione Auth.
create or replace function public.create_profile_for_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  meta jsonb := new.raw_user_meta_data;
  kind text := coalesce(meta->>'account_type', 'private');
begin
  if kind not in ('private','business') then
    raise exception 'Tipo account non valido';
  end if;

  insert into public.profiles (
    id, account_type, first_name, last_name, phone,
    company_name, vat_number, pec
  ) values (
    new.id,
    kind,
    nullif(trim(meta->>'first_name'),''),
    nullif(trim(meta->>'last_name'),''),
    nullif(trim(meta->>'phone'),''),
    nullif(trim(meta->>'company_name'),''),
    nullif(trim(meta->>'vat_number'),''),
    nullif(trim(meta->>'pec'),'')
  );
  return new;
end;
$$;

drop trigger if exists on_auth_user_created_profile on auth.users;
create trigger on_auth_user_created_profile
after insert on auth.users
for each row execute procedure public.create_profile_for_new_user();

-- Protegge le puntate da offerte simultanee e rilanci non validi.
-- Tutte le offerte reali dovranno passare da questa funzione RPC.
create or replace function public.place_bid(p_auction_id uuid, p_amount numeric)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_auction public.auctions%rowtype;
begin
  if v_user is null then
    raise exception 'Devi accedere prima di fare un''offerta';
  end if;

  select * into v_auction
  from public.auctions
  where id = p_auction_id
  for update;

  if not found then
    raise exception 'Asta non trovata';
  end if;

  if v_auction.status <> 'active'
     or v_auction.starts_at > now()
     or v_auction.ends_at <= now() then
    raise exception 'Asta non attiva o già terminata';
  end if;

  if v_auction.seller_id = v_user then
    raise exception 'Non puoi offrire su un tuo veicolo';
  end if;

  if p_amount is null
     or p_amount < v_auction.current_price + v_auction.min_increment then
    raise exception 'Offerta inferiore al rilancio minimo richiesto';
  end if;

  insert into public.bids (auction_id, bidder_id, amount)
  values (p_auction_id, v_user, p_amount);

  update public.auctions
  set current_price = p_amount,
      bids_count = bids_count + 1,
      updated_at = now()
  where id = p_auction_id;

  return jsonb_build_object(
    'accepted', true,
    'auction_id', p_auction_id,
    'current_price', p_amount,
    'bids_count', v_auction.bids_count + 1
  );
end;
$$;

-- Attiva le aste programmate e chiude quelle scadute.
-- Il processo deve essere eseguito periodicamente da un job server-side/cron.
create or replace function public.process_auction_clock()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_started integer;
  v_closed integer;
begin
  update public.auctions
  set status = 'active', updated_at = now()
  where status = 'scheduled'
    and starts_at <= now()
    and ends_at > now();
  get diagnostics v_started = row_count;

  with expired as (
    select a.id,
      (select b.bidder_id from public.bids b
       where b.auction_id = a.id
       order by b.amount desc, b.created_at asc
       limit 1) as top_bidder,
      (select b.amount from public.bids b
       where b.auction_id = a.id
       order by b.amount desc, b.created_at asc
       limit 1) as top_amount,
      a.reserve_price
    from public.auctions a
    where a.status = 'active' and a.ends_at <= now()
    for update
  )
  update public.auctions a
  set status = case
        when e.top_bidder is null then 'closed'
        when e.reserve_price is not null and e.top_amount < e.reserve_price then 'reserve_not_met'
        else 'closed'
      end,
      winner_id = case
        when e.top_bidder is not null
         and (e.reserve_price is null or e.top_amount >= e.reserve_price)
        then e.top_bidder else null end,
      winning_price = case
        when e.top_bidder is not null
         and (e.reserve_price is null or e.top_amount >= e.reserve_price)
        then e.top_amount else null end,
      updated_at = now()
  from expired e
  where a.id = e.id;
  get diagnostics v_closed = row_count;

  return jsonb_build_object('activated',v_started,'closed',v_closed);
end;
$$;

alter table public.profiles enable row level security;
alter table public.auctions enable row level security;
alter table public.bids enable row level security;
alter table public.watchlist enable row level security;

grant select, update on public.profiles to authenticated;
grant select on public.auctions to anon, authenticated;
grant select on public.bids to authenticated;
grant select, insert, delete on public.watchlist to authenticated;

drop policy if exists "profile_select_own" on public.profiles;
create policy "profile_select_own" on public.profiles
  for select to authenticated using (id = (select auth.uid()));

drop policy if exists "profile_update_own" on public.profiles;
create policy "profile_update_own" on public.profiles
  for update to authenticated using (id = (select auth.uid()))
  with check (id = (select auth.uid()));

drop policy if exists "public_read_visible_auctions" on public.auctions;
create policy "public_read_visible_auctions" on public.auctions
  for select to anon, authenticated
  using (status in ('scheduled','active','closed','reserve_not_met'));

drop policy if exists "bidder_read_own_bids" on public.bids;
create policy "bidder_read_own_bids" on public.bids
  for select to authenticated using (bidder_id = (select auth.uid()));

drop policy if exists "watchlist_manage_own" on public.watchlist;
create policy "watchlist_manage_own" on public.watchlist
  for all to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

revoke all on public.bids from anon, authenticated;
grant select on public.bids to authenticated;
revoke all on function public.place_bid(uuid,numeric) from public, anon;
grant execute on function public.place_bid(uuid,numeric) to authenticated;
revoke all on function public.process_auction_clock() from public, anon, authenticated;
grant execute on function public.process_auction_clock() to service_role;

-- Non concedere mai la service_role key al browser.
-- Prima di accettare pagamenti/offerte vincolanti, completare verifica identità,
-- regole d'asta, autorizzazioni, privacy, gestione contestazioni e collaudo sicurezza.
