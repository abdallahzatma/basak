-- التصميم الجديد: وقت المغادرة الفعلي، حضور السواق، اختيار إشعار الموظف
-- (ومنه «اطلع من البيت»)، ورقم تواصل اختياري وقت العطل.
-- كل الإضافات ما بتكسر النسخة القديمة من التطبيق.

alter table basak.events add column if not exists left_at timestamptz;
alter table basak.riders add column if not exists alert text check (alert in ('leave', 'start', 'two', 'one'));
alter table basak.riders add column if not exists walk_min int check (walk_min between 0 and 60);

create table if not exists basak.attendance (
  staff_id uuid not null references basak.staff on delete cascade,
  at timestamptz not null,
  day date not null,
  primary key (staff_id, at)
);
alter table basak.attendance enable row level security;

-- حضور السواق اليوم (بتوقيت فلسطين)، أو null.
create or replace function basak.present_today(p_staff uuid) returns timestamptz
language sql stable set search_path = basak, pg_temp as $$
  select max(at) from attendance where staff_id = p_staff and day = (now() at time zone 'Asia/Hebron')::date
$$;

create or replace function public.driver_present(p_token uuid, p_ago_ms bigint) returns void
language plpgsql security definer set search_path = basak, pg_temp as $$
declare
  d staff := auth(p_token, 'driver');
  v_at timestamptz := now() - least(greatest(coalesce(p_ago_ms, 0), 0), 86400000) * interval '1 millisecond';
begin
  -- كبستين ورا بعض، أو إعادة إرسال: بتنحسب مرة.
  if not exists (select 1 from attendance where staff_id = d.id and at > v_at - interval '4 hours' and at < v_at + interval '4 hours') then
    insert into attendance (staff_id, at, day) values (d.id, v_at, (v_at at time zone 'Asia/Hebron')::date);
  end if;
  delete from attendance where staff_id = d.id and at < now() - interval '400 days';
end $$;

create or replace function public.rider_alert_set(p_token uuid, p_alert text, p_walk int) returns void
language plpgsql security definer set search_path = basak, pg_temp as $$
begin
  if p_alert not in ('leave', 'start', 'two', 'one') or p_walk is null or p_walk not between 0 and 60 then
    raise exception 'bad_input';
  end if;
  update riders set alert = p_alert, walk_min = p_walk where token = p_token;
  if not found then raise exception 'unauthorized'; end if;
end $$;

-- رقم التواصل اللي بيشوفه الموظفين وقت العطل. فاضي = بدون.
create or replace function public.admin_set_contact(p_token uuid, p_phone text) returns void
language plpgsql security definer set search_path = basak, pg_temp as $$
begin
  perform auth(p_token, 'admin');
  if coalesce(p_phone, '') = '' then
    delete from settings where key = 'contact_phone';
  elsif p_phone ~ '^\+?[0-9]{8,14}$' then
    insert into settings (key, value) values ('contact_phone', p_phone)
    on conflict (key) do update set value = excluded.value;
  else
    raise exception 'bad_phone';
  end if;
end $$;

create or replace function public.driver_home(p_token uuid) returns jsonb
language plpgsql security definer set search_path = basak, pg_temp as $$
declare d staff := auth(p_token, 'driver');
begin
  return jsonb_build_object(
    'driver_name', d.name, 'employee_code', d.employee_code,
    'line_name', (select name from lines where id = d.line_id),
    'stations', stations_json(d.line_id),
    'report_min', (select report_min from lines where id = d.line_id),
    'present_at', present_today(d.id),
    'sms_start', sms_text('sms_start'), 'sms_broken', sms_text('sms_broken'));
end $$;

create or replace function public.admin_overview(p_token uuid) returns jsonb
language plpgsql security definer set search_path = basak, pg_temp as $$
begin
  perform auth(p_token, 'admin');
  return jsonb_build_object(
    'sms_start', sms_text('sms_start'), 'sms_broken', sms_text('sms_broken'),
    'contact_phone', (select value from settings where key = 'contact_phone'),
    'lines', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'report_min', report_min, 'stations', stations_json(id))
                                        order by created_at), '[]') from lines),
    'drivers', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', s.id, 'name', s.name, 'phone', s.phone, 'line_id', s.line_id, 'line_name', l.name,
        'employee_code', s.employee_code,
        'present_at', present_today(s.id),
        'on_road', coalesce(t.ended_at is null and coalesce(t.pos_at, t.started_at) > now() - interval '6 hours', false),
        'last_start', t.started_at, 'last_station_id', e.station_id, 'last_at', e.at
      ) order by s.name), '[]')
      from staff s join lines l on l.id = s.line_id
      left join lateral (select * from trips where driver_id = s.id order by started_at desc limit 1) t on true
      left join lateral (select station_id, at from events where trip_id = t.id order by at desc limit 1) e on true
     where s.role = 'driver'));
