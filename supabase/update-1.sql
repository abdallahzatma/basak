-- تحديث لقاعدة بيانات انعملت من schema.sql القديم: وقت الوصول وحالة GPS. ما بيمسح إشي.
alter table basak.trips add column if not exists gps_off boolean not null default false;

-- الوقت المعتاد بالثواني بين كل محطة واللي بعدها (وسيط آخر 10 رحلات على الخط).
create or replace function basak.typical_json(p_line uuid) returns jsonb
language sql stable set search_path = basak, pg_temp as $$
  with s as (select id, row_number() over (order by ord) as n from stations where line_id = p_line),
  recent as (select t.id from trips t join staff st on st.id = t.driver_id
              where st.line_id = p_line order by t.started_at desc limit 10),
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

create or replace function public.rider_snapshot(p_token uuid, p_known_version int default null) returns jsonb
language plpgsql security definer set search_path = basak, pg_temp as $$
declare d staff; l lines; t trips; trip jsonb;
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
  return jsonb_build_object(
    'now', now(), 'line_name', l.name, 'version', l.version,
    'stations', case when p_known_version is distinct from l.version then stations_json(l.id) end,
    'trip', trip,
    'typical', typical_json(l.id));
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
    insert into events (id, trip_id, station_id, at)
    values ((e ->> 'id')::uuid, v_trip, (e ->> 'station_id')::uuid,
            now() - (e ->> 'ago_ms')::bigint * interval '1 millisecond')
    on conflict do nothing;
  end loop;
  if jsonb_typeof(p) = 'object' then
    v_pos_at := now() - (p ->> 'ago_ms')::bigint * interval '1 millisecond';
    update trips set lat = (p ->> 'lat')::float8, lng = (p ->> 'lng')::float8, pos_at = v_pos_at
     where id = v_trip and (pos_at is null or v_pos_at > pos_at);
  end if;
  -- بنحتفظ بأسبوعين رحلات بس.
  delete from trips where driver_id = d.id and started_at < now() - interval '14 days';
end $$;
