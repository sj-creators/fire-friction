-- =====================================================================
-- 追加設定 002：期間別（週間・月間・全期間）ランキングと過去の期間の閲覧、国・地域別ランキング、自分の順位、識別タグ（#1234）
-- setup.sql を実行したあとで、SQL Editor に全文を貼り付けて Run。何度実行しても大丈夫です。
--
-- 期間の区切りは世界共通（UTC）：
--   今週 = 月曜 0:00 UTC から（日本時間では月曜 9:00）
--   今月 = 1日 0:00 UTC から（日本時間では1日 9:00）
-- =====================================================================

alter table public.scores add column if not exists country text
  check (country is null or country ~ '^[A-Z]{2}$');

create index if not exists scores_period_idx on public.scores (difficulty, mode, created_at);
create index if not exists scores_country_idx on public.scores (difficulty, mode, country, created_at);

-- 識別タグ：端末IDから作る4桁の番号（同じ名前の人を見分けるため。「たろう #4821」のように表示）
-- ゲーム側も同じ計算（SHA-256 の先頭3バイト ÷ 10000 の余り）で自分のタグを表示する。
create or replace function public.ff_tag(p_id uuid) returns text
language sql
immutable
set search_path = public
as $$
  select lpad((((get_byte(d, 0) << 16) | (get_byte(d, 1) << 8) | get_byte(d, 2)) % 10000)::text, 4, '0')
  from (select sha256(convert_to(p_id::text, 'UTF8')) as d) x;
$$;

-- 期間の開始・終了（UTC）。p_offset だけ過去にずらす（0=今週/今月、1=先週/先月…）
drop function if exists public.ff_period_bounds(text);
create or replace function public.ff_period_bounds(p_period text, p_offset integer default 0,
  out starts_at timestamptz, out ends_at timestamptz)
language sql
stable
set search_path = public
as $$
  select
    case p_period
      when 'week'  then (date_trunc('week',  now() at time zone 'utc') - make_interval(weeks  => greatest(coalesce(p_offset, 0), 0))) at time zone 'utc'
      when 'month' then (date_trunc('month', now() at time zone 'utc') - make_interval(months => greatest(coalesce(p_offset, 0), 0))) at time zone 'utc'
      else '-infinity'::timestamptz end,
    case p_period
      when 'week'  then (date_trunc('week',  now() at time zone 'utc') - make_interval(weeks  => greatest(coalesce(p_offset, 0), 0)) + interval '1 week')  at time zone 'utc'
      when 'month' then (date_trunc('month', now() at time zone 'utc') - make_interval(months => greatest(coalesce(p_offset, 0), 0)) + interval '1 month') at time zone 'utc'
      else null end;
$$;