end $$;

create or replace function public.rider_snapshot(p_token uuid, p_known_version int default null) returns jsonb
language plpgsql security definer set search_path = basak, pg_temp as $$
declare d staff; l lines; t trips; trip jsonb; broken timestamptz;
begin
  select st.* into d from riders r join staff st on st.id = r.driver_id where r.token = p_token;
  if not found then raise exception 'unauthorized'; end if;
  select * into l from lines where id = d.line_id;
  select * into t from trips where driver_id = d.id order by started_at desc limit 1;
  if found then
    trip := jsonb_build_object(
      'started_at', t.started_at, 'ended_at', t.ended_at, 'lat', t.lat, 'lng', t.lng, 'pos_at', t.pos_at,
      'gps_off', t.gps_off,
      'events', (select coalesce(jsonb_agg(jsonb_build_object('station_id', station_id, 'at', at, 'left_at', left_at) order by at), '[]')
                   from events where trip_id = t.id));
  end if;
  -- العطل لليوم نفسه بس، وبينتهي إذا بدأت رحلة بعده.
  if (d.broken_at at time zone 'Asia/Hebron')::date = (now() at time zone 'Asia/Hebron')::date
     and (t.started_at is null or t.started_at <= d.broken_at) then
    broken := d.broken_at;
  end if;
  return jsonb_build_object(
    'now', now(), 'line_name', l.name, 'version', l.version,
    'stations', case when p_known_version is distinct from l.version then stations_json(l.id) end,
    'trip', trip,
    'typical', typical_json(l.id),
    'broken_at', broken,
    -- حالة رسائل هالموظف: السواق مفعّلها؟ ورقمه لسا بقائمته؟
    'sms_on', d.sms_on,
    'sms_listed', exists (select 1 from sms_subs where rider_token = p_token),
    'contact_phone', case when broken is not null then (select value from settings where key = 'contact_phone') end,
    'broken_text', case when broken is not null then sms_text('sms_broken') end);
end $$;

-- دفعة وحدة من موبايل السواق. إذا انبعتت مرتين بتنحسب مرة.
create or replace function public.driver_sync(p_token uuid, p_batch jsonb) returns void
language plpgsql security definer set search_path = basak, pg_temp as $$
declare
  d staff := auth(p_token, 'driver');
  v_trip uuid := (p_batch ->> 'trip_id')::uuid;
  v_started timestamptz := now() - (p_batch ->> 'started_ago_ms')::bigint * interval '1 millisecond';
  v_ended timestamptz := now() - (p_batch ->> 'ended_ago_ms')::bigint * interval '1 millisecond';
  e jsonb;
  p jsonb := p_batch -> 'position';
  v_pos_at timestamptz;
