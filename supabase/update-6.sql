-- نصوص أوضح، وإشعار عطل الباص، وزر «الباص تصلّح». النص اللي كتبه المسؤول بضل زي ما هو.

-- ---------- الباص تصلّح ----------
alter table basak.breakdowns
  add column if not exists fixed_at timestamptz,
  add column if not exists pushed_at timestamptz,
  add column if not exists fix_pushed_at timestamptz;

create or replace function public.driver_breakdown_clear(p_token uuid) returns void
language plpgsql security definer set search_path = basak, pg_temp as $$
declare d staff := auth(p_token, 'driver');
begin
  update staff set broken_at = null where id = d.id;
  -- السجل بضل بالتقارير، مع وقت التصليح.
  update breakdowns set fixed_at = now() where driver_id = d.id and fixed_at is null
     and day >= (now() at time zone 'Asia/Hebron')::date - 1;
end $$;

grant execute on function public.driver_breakdown_clear(uuid) to anon;

create or replace function public.push_claim(p_token uuid) returns jsonb
language plpgsql security definer set search_path = basak, pg_temp as $$
declare
  d staff := auth(p_token, 'driver');
  t trips;
  s record;
  result jsonb := '[]';
  tokens jsonb;
  everyone jsonb;
  on_road boolean;
begin
  select jsonb_agg(fcm_token) into everyone from riders where driver_id = d.id and fcm_token is not null;
  select * into t from trips where driver_id = d.id and ended_at is null order by started_at desc limit 1;
  on_road := found and t.started_at > now() - interval '12 hours';

  -- الباص خربان: مرة وحدة لكل موظفين السواق.
  if d.broken_at > now() - interval '3 hours' then
    update breakdowns set pushed_at = now() where driver_id = d.id and fixed_at is null and pushed_at is null
       and day >= (now() at time zone 'Asia/Hebron')::date - 1;
    if found and everyone is not null then
      result := result || jsonb_build_object('title', 'الباص خربان',
        'body', regexp_replace(sms_text('sms_broken'), '^باصك: ', ''), 'tokens', everyone);
    end if;
  end if;

  -- تصلّح: بس للي وصلهم خبر العطل. إذا الرحلة بدأت، إشعار «الباص طلع» بكفي.
  update breakdowns set fix_pushed_at = now() where driver_id = d.id and fixed_at > now() - interval '1 hour'
     and pushed_at is not null and fix_pushed_at is null;
  if found and not on_road and everyone is not null then
    result := result || jsonb_build_object('title', 'الباص تصلّح',
      'body', 'في مواصلات اليوم. تابع وين الباص من التطبيق.', 'tokens', everyone);
  end if;

  if t.id is null then return result; end if;

  if t.started_at > now() - interval '10 minutes' then
    insert into pushed (trip_id, kind) values (t.id, 'start') on conflict do nothing;
    if found and everyone is not null then
      result := result || jsonb_build_object('title', 'الباص طلع',
        'body', (select name from lines where id = d.line_id), 'tokens', everyone);
    end if;
  end if;

  -- وصل محطة: إشعار للي محطتهم اللي بعدها. الأحداث القديمة (وصلت متأخرة) ما بتنبعت.
  for s in
    with line as (select id, name, row_number() over (order by ord) as n from stations where line_id = d.line_id)
    select a.id, a.name, b.id as next_id from events e
      join line a on a.id = e.station_id
      join line b on b.n = a.n + 1
     where e.trip_id = t.id and e.at > now() - interval '5 minutes'
       and not (a.n = 1 and e.at < t.started_at + interval '3 minutes')
     order by e.at
  loop
    insert into pushed (trip_id, kind) values (t.id, 'at:' || s.id) on conflict do nothing;
    if found then
      select jsonb_agg(fcm_token) into tokens from riders
       where driver_id = d.id and push_station = s.next_id and fcm_token is not null;
      if tokens is not null then
        result := result || jsonb_build_object('title', 'الباص قرّب، جهّز حالك',
          'body', 'وصل ' || s.name || '، ومحطتك بعدها', 'tokens', tokens);
      end if;
    end if;
  end loop;
  return result;
end $$;

create or replace function public.driver_breakdown(p_token uuid, p_ago_ms bigint) returns void
language plpgsql security definer set search_path = basak, pg_temp as $$
declare d staff := auth(p_token, 'driver');
begin
  update staff set broken_at = now() - greatest(coalesce(p_ago_ms, 0), 0) * interval '1 millisecond'
   where id = d.id
   returning broken_at into d.broken_at;
  insert into breakdowns (driver_id, day, at)
  values (d.id, (d.broken_at at time zone 'Asia/Hebron')::date, d.broken_at)
  -- خرب كمان مرة بعد ما تصلّح: بينبعت إشعار من جديد.
  on conflict (driver_id, day) do update set
    pushed_at = case when breakdowns.fixed_at is null then breakdowns.pushed_at end,
    fix_pushed_at = case when breakdowns.fixed_at is null then breakdowns.fix_pushed_at end,
    fixed_at = null;
end $$;

create or replace function public.admin_report(p_token uuid, p_from date, p_to date) returns jsonb
language plpgsql security definer set search_path = basak, pg_temp as $$
declare
  v_from timestamptz := p_from::timestamp at time zone 'Asia/Hebron';
  v_to timestamptz := (p_to + 1)::timestamp at time zone 'Asia/Hebron';
begin
  perform auth(p_token, 'admin');
  if p_to - p_from > 62 then raise exception 'bad_input'; end if;
  return jsonb_build_object(
    'trips', (select coalesce(jsonb_agg(jsonb_build_object(
        'driver', s.name, 'line', l.name, 'started_at', t.started_at, 'ended_at', t.ended_at,
        'stops', (select coalesce(jsonb_agg(jsonb_build_object(
                     'name', coalesce(e.station_name, st.name, ''), 'at', e.at) order by e.at), '[]')
                    from events e left join stations st on st.id = e.station_id where e.trip_id = t.id)
      ) order by t.started_at), '[]')
      from trips t join staff s on s.id = t.driver_id join lines l on l.id = s.line_id
     where t.started_at >= v_from and t.started_at < v_to),
    'breakdowns', (select coalesce(jsonb_agg(jsonb_build_object('driver', s.name, 'at', b.at, 'fixed_at', b.fixed_at)
                                              order by b.at), '[]')
      from breakdowns b join staff s on s.id = b.driver_id where b.day between p_from and p_to));
end $$;

create or replace function basak.sms_text(p_key text) returns text
language sql stable set search_path = basak, pg_temp as $$
  select coalesce((select value from settings where key = p_key),
                  case p_key when 'sms_start' then 'باصك: الباص طلع، جهّز حالك.'
                             else 'باصك: ما في مواصلات اليوم، الباص خربان.' end)
$$;
