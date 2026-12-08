-- Arena (Sezon 1) sunucu nesneleri — 8 Aralık 2026 dökümü (Supabase fekpijcowutfvqlgrdpg)

create table public.wallet_awards (
  user_id uuid not null references auth.users(id) on delete cascade,
  activity_id text not null,
  kind text not null,
  km numeric(9,3) not null check (km >= 0),
  weight numeric(3,2) not null,
  created_at timestamptz not null default now(),
  primary key (user_id, activity_id)
);

create table public.territory (
  cell bigint primary key,
  parent bigint not null,
  owner uuid not null references auth.users(id) on delete cascade,
  claimed_at timestamptz not null default now(),
  shield_until timestamptz not null
);
create index territory_parent_idx on public.territory (parent);
create index territory_owner_idx on public.territory (owner);

create table public.territory_spend (
  id bigserial primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  cell bigint not null,
  cost integer not null,
  victim uuid,
  created_at timestamptz not null default now()
);
create index territory_spend_user_idx on public.territory_spend (user_id);

alter table public.wallet_awards enable row level security;
alter table public.territory enable row level security;
alter table public.territory_spend enable row level security;
-- Politika yok: tablolara yalnızca SECURITY DEFINER fonksiyonlar ve service role erişir.

create or replace function public.my_wallet()
 returns table(earned integer, spent integer, balance integer, cells integer, km numeric)
 language sql stable security definer set search_path to ''
as $function$
  with e as (select 5 + coalesce(floor(sum(a.km * a.weight)), 0)::int v, coalesce(sum(a.km), 0) k from public.wallet_awards a where a.user_id = auth.uid()),
       s as (select coalesce(sum(t.cost), 0)::int v from public.territory_spend t where t.user_id = auth.uid())
  select e.v, s.v, e.v - s.v, (select count(*)::int from public.territory t where t.owner = auth.uid()), e.k from e, s;
$function$;

create or replace function public.territory_board()
 returns table(user_id uuid, name text, color text, cells integer, me boolean)
 language sql stable security definer set search_path to ''
as $function$
  select t.owner, coalesce(p.display_name, ''),
    coalesce(p.color, '#9CA3AF'), count(*)::int, t.owner = auth.uid()
  from public.territory t left join public.profiles p on p.id = t.owner
  where not public.is_blocked(auth.uid(), t.owner)
  group by t.owner, p.display_name, p.color
  order by count(*) desc limit 50;
$function$;

create or replace function public.territory_cells(parents text[])
 returns table(cell text, owner uuid, name text, color text, shield_until timestamptz, mine boolean)
 language sql stable security definer set search_path to ''
as $function$
  select t.cell::text, t.owner, coalesce(p.display_name, ''),
    coalesce(p.color, '#9CA3AF'), t.shield_until, t.owner = auth.uid()
  from public.territory t left join public.profiles p on p.id = t.owner
  where t.parent = any (select x::bigint from unnest(parents[1:120]) x)
    and not public.is_blocked(auth.uid(), t.owner)
  limit 6000;
$function$;

create or replace function public.territory_claim_internal(p_uid uuid, p_cell text, p_parent text, p_neighbors text[])
 returns json
 language plpgsql security definer set search_path to ''
as $function$
declare
  c bigint := p_cell::bigint; earned int; spent int; bal int; ex public.territory%rowtype; had boolean; mine int; cost int;
begin
  perform pg_advisory_xact_lock(hashtext(p_uid::text));
  select 5 + coalesce(floor(sum(km * weight)), 0)::int into earned from public.wallet_awards where user_id = p_uid;
  select coalesce(sum(t.cost), 0)::int into spent from public.territory_spend t where t.user_id = p_uid;
  bal := earned - spent;
  select * into ex from public.territory where cell = c for update;
  had := found;
  if had and ex.owner = p_uid then return json_build_object('error', 'own'); end if;
  if had and ex.shield_until > now() then return json_build_object('error', 'shield', 'until', ex.shield_until); end if;
  if had and public.is_blocked(p_uid, ex.owner) then return json_build_object('error', 'blocked'); end if;
  cost := case when had then 3 else 1 end;
  if bal < cost then return json_build_object('error', 'coins', 'balance', bal, 'cost', cost); end if;
  select count(*) into mine from public.territory where owner = p_uid;
  if mine > 0 and not exists (select 1 from public.territory where owner = p_uid and cell = any (select x::bigint from unnest(p_neighbors) x)) then
    return json_build_object('error', 'adjacent');
  end if;
  insert into public.territory(cell, parent, owner, claimed_at, shield_until)
    values (c, p_parent::bigint, p_uid, now(), now() + interval '24 hours')
    on conflict (cell) do update set owner = excluded.owner, parent = excluded.parent, claimed_at = now(), shield_until = excluded.shield_until;
  insert into public.territory_spend(user_id, cell, cost, victim) values (p_uid, c, cost, case when had then ex.owner end);
  if had then insert into public.events(actor, target, kind, n, cell) values (p_uid, ex.owner, 'took', 1, c); end if;
  return json_build_object('ok', true, 'balance', bal - cost, 'cost', cost, 'shield_until', now() + interval '24 hours', 'took', had);
end $function$;

create or replace function public.wallet_award_internal(p_uid uuid, p_activity text, p_kind text, p_km numeric, p_weight numeric)
 returns json
 language plpgsql security definer set search_path to ''
as $function$
declare today numeric; km numeric := p_km;
begin
  perform pg_advisory_xact_lock(hashtext(p_uid::text));
  if exists (select 1 from public.wallet_awards where user_id = p_uid and activity_id = p_activity) then
    return json_build_object('ok', true, 'dup', true);
  end if;
  select coalesce(sum(a.km * a.weight), 0) into today from public.wallet_awards a where a.user_id = p_uid and a.created_at > now() - interval '24 hours';
  if today + km * p_weight > 80 then km := greatest(0, (80 - today) / p_weight); end if;
  insert into public.wallet_awards(user_id, activity_id, kind, km, weight) values (p_uid, p_activity, p_kind, round(km, 3), p_weight);
  return json_build_object('ok', true, 'km', round(km, 3), 'capped', km < p_km);
end $function$;

-- *_internal fonksiyonlar yalnızca service role ile çağrılmalı:
revoke execute on function public.territory_claim_internal(uuid, text, text, text[]) from public, anon, authenticated;
revoke execute on function public.wallet_award_internal(uuid, text, text, numeric, numeric) from public, anon, authenticated;

-- Uygulamadaki anahtar
-- insert into public.app_config(key, value) values ('explore_enabled', 'true') on conflict (key) do update set value = excluded.value;