begin
  insert into trips (id, driver_id, started_at) values (v_trip, d.id, v_started) on conflict (id) do nothing;
  if found then
    update trips set ended_at = v_started where driver_id = d.id and id <> v_trip
       and ended_at is null and started_at < v_started;
  end if;
  if not exists (select 1 from trips where id = v_trip and driver_id = d.id) then
    raise exception 'unauthorized';
  end if;
  update trips set ended_at = coalesce(ended_at, v_ended),
                   gps_off = coalesce((p_batch ->> 'gps_off')::boolean, false)
   where id = v_trip;
  for e in select * from jsonb_array_elements(coalesce(p_batch -> 'events', '[]')) loop
    insert into events (id, trip_id, station_id, at, station_name)
    values ((e ->> 'id')::uuid, v_trip, (e ->> 'station_id')::uuid,
            now() - (e ->> 'ago_ms')::bigint * interval '1 millisecond',
            (select name from stations where id = (e ->> 'station_id')::uuid))
    on conflict do nothing;
  end loop;
  -- متى غادر الباص المحطة.
  for e in select * from jsonb_array_elements(coalesce(p_batch -> 'departures', '[]')) loop
    update events set left_at = greatest(at, now() - (e ->> 'ago_ms')::bigint * interval '1 millisecond')
     where trip_id = v_trip and station_id = (e ->> 'station_id')::uuid and left_at is null;
  end loop;
  if jsonb_typeof(p) = 'object' then
    v_pos_at := now() - (p ->> 'ago_ms')::bigint * interval '1 millisecond';
    update trips set lat = (p ->> 'lat')::float8, lng = (p ->> 'lng')::float8, pos_at = v_pos_at
     where id = v_trip and (pos_at is null or v_pos_at > pos_at);
  end if;
  -- السجل بضل 13 شهر للتقارير.
  delete from trips where driver_id = d.id and started_at < now() - interval '400 days';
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
        'present_at', (select max(a.at) from attendance a where a.staff_id = s.id
                        and a.day = (t.started_at at time zone 'Asia/Hebron')::date
                        and a.at <= t.started_at + interval '30 minutes'),
        'stops', (select coalesce(jsonb_agg(jsonb_build_object(
                     'name', coalesce(e.station_name, st.name, ''), 'at', e.at, 'left_at', e.left_at) order by e.at), '[]')
                    from events e left join stations st on st.id = e.station_id where e.trip_id = t.id)
      ) order by t.started_at), '[]')
      from trips t join staff s on s.id = t.driver_id join lines l on l.id = s.line_id
     where t.started_at >= v_from and t.started_at < v_to),
    'breakdowns', (select coalesce(jsonb_agg(jsonb_build_object('driver', s.name, 'at', b.at, 'fixed_at', b.fixed_at)
                                              order by b.at), '[]')
      from breakdowns b join staff s on s.id = b.driver_id where b.day between p_from and p_to));
end $$;

