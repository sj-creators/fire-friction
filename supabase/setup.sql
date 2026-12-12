-- =====================================================================
-- 火おこしチャレンジ：世界ランキング用の設定（Supabase）
-- Supabase の管理画面 → SQL Editor → New query に全文を貼り付けて Run。
-- 何度実行しても同じ結果になるように書いてあります。
--
-- 仕組み
--  - 記録は scores テーブルに保存する。
--  - ブラウザ（anon キー）からテーブルを直接読み書きすることはできない。
--  - 登録は submit_score()、表示は get_leaderboard() の2つの関数だけを通す。
--  - submit_score() の中で、名前の長さ・ありえない速さ・連続送信をはじく。
-- =====================================================================

create table if not exists public.scores (
  id          bigint generated always as identity primary key,
  name        text        not null check (char_length(name) between 1 and 16),
  time_ms     integer     not null check (time_ms between 10000 and 3600000),
  difficulty  text        not null check (difficulty in ('normal','hard')),
  mode        text        not null check (mode in ('mic','touch')),
  burns       smallint    not null default 0 check (burns between 0 and 2),
  setbacks    smallint    not null default 0 check (setbacks between 0 and 200),
  lang        text,
  client_id   uuid        not null,
  created_at  timestamptz not null default now()
);

create index if not exists scores_board_idx  on public.scores (difficulty, mode, time_ms);
create index if not exists scores_client_idx on public.scores (client_id, created_at desc);

-- 行レベルセキュリティを有効にし、ポリシーは作らない（= 直接アクセスはすべて拒否）
alter table public.scores enable row level security;
revoke all on table public.scores from anon, authenticated;

-- ---------------------------------------------------------------------
-- 記録の登録。戻り値はその記録の順位（プレイヤーごとのベストで比較）。
-- 最短タイムの下限（ms）は、ゲームの判定値で出せる理論上の最速より少し短くしてある。
-- index.html の NORMAL / HARD の数値を変えたら、ここの下限も見直すこと。
-- ---------------------------------------------------------------------
create or replace function public.submit_score(
  p_name text, p_time_ms integer, p_difficulty text, p_mode text,
  p_burns integer, p_setbacks integer, p_lang text, p_client uuid
) returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_name text := btrim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g'));
  v_min  integer := case when p_difficulty = 'hard' then 18000 else 14000 end;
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
  -- 同じ端末から1分間に3件まで
  if (select count(*) from scores
      where client_id = p_client and created_at > now() - interval '1 minute') >= 3 then
    raise exception 'too many submissions';
  end if;

  insert into scores (name, time_ms, difficulty, mode, burns, setbacks, lang, client_id)
  values (v_name, p_time_ms, p_difficulty, p_mode,
          least(greatest(coalesce(p_burns, 0), 0), 2),
          least(greatest(coalesce(p_setbacks, 0), 0), 200),
          left(p_lang, 10), p_client);

  return (
    select count(*) + 1 from (
      select client_id, min(time_ms) as best
      from scores
      where difficulty = p_difficulty and mode = p_mode and client_id <> p_client
      group by client_id
    ) b
    where b.best < p_time_ms
  );
end;
$$;

-- ---------------------------------------------------------------------
-- ランキング表示（プレイヤーごとのベスト記録、上位 p_limit 件、最大100件）
-- is_me は、渡した端末ID（p_client）の記録かどうか。端末IDそのものは返さない。
-- ---------------------------------------------------------------------
create or replace function public.get_leaderboard(
  p_difficulty text, p_mode text, p_client uuid default null, p_limit integer default 50
) returns table (rank bigint, name text, time_ms integer, burns smallint, created_at timestamptz, is_me boolean)
language sql
stable
security definer
set search_path = public
as $$
  with best as (
    select distinct on (s.client_id) s.client_id, s.name, s.time_ms, s.burns, s.created_at
    from scores s
    where s.difficulty = p_difficulty and s.mode = p_mode
    order by s.client_id, s.time_ms asc, s.created_at asc
  )
  select row_number() over (order by b.time_ms, b.created_at) as rank,
         b.name, b.time_ms, b.burns, b.created_at,
         coalesce(b.client_id = p_client, false) as is_me
  from best b
  order by b.time_ms, b.created_at
  limit least(greatest(coalesce(p_limit, 50), 1), 100);
$$;

revoke all on function public.submit_score(text, integer, text, text, integer, integer, text, uuid) from public;
revoke all on function public.get_leaderboard(text, text, uuid, integer) from public;
grant execute on function public.submit_score(text, integer, text, text, integer, integer, text, uuid) to anon, authenticated;
grant execute on function public.get_leaderboard(text, text, uuid, integer) to anon, authenticated;

-- ---------------------------------------------------------------------
-- 運用メモ
--  不適切な名前や不正な記録を消す：  delete from public.scores where id = 123;
--  ある名前の記録を探す：            select * from public.scores where name ilike '%名前%' order by created_at desc;
-- ---------------------------------------------------------------------
