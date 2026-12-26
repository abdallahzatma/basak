-- أرقام رسائل SMS صار المسؤول هو اللي بيضيفها. بيتطبق مرة بعد update-8.

create table if not exists basak.sms_numbers (
  id uuid primary key default gen_random_uuid(),
  driver_id uuid not null references basak.staff on delete cascade,
  name text not null default '',
  phone text not null check (phone ~ '^05[69][0-9]{7}$'),
  station_id uuid references basak.stations on delete set null,
  created_at timestamptz not null default now(),
  unique (driver_id, phone)
);
alter table basak.sms_numbers enable row level security;

-- اللي سجّلوا حالهم قبل: بينتقلوا للقائمة مرة وحدة، والمسؤول بيشيل اللي ما بدو.
insert into basak.sms_numbers (driver_id, phone, station_id, created_at)
  select s.driver_id, s.phone, st.id, s.created_at
    from basak.sms_subs s left join basak.stations st on st.id = s.station_id
   where s.phone ~ '^05[69][0-9]{7}$' and not exists (select 1 from basak.sms_numbers)
  on conflict do nothing;

create or replace function public.admin_sms_list(p_token uuid) returns jsonb
language plpgsql security definer set search_path = basak, pg_temp as $$
begin
  perform auth(p_token, 'admin');
  return (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'driver_id', driver_id, 'name', name,
            'phone', phone, 'station_id', station_id) order by created_at, id), '[]') from sms_numbers);
end $$;

create or replace function public.admin_sms_add(p_token uuid, p_driver_id uuid, p_name text, p_phone text, p_station_id uuid)
returns jsonb language plpgsql security definer set search_path = basak, pg_temp as $$
declare v_line uuid;
begin
  perform auth(p_token, 'admin');
  if p_phone is null or p_phone !~ '^05[69][0-9]{7}$' then
    return jsonb_build_object('error', 'bad_phone');
  end if;
  select line_id into v_line from staff where id = p_driver_id and role = 'driver';
  if not found or length(coalesce(p_name, '')) > 40
     or not exists (select 1 from stations where id = p_station_id and line_id = v_line) then
    return jsonb_build_object('error', 'bad_input');
  end if;
  if exists (select 1 from sms_numbers where driver_id = p_driver_id and phone = p_phone) then
    return jsonb_build_object('error', 'sms_dup');
  end if;
  -- حد للرسائل اللي بتنبعت من شريحة السواق.
  if (select count(*) from sms_numbers where driver_id = p_driver_id) >= 60 then
    return jsonb_build_object('error', 'sms_full');
  end if;
  insert into sms_numbers (driver_id, name, phone, station_id)
  values (p_driver_id, trim(coalesce(p_name, '')), p_phone, p_station_id);
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.admin_sms_remove(p_token uuid, p_id uuid) returns void
language plpgsql security definer set search_path = basak, pg_temp as $$
begin
  perform auth(p_token, 'admin');
  delete from sms_numbers where id = p_id;
end $$;

create or replace function public.driver_sms_list(p_token uuid) returns jsonb
language plpgsql security definer set search_path = basak, pg_temp as $$
declare d staff := auth(p_token, 'driver');
begin
  return (select coalesce(jsonb_agg(jsonb_build_object('name', name, 'phone', phone, 'station_id', station_id)
            order by created_at, id), '[]') from sms_numbers where driver_id = d.id);
end $$;

-- النسخ القديمة من التطبيق: الموظف ما عاد يسجّل رقمه لحاله.
create or replace function public.rider_sms_set(p_token uuid, p_phone text, p_station_id uuid) returns jsonb
language sql security definer set search_path = basak, pg_temp as $$
  select jsonb_build_object('error', 'sms_admin')
$$;

grant execute on function public.admin_sms_list(uuid), public.admin_sms_add(uuid, uuid, text, text, uuid),
  public.admin_sms_remove(uuid, uuid) to anon, authenticated;

-- دوام الصبح (للشغل) ودوام المسا (رجعة من الشغل).
alter table basak.stations add column if not exists back_arrive_min int check (back_arrive_min between 0 and 1439);
alter table basak.stations add column if not exists back_depart_min int check (back_depart_min between 0 and 1439);
alter table basak.lines add column if not exists report_back_min int check (report_back_min between 0 and 1439);
alter table basak.trips add column if not exists dir text not null default 'go' check (dir in ('go', 'back'));

create or replace function basak.stations_json(p_line uuid) returns jsonb
language sql stable set search_path = basak, pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'lat', lat, 'lng', lng,
                                               'arrive', arrive_min, 'depart', depart_min,
                                               'back_arrive', back_arrive_min, 'back_depart', back_depart_min) order by ord), '[]')
    from stations where line_id = p_line
$$;

-- الوقت المعتاد بين المحطات لاتجاه معين: بالرجعة المحطات بالعكس.
create or replace function basak.typical_dir_json(p_line uuid, p_dir text) returns jsonb
language sql stable set search_path = basak, pg_temp as $$
  with s as (select id, row_number() over (order by case when p_dir = 'back' then -ord else ord end) as n
               from stations where line_id = p_line),
  recent as (select t.id from trips t join staff st on st.id = t.driver_id
              where st.line_id = p_line and t.dir = p_dir order by t.started_at desc limit 10),
  d as (select a.n, extract(epoch from eb.at - ea.at) as sec
          from s a join s b on b.n = a.n + 1
          join events ea on ea.station_id = a.id and ea.trip_id in (select id from recent)
          join events eb on eb.station_id = b.id and eb.trip_id = ea.trip_id)
  select coalesce(jsonb_agg(
           (select round(percentile_cont(0.5) within group (order by sec))::int
              from d where d.n = s.n and d.sec between 10 and 7200)
           order by s.n), '[]')
    from s where s.n < (select count(*) from s)
