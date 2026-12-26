-- «الباص خربان»، ونصوص الرسائل اللي بعدلها المسؤول، وسجل الرحلات والتقارير.

alter table basak.staff add column if not exists broken_at timestamptz;

create table if not exists basak.settings (key text primary key, value text not null);
alter table basak.settings enable row level security;

-- النص اللي كتبه المسؤول، أو الافتراضي. لازم يطابقوا اللي بـ lib/core/sms_text.dart.
create or replace function basak.sms_text(p_key text) returns text
language sql stable set search_path = basak, pg_temp as $$
  select coalesce((select value from settings where key = p_key),
                  case p_key when 'sms_start' then 'باصك: انطلق الباص.'
                             else 'باصك: ما في مواصلات اليوم، عطل بالباص.' end)
$$;

-- سجل أيام العطل، للتقارير.
create table if not exists basak.breakdowns (
  driver_id uuid not null references basak.staff on delete cascade,
  day date not null,
  at timestamptz not null,
  primary key (driver_id, day)
);
alter table basak.breakdowns enable row level security;

-- اسم المحطة وقت الوصول، عشان التقرير ما يتأثر إذا المسؤول حذفها بعدين.
alter table basak.events add column if not exists station_name text;

create or replace function public.admin_set_sms(p_token uuid, p_start text, p_broken text) returns void
language plpgsql security definer set search_path = basak, pg_temp as $$
begin
  perform auth(p_token, 'admin');
  if length(p_start) > 200 or length(p_broken) > 200 then raise exception 'bad_input'; end if;
  -- فاضي يعني رجّع الافتراضي.
  delete from settings where key in ('sms_start', 'sms_broken');
  insert into settings (key, value)
    select k, trim(v) from (values ('sms_start', p_start), ('sms_broken', p_broken)) x(k, v)
     where coalesce(trim(v), '') <> '';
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
  on conflict (driver_id, day) do nothing;
end $$;

create or replace function public.driver_home(p_token uuid) returns jsonb
language plpgsql security definer set search_path = basak, pg_temp as $$
declare d staff := auth(p_token, 'driver');
begin
  return jsonb_build_object(
    'driver_name', d.name, 'employee_code', d.employee_code,
    'line_name', (select name from lines where id = d.line_id),
    'stations', stations_json(d.line_id),
    'sms_start', sms_text('sms_start'), 'sms_broken', sms_text('sms_broken'));
end $$;

create or replace function public.admin_overview(p_token uuid) returns jsonb
language plpgsql security definer set search_path = basak, pg_temp as $$
begin
  perform auth(p_token, 'admin');
  return jsonb_build_object(
    'sms_start', sms_text('sms_start'), 'sms_broken', sms_text('sms_broken'),
    'lines', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'stations', stations_json(id))
                                        order by created_at), '[]') from lines),
    'drivers', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', s.id, 'name', s.name, 'phone', s.phone, 'line_id', s.line_id, 'line_name', l.name,
        'employee_code', s.employee_code,
        'on_road', coalesce((select t.ended_at is null and coalesce(t.pos_at, t.started_at) > now() - interval '6 hours'
                               from trips t where t.driver_id = s.id order by t.started_at desc limit 1), false)
      ) order by s.name), '[]') from staff s join lines l on l.id = s.line_id where s.role = 'driver'));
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
      'events', (select coalesce(jsonb_agg(jsonb_build_object('station_id', station_id, 'at', at) order by at), '[]')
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
  if jsonb_typeof(p) = 'object' then
    v_pos_at := now() - (p ->> 'ago_ms')::bigint * interval '1 millisecond';
    update trips set lat = (p ->> 'lat')::float8, lng = (p ->> 'lng')::float8, pos_at = v_pos_at
     where id = v_trip and (pos_at is null or v_pos_at > pos_at);
  end if;
  -- السجل بضل 13 شهر للتقارير.
  delete from trips where driver_id = d.id and started_at < now() - interval '400 days';
end $$;

-- رحلات فترة (بتوقيت فلسطين) مع وقت وصول كل محطة، وأيام العطل.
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
    'breakdowns', (select coalesce(jsonb_agg(jsonb_build_object('driver', s.name, 'at', b.at) order by b.at), '[]')
      from breakdowns b join staff s on s.id = b.driver_id where b.day between p_from and p_to));
end $$;

grant execute on function
  public.driver_breakdown(uuid, bigint), public.admin_set_sms(uuid, text, text),
  public.admin_report(uuid, date, date)
to anon;