-- ---------------------------------------------------------------------
-- 記録の登録（国・地域つき）。戻り値は {"week":今週の順位, "month":今月の順位, "all":全期間の順位}
-- ---------------------------------------------------------------------
create or replace function public.submit_score(
  p_name text, p_time_ms integer, p_difficulty text, p_mode text,
  p_burns integer, p_setbacks integer, p_lang text, p_client uuid, p_country text
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_name text := btrim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g'));
  v_min  integer := case when p_difficulty = 'hard' then 18000 else 14000 end;
  v_country text := nullif(upper(btrim(coalesce(p_country, ''))), '');
  v_out jsonb := '{}'::jsonb;
  v_p text;
  v_start timestamptz;
begin
  if p_difficulty not in ('normal','hard') or p_mode not in ('mic','touch') then
    raise exception 'invalid category';
  end if;
  if char_length(v_name) < 1 or char_length(v_name) > 16 then
    raise exception 'invalid name';
  end if;
  if p_time_ms is null or p_time_ms < v_min or p_time_ms > 3600000 then
    raise exception 'invalid time';
  end if;
  if p_client is null then
    raise exception 'missing client';
  end if;
  if v_country is not null and v_country !~ '^[A-Z]{2}$' then
    v_country := null;
  end if;
  if (select count(*) from scores
      where client_id = p_client and created_at > now() - interval '1 minute') >= 3 then
    raise exception 'too many submissions';
  end if;

  insert into scores (name, time_ms, difficulty, mode, burns, setbacks, lang, client_id, country)
  values (v_name, p_time_ms, p_difficulty, p_mode,
          least(greatest(coalesce(p_burns, 0), 0), 2),
          least(greatest(coalesce(p_setbacks, 0), 0), 200),
          left(p_lang, 10), p_client, v_country);

  foreach v_p in array array['week','month','all'] loop
    select starts_at into v_start from ff_period_bounds(v_p, 0);
    v_out := v_out || jsonb_build_object(v_p, (
      select count(*) + 1 from (
        select client_id, min(time_ms) as best
        from scores
        where difficulty = p_difficulty and mode = p_mode and created_at >= v_start and client_id <> p_client
        group by client_id
      ) b
      where b.best <= p_time_ms   -- 同タイムは先に出した人が上（一覧の並びと同じ）
    ));
  end loop;
  return v_out;
end;
$$;

-- 古い形（国なし）で呼ばれたときのための互換用。全期間の順位だけを返す。
create or replace function public.submit_score(
  p_name text, p_time_ms integer, p_difficulty text, p_mode text,
  p_burns integer, p_setbacks integer, p_lang text, p_client uuid
) returns integer
language sql
security definer
set search_path = public
as $$
  select (public.submit_score(p_name, p_time_ms, p_difficulty, p_mode, p_burns, p_setbacks, p_lang, p_client, null) ->> 'all')::integer;
$$;

-- ---------------------------------------------------------------------
-- ランキング表示
--   上位 p_limit 人（最大100）、自分の順位と前後2人、参加人数、期間の終わり を1回で返す。
--   p_period : 'week' | 'month' | 'all'
--   p_country: null なら世界、'JP' などなら その国・地域だけ
-- ---------------------------------------------------------------------
drop function if exists public.get_board(text, text, text, text, uuid, integer);
create or replace function public.get_board(
  p_difficulty text, p_mode text, p_period text default 'week',
  p_country text default null, p_client uuid default null, p_limit integer default 50,
  p_offset integer default 0
) returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_start timestamptz;
  v_end   timestamptz;
  v_lim   integer := least(greatest(coalesce(p_limit, 50), 1), 100);
  v_cty   text := nullif(upper(btrim(coalesce(p_country, ''))), '');
  v_res   jsonb;
begin
  select starts_at, ends_at into v_start, v_end from ff_period_bounds(p_period, p_offset);

  with best as (
    select distinct on (s.client_id) s.client_id, s.name, s.time_ms, s.country, s.created_at
    from scores s
    where s.difficulty = p_difficulty and s.mode = p_mode
      and s.created_at >= v_start
      and (v_end is null or s.created_at < v_end)
      and (v_cty is null or s.country = v_cty)
    order by s.client_id, s.time_ms asc, s.created_at asc
  ), ranked as (
    select row_number() over (order by time_ms, created_at) as rk, * from best
  ), me as (
    select rk from ranked where client_id = p_client
  )
  select jsonb_build_object(
    'total',     (select count(*) from ranked),
    'my_rank',   (select rk from me),
    'starts_at', case when v_start = '-infinity'::timestamptz then null else v_start end,
    'ends_at',   v_end,
    'has_prev',  case when v_start = '-infinity'::timestamptz then false else exists (
                   select 1 from scores s where s.difficulty = p_difficulty and s.mode = p_mode
                     and s.created_at < v_start and (v_cty is null or s.country = v_cty)) end,
    'top', coalesce((select jsonb_agg(jsonb_build_object('rank', rk, 'name', name, 'tag', ff_tag(client_id), 'time_ms', time_ms, 'country', country, 'me', client_id = p_client) order by rk)
                     from ranked where rk <= v_lim), '[]'::jsonb),
    'around', coalesce((select jsonb_agg(jsonb_build_object('rank', r.rk, 'name', r.name, 'tag', ff_tag(r.client_id), 'time_ms', r.time_ms, 'country', r.country, 'me', r.client_id = p_client) order by r.rk)
                        from ranked r, me where me.rk > v_lim and r.rk between me.rk - 2 and me.rk + 2), '[]'::jsonb)
  ) into v_res;
  return v_res;
end;
$$;


revoke all on function public.ff_period_bounds(text, integer) from public;
revoke all on function public.ff_tag(uuid) from public;
revoke all on function public.submit_score(text, integer, text, text, integer, integer, text, uuid, text) from public;
revoke all on function public.submit_score(text, integer, text, text, integer, integer, text, uuid) from public;
revoke all on function public.get_board(text, text, text, text, uuid, integer, integer) from public;
grant execute on function public.submit_score(text, integer, text, text, integer, integer, text, uuid, text) to anon, authenticated;
grant execute on function public.submit_score(text, integer, text, text, integer, integer, text, uuid) to anon, authenticated;
grant execute on function public.get_board(text, text, text, text, uuid, integer, integer) to anon, authenticated;