$$;

create or replace function public.admin_set_station_back_times(p_token uuid, p_station_id uuid, p_arrive int, p_depart int)
returns void language plpgsql security definer set search_path = basak, pg_temp as $$
declare v_line uuid;
begin
  perform auth(p_token, 'admin');
  update stations set back_arrive_min = p_arrive, back_depart_min = p_depart where id = p_station_id
  returning line_id into v_line;
  if not found then raise exception 'bad_input'; end if;
  update lines set version = version + 1 where id = v_line;
end $$;

create or replace function public.admin_set_line_report_back(p_token uuid, p_line_id uuid, p_report int)
returns void language plpgsql security definer set search_path = basak, pg_temp as $$
begin
  perform auth(p_token, 'admin');
  update lines set report_back_min = p_report where id = p_line_id;
  if not found then raise exception 'bad_input'; end if;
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
    'report_back_min', (select report_back_min from lines where id = d.line_id),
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
    'lines', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'report_min', report_min, 'report_back_min', report_back_min, 'stations', stations_json(id))
                                        order by created_at), '[]') from lines),
    'drivers', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', s.id, 'name', s.name, 'phone', s.phone, 'line_id', s.line_id, 'line_name', l.name,
        'employee_code', s.employee_code,
        'present_at', present_today(s.id),
        'on_road', coalesce(t.ended_at is null and coalesce(t.pos_at, t.started_at) > now() - interval '6 hours', false),
        'last_start', t.started_at, 'last_dir', t.dir, 'last_station_id', e.station_id, 'last_at', e.at
      ) order by s.name), '[]')
      from staff s join lines l on l.id = s.line_id
      left join lateral (select * from trips where driver_id = s.id order by started_at desc limit 1) t on true
      left join lateral (select station_id, at from events where trip_id = t.id order by at desc limit 1) e on true
     where s.role = 'driver'));
end $$;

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
  insert into trips (id, driver_id, started_at, dir)
  values (v_trip, d.id, v_started, case when p_batch ->> 'dir' = 'back' then 'back' else 'go' end)
  on conflict (id) do nothing;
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
      'dir', t.dir, 'started_at', t.started_at, 'ended_at', t.ended_at, 'lat', t.lat, 'lng', t.lng, 'pos_at', t.pos_at,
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
    'typical', typical_dir_json(l.id, 'go'),
    'typical_back', typical_dir_json(l.id, 'back'),
    'broken_at', broken,
    -- حالة رسائل هالموظف: السواق مفعّلها؟ ورقمه لسا بقائمته؟
    'sms_on', d.sms_on,
    'sms_listed', exists (select 1 from sms_subs where rider_token = p_token),
    'contact_phone', case when broken is not null then (select value from settings where key = 'contact_phone') end,
    'broken_text', case when broken is not null then sms_text('sms_broken') end);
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
        'driver', s.name, 'line', l.name, 'dir', t.dir, 'started_at', t.started_at, 'ended_at', t.ended_at,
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
       where driver_id = d.id and fcm_token is not null
         and (coalesce(alert, 'start') = 'start' or (t.dir = 'back' and alert = 'leave'));
      if tokens is not null then
        result := result || jsonb_build_object('title', case when t.dir = 'back' then 'باص الرجعة طلع' else 'الباص طلع' end,
          'body', (select name from lines where id = d.line_id), 'tokens', tokens);
      end if;
      -- محطته قريبة من أول الخط: «قبلي بمحطة أو محطتين» هي لحظة الانطلاق.
      with line as (select id, row_number() over (order by case when t.dir = 'back' then -ord else ord end) as n from stations where line_id = d.line_id)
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
    with line as (select id, name, row_number() over (order by case when t.dir = 'back' then -ord else ord end) as n from stations where line_id = d.line_id)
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
  if t.dir = 'go' and (d.broken_at is null or d.broken_at < t.started_at)
     and exists (select 1 from riders where driver_id = d.id and alert = 'leave' and fcm_token is not null) then
    typ := typical_dir_json(d.line_id, 'go');
    select array_agg(arrive_min order by ord) into arrives from stations where line_id = d.line_id;
    with line as (select id, row_number() over (order by case when t.dir = 'back' then -ord else ord end) as n from stations where line_id = d.line_id)
    select line.n, e.at into n_last, base from events e join line on line.id = e.station_id
     where e.trip_id = t.id order by line.n desc limit 1;
    if n_last is null then n_last := 0; base := t.started_at; end if;
    for r in
      with line as (select id, row_number() over (order by case when t.dir = 'back' then -ord else ord end) as n from stations where line_id = d.line_id)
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

grant execute on function public.admin_set_station_back_times(uuid, uuid, int, int),
  public.admin_set_line_report_back(uuid, uuid, int) to anon, authenticated;