create or replace function public.push_claim(p_token uuid) returns jsonb
language plpgsql security definer set search_path = basak, pg_temp as $$
declare
  d staff := auth(p_token, 'driver');
  t trips;
  s record;
  r record;
  result jsonb := '[]';
  tokens jsonb;
  everyone jsonb;
  on_road boolean;
  typ jsonb;
  arrives int[];
  n_last int;
  base timestamptz;
  eta timestamptz;
  next_leg int;
  leg int;
  leave timestamptz;
  late int;
  m int;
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

  -- إذا السواق بلّغ عطل بعد ما طلع، ما بنبعت «الباص طلع» متأخر.
  if t.started_at > now() - interval '10 minutes' and (d.broken_at is null or d.broken_at < t.started_at) then
    insert into pushed (trip_id, kind) values (t.id, 'start') on conflict do nothing;
    if found then
      -- اللي ما اختار، أو اختار «لما يطلع».
      select jsonb_agg(fcm_token) into tokens from riders
       where driver_id = d.id and fcm_token is not null and coalesce(alert, 'start') = 'start';
      if tokens is not null then
        result := result || jsonb_build_object('title', 'الباص طلع',
          'body', (select name from lines where id = d.line_id), 'tokens', tokens);
      end if;
      -- محطته قريبة من أول الخط: «قبلي بمحطة أو محطتين» هي لحظة الانطلاق.
      with line as (select id, row_number() over (order by ord) as n from stations where line_id = d.line_id)
      select jsonb_agg(ri.fcm_token) into tokens from riders ri join line on line.id = ri.push_station
       where ri.driver_id = d.id and ri.fcm_token is not null
         and ((ri.alert = 'one' and line.n <= 2) or (ri.alert = 'two' and line.n <= 3));
      if tokens is not null then
        result := result || jsonb_build_object('title', 'الباص طلع، جهّز حالك',
          'body', 'محطتك قريبة من أول الخط', 'tokens', tokens);
      end if;
    end if;
  end if;

  -- وصل محطة: إشعار للي محطتهم بعدها بمحطة أو محطتين. الأحداث القديمة (وصلت متأخرة) ما بتنبعت.
  for s in
    with line as (select id, name, row_number() over (order by ord) as n from stations where line_id = d.line_id)
    select a.id, a.name, a.n, b.id as next_id, c.id as after_id from events e
      join line a on a.id = e.station_id
      join line b on b.n = a.n + 1
      left join line c on c.n = a.n + 2
     where e.trip_id = t.id and e.at > now() - interval '5 minutes'
       and not (a.n = 1 and e.at < t.started_at + interval '3 minutes')
     order by e.at
  loop
    insert into pushed (trip_id, kind) values (t.id, 'at:' || s.id) on conflict do nothing;
    if found then
      select jsonb_agg(fcm_token) into tokens from riders
       where driver_id = d.id and push_station = s.next_id and fcm_token is not null
         and (alert is null or alert = 'one');
      if tokens is not null then
        result := result || jsonb_build_object('title', 'الباص قرّب، جهّز حالك',
          'body', 'وصل ' || s.name || '، ومحطتك بعدها', 'tokens', tokens);
      end if;
      if s.n >= 2 and s.after_id is not null then
        select jsonb_agg(fcm_token) into tokens from riders
         where driver_id = d.id and push_station = s.after_id and fcm_token is not null and alert = 'two';
        if tokens is not null then
          result := result || jsonb_build_object('title', 'الباص قرّب، جهّز حالك',
            'body', 'وصل ' || s.name || '، ومحطتك بعد محطتين', 'tokens', tokens);
        end if;
      end if;
    end if;
  end loop;

  -- «اطلع من البيت»: بننادى عند كل محطة، فبنبعت لما المحطة الجاية تكون متأخرة على الطلعة.
  if (d.broken_at is null or d.broken_at < t.started_at)
     and exists (select 1 from riders where driver_id = d.id and alert = 'leave' and fcm_token is not null) then
    typ := typical_json(d.line_id);
    select array_agg(arrive_min order by ord) into arrives from stations where line_id = d.line_id;
    with line as (select id, row_number() over (order by ord) as n from stations where line_id = d.line_id)
    select line.n, e.at into n_last, base from events e join line on line.id = e.station_id
     where e.trip_id = t.id order by line.n desc limit 1;
    if n_last is null then n_last := 0; base := t.started_at; end if;
    for r in
      with line as (select id, row_number() over (order by ord) as n from stations where line_id = d.line_id)
      select ri.token, ri.fcm_token, coalesce(ri.walk_min, 5) as walk, line.n from riders ri
        join line on line.id = ri.push_station
       where ri.driver_id = d.id and ri.alert = 'leave' and ri.fcm_token is not null and line.n > n_last
    loop
      eta := base;
      next_leg := null;
      for m in greatest(n_last, 1) .. r.n - 1 loop
        leg := coalesce((typ ->> (m - 1))::int, case when arrives[m + 1] > arrives[m] then (arrives[m + 1] - arrives[m]) * 60 end);
        if next_leg is null then next_leg := leg; end if;
        eta := eta + leg * interval '1 second';
      end loop;
      -- محطتك هي أول الخط: ما في مقاطع.
      leave := eta - r.walk * interval '1 minute';
      if (eta is not null and leave <= now() + (coalesce(next_leg, 180) + 60) * interval '1 second')
         or (eta is null and n_last >= r.n - 1) then
        insert into pushed (trip_id, kind) values (t.id, 'leave:' || r.token) on conflict do nothing;
        if found then
          late := null;
          if eta is not null and arrives[r.n] is not null then
            late := extract(hour from eta at time zone 'Asia/Hebron')::int * 60
                    + extract(minute from eta at time zone 'Asia/Hebron')::int - arrives[r.n];
          end if;
          result := result || jsonb_build_object(
            'title', case when eta is null or leave <= now() + interval '1 minute' then 'اطلع من البيت هلأ'
                          else 'اطلع من البيت الساعة ' || to_char(leave at time zone 'Asia/Hebron', 'FMHH12:MI') end,
            'body', case when eta is null then 'الباص قرّب من محطتك'
                         when late between 2 and 120 then 'الباص متأخر شوي، بيوصل محطتك حوالي ' || to_char(eta at time zone 'Asia/Hebron', 'FMHH12:MI')
                         else 'الباص بيوصل محطتك حوالي ' || to_char(eta at time zone 'Asia/Hebron', 'FMHH12:MI') end,
            'tokens', jsonb_build_array(r.fcm_token));
        end if;
      end if;
    end loop;
  end if;
  return result;
end $$;

grant execute on function
  public.driver_present(uuid, bigint), public.rider_alert_set(uuid, text, int), public.admin_set_contact(uuid, text)
to anon;
