-- باصك: قاعدة البيانات وقواعد الوصول. بتنلصق كلها بـ SQL Editor في Supabase وبتنشغل مرة وحدة.
-- بعدها اعمل حساب المسؤول:  select basak.create_admin('05XXXXXXXX', '123456');
--
-- الفكرة: الجداول بمخطط basak اللي التطبيق ما بقدر يوصله مباشرة، والتطبيق
-- بس بنادي الدوال اللي تحت، وكل دالة بتتأكد مين اللي بنادي.

create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;
create schema if not exists basak;
revoke all on schema basak from public;

create or replace function basak.employee_code_length() returns int
  language sql immutable as 'select 6';  -- لازم تطابق kEmployeeCodeLength بالتطبيق

create table basak.lines (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  version int not null default 1,
  created_at timestamptz not null default now()
);
create table basak.stations (
  id uuid primary key default gen_random_uuid(),
  line_id uuid not null references basak.lines on delete cascade,
  name text not null,
  lat double precision not null check (lat between -90 and 90),
  lng double precision not null check (lng between -180 and 180),
  ord int not null
);
create table basak.staff (
  id uuid primary key default gen_random_uuid(),
  role text not null check (role in ('admin', 'driver')),
  name text not null,
  phone text not null unique,
  code_hash text not null,
  employee_code text unique,
  line_id uuid references basak.lines,
  check (role = 'admin' or (employee_code is not null and line_id is not null))
);
create table basak.sessions (
  token uuid primary key default gen_random_uuid(),
  staff_id uuid not null references basak.staff on delete cascade,
  expires_at timestamptz not null default now() + interval '90 days'
);
create table basak.riders (
  token uuid primary key default gen_random_uuid(),
  driver_id uuid not null references basak.staff on delete cascade,
  created_at timestamptz not null default now()
);
create table basak.trips (
  id uuid primary key,
  driver_id uuid not null references basak.staff on delete cascade,
  started_at timestamptz not null,
  ended_at timestamptz,
  lat double precision,
  lng double precision,
  pos_at timestamptz,
  gps_off boolean not null default false
);
create index on basak.trips (driver_id, started_at desc);
create table basak.events (
  id uuid primary key,
  trip_id uuid not null references basak.trips on delete cascade,
  station_id uuid not null,
  at timestamptz not null,
  unique (trip_id, station_id)
);
-- محاولات الدخول الغلط، عشان ما حدا يخمّن الأكواد.
create table basak.failures (
  kind text not null,
  key text not null,
  at timestamptz not null default now()
);
create index on basak.failures (kind, at);

alter table basak.lines enable row level security;
alter table basak.stations enable row level security;
alter table basak.staff enable row level security;
alter table basak.sessions enable row level security;
alter table basak.riders enable row level security;
alter table basak.trips enable row level security;
alter table basak.events enable row level security;
alter table basak.failures enable row level security;
-- بدون ولا policy: ما في قراءة ولا كتابة مباشرة لأي جدول.

create or replace function basak.create_admin(p_phone text, p_code text, p_name text default 'المسؤول')
returns void language plpgsql set search_path = basak, extensions, pg_temp as $$
begin
  if p_phone !~ '^[0-9]{9,15}$' or p_code !~ '^[0-9]{6}$' then
    raise exception 'phone = 9-15 digits, code = 6 digits';
  end if;
  insert into staff (role, name, phone, code_hash)
  values ('admin', p_name, p_phone, crypt(p_code, gen_salt('bf')))
  on conflict (phone) do update set code_hash = excluded.code_hash
    where staff.role = 'admin';
  delete from failures where kind like 'login%' and key = p_phone;
end $$;

create or replace function basak.client_ip() returns text language sql stable as $$
  select coalesce(split_part(nullif(current_setting('request.headers', true), '')::json ->> 'x-forwarded-for', ',', 1), 'unknown')
$$;

create or replace function basak.digits(n int) returns text
language sql volatile set search_path = basak, extensions, pg_temp as $$
  select string_agg((get_byte(gen_random_bytes(1), 0) % 10)::text, '') from generate_series(1, n)
$$;

create or replace function basak.auth(p_token uuid, p_role text) returns basak.staff
language plpgsql set search_path = basak, pg_temp as $$
declare s basak.staff;
begin
  select st.* into s from sessions se join staff st on st.id = se.staff_id
   where se.token = p_token and se.expires_at > now() and st.role = p_role;
  if not found then raise exception 'unauthorized'; end if;
  return s;
end $$;

create or replace function basak.stations_json(p_line uuid) returns jsonb
language sql stable set search_path = basak, pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'lat', lat, 'lng', lng) order by ord), '[]')
    from stations where line_id = p_line
$$;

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

-- ---------- الدوال اللي بناديها التطبيق ----------

create or replace function public.staff_login(p_phone text, p_code text) returns jsonb
language plpgsql security definer set search_path = basak, extensions, pg_temp as $$
declare s staff; t uuid; ip text := client_ip();
begin
  delete from failures where at < now() - interval '1 day';
  if (select count(*) from failures where kind = 'login' and key = p_phone and at > now() - interval '15 minutes') >= 5
     or (select count(*) from failures where kind = 'login_ip' and key = ip and at > now() - interval '15 minutes') >= 20 then
    return jsonb_build_object('error', 'too_many');
  end if;
  select * into s from staff where phone = p_phone;
  if not found or s.code_hash <> crypt(p_code, s.code_hash) then
    insert into failures (kind, key) values ('login', coalesce(p_phone, '')), ('login_ip', ip);
    return jsonb_build_object('error', 'bad_login');
  end if;
  delete from sessions where expires_at < now();
  insert into sessions (staff_id) values (s.id) returning token into t;
  return jsonb_build_object('token', t, 'role', s.role, 'name', s.name);
end $$;

create or replace function public.staff_logout(p_token uuid) returns void
language sql security definer set search_path = basak, pg_temp as $$
  delete from sessions where token = p_token
$$;

create or replace function public.rider_join(p_code text) returns jsonb
language plpgsql security definer set search_path = basak, pg_temp as $$
declare d staff; t uuid; ip text := client_ip();
begin
  if (select count(*) from failures where kind = 'join' and key = ip and at > now() - interval '15 minutes') >= 10
     or (select count(*) from failures where kind = 'join' and at > now() - interval '1 hour') >= 200 then
    return jsonb_build_object('error', 'too_many');
  end if;
  select * into d from staff where role = 'driver' and employee_code = p_code;
  if not found then
    insert into failures (kind, key) values ('join', ip);
    return jsonb_build_object('error', 'bad_code');
  end if;
  insert into riders (driver_id) values (d.id) returning token into t;
  return jsonb_build_object('token', t, 'driver_name', d.name,
                            'line_name', (select name from lines where id = d.line_id));
end $$;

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

create or replace function public.driver_home(p_token uuid) returns jsonb
language plpgsql security definer set search_path = basak, pg_temp as $$
declare d staff := auth(p_token, 'driver');
begin
  return jsonb_build_object(
    'driver_name', d.name, 'employee_code', d.employee_code,
    'line_name', (select name from lines where id = d.line_id),
    'stations', stations_json(d.line_id));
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

create or replace function public.admin_overview(p_token uuid) returns jsonb
language plpgsql security definer set search_path = basak, pg_temp as $$
begin
  perform auth(p_token, 'admin');
  return jsonb_build_object(
    'lines', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'stations', stations_json(id))
                                        order by created_at), '[]') from lines),
    'drivers', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', s.id, 'name', s.name, 'phone', s.phone, 'line_id', s.line_id, 'line_name', l.name,
        'employee_code', s.employee_code,
        'on_road', coalesce((select t.ended_at is null and coalesce(t.pos_at, t.started_at) > now() - interval '6 hours'
                               from trips t where t.driver_id = s.id order by t.started_at desc limit 1), false)
      ) order by s.name), '[]') from staff s join lines l on l.id = s.line_id where s.role = 'driver'));
end $$;

create or replace function public.admin_add_line(p_token uuid, p_name text) returns void
language plpgsql security definer set search_path = basak, pg_temp as $$
begin
  perform auth(p_token, 'admin');
  if coalesce(trim(p_name), '') = '' then raise exception 'bad_input'; end if;
  insert into lines (name) values (trim(p_name));
end $$;

create or replace function public.admin_add_driver(p_token uuid, p_name text, p_phone text, p_line_id uuid)
returns jsonb language plpgsql security definer set search_path = basak, extensions, pg_temp as $$
declare v_login text; v_employee text; v_id uuid;
begin
  perform auth(p_token, 'admin');
  if coalesce(trim(p_name), '') = '' or p_phone !~ '^[0-9]{9,15}$'
     or not exists (select 1 from lines where id = p_line_id) then
    raise exception 'bad_input';
  end if;
  if exists (select 1 from staff where phone = p_phone) then raise exception 'phone_taken'; end if;
  v_login := digits(6);
  loop
    v_employee := digits(employee_code_length());
    exit when not exists (select 1 from staff where employee_code = v_employee);
  end loop;
  insert into staff (role, name, phone, code_hash, employee_code, line_id)
  values ('driver', trim(p_name), p_phone, crypt(v_login, gen_salt('bf')), v_employee, p_line_id)
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'login_code', v_login, 'employee_code', v_employee);
end $$;

create or replace function public.admin_delete_driver(p_token uuid, p_driver_id uuid) returns void
language plpgsql security definer set search_path = basak, pg_temp as $$
begin
  perform auth(p_token, 'admin');
  delete from staff where id = p_driver_id and role = 'driver';
end $$;

create or replace function public.admin_add_station(p_token uuid, p_line_id uuid, p_name text, p_lat float8, p_lng float8)
returns void language plpgsql security definer set search_path = basak, pg_temp as $$
begin
  perform auth(p_token, 'admin');
  if coalesce(trim(p_name), '') = '' then raise exception 'bad_input'; end if;
  update lines set version = version + 1 where id = p_line_id;
  if not found then raise exception 'bad_input'; end if;
  insert into stations (line_id, name, lat, lng, ord)
  values (p_line_id, trim(p_name), p_lat, p_lng,
          (select coalesce(max(ord), 0) + 1 from stations where line_id = p_line_id));
end $$;

create or replace function public.admin_move_station(p_token uuid, p_station_id uuid, p_delta int) returns void
language plpgsql security definer set search_path = basak, pg_temp as $$
declare a stations; b stations;
begin
  perform auth(p_token, 'admin');
  select * into a from stations where id = p_station_id;
  if not found then return; end if;
  if p_delta < 0 then
    select * into b from stations where line_id = a.line_id and ord < a.ord order by ord desc limit 1;
  else
    select * into b from stations where line_id = a.line_id and ord > a.ord order by ord limit 1;
  end if;
  if not found then return; end if;
  update stations set ord = b.ord where id = a.id;
  update stations set ord = a.ord where id = b.id;
  update lines set version = version + 1 where id = a.line_id;
end $$;

create or replace function public.admin_delete_station(p_token uuid, p_station_id uuid) returns void
language plpgsql security definer set search_path = basak, pg_temp as $$
declare v_line uuid;
begin
  perform auth(p_token, 'admin');
  delete from stations where id = p_station_id returning line_id into v_line;
  if found then update lines set version = version + 1 where id = v_line; end if;
end $$;

-- التطبيق (anon) بقدر ينادي الدوال العامة بس.
grant execute on function
  public.staff_login(text, text), public.staff_logout(uuid),
  public.rider_join(text), public.rider_snapshot(uuid, int),
  public.driver_home(uuid), public.driver_sync(uuid, jsonb),
  public.admin_overview(uuid), public.admin_add_line(uuid, text),
  public.admin_add_driver(uuid, text, text, uuid), public.admin_delete_driver(uuid, uuid),
  public.admin_add_station(uuid, uuid, text, float8, float8),
  public.admin_move_station(uuid, uuid, int), public.admin_delete_station(uuid, uuid)
to anon;

-- ---------- رسائل SMS ----------

create table if not exists basak.sms_subs (
  rider_token uuid primary key references basak.riders on delete cascade,
  driver_id uuid not null references basak.staff on delete cascade,
  phone text not null check (phone ~ '^\+?[0-9]{9,15}$'),
  station_id uuid not null,
  created_at timestamptz not null default now(),
  unique (driver_id, phone)
);
alter table basak.sms_subs enable row level security;

create or replace function public.rider_sms_set(p_token uuid, p_phone text, p_station_id uuid) returns jsonb
language plpgsql security definer set search_path = basak, pg_temp as $$
declare d staff;
begin
  select st.* into d from riders r join staff st on st.id = r.driver_id where r.token = p_token;
  if not found then raise exception 'unauthorized'; end if;
  if p_phone is null or p_phone !~ '^\+?[0-9]{9,15}$' then
    return jsonb_build_object('error', 'bad_phone');
  end if;
  if not exists (select 1 from stations where id = p_station_id and line_id = d.line_id) then
    return jsonb_build_object('error', 'bad_input');
  end if;
  delete from sms_subs where rider_token = p_token or (driver_id = d.id and phone = p_phone);
  -- حد للرسائل اللي بتنبعت من شريحة السواق.
  if (select count(*) from sms_subs where driver_id = d.id) >= 60 then
    return jsonb_build_object('error', 'sms_full');
  end if;
  insert into sms_subs (rider_token, driver_id, phone, station_id) values (p_token, d.id, p_phone, p_station_id);
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.rider_sms_off(p_token uuid) returns void
language sql security definer set search_path = basak, pg_temp as $$
  delete from sms_subs where rider_token = p_token
$$;

create or replace function public.driver_sms_list(p_token uuid) returns jsonb
language plpgsql security definer set search_path = basak, pg_temp as $$
declare d staff := auth(p_token, 'driver');
begin
  return (select coalesce(jsonb_agg(jsonb_build_object('phone', phone, 'station_id', station_id) order by created_at), '[]')
            from sms_subs where driver_id = d.id);
end $$;

create or replace function public.driver_sms_remove(p_token uuid, p_phone text) returns void
language plpgsql security definer set search_path = basak, pg_temp as $$
declare d staff := auth(p_token, 'driver');
begin
  delete from sms_subs where driver_id = d.id and phone = p_phone;
end $$;

grant execute on function
  public.rider_sms_set(uuid, text, uuid), public.rider_sms_off(uuid),
  public.driver_sms_list(uuid), public.driver_sms_remove(uuid, text)
  to anon;

-- ---------- الإشعارات ----------

alter table basak.riders add column if not exists fcm_token text;
alter table basak.riders add column if not exists push_station uuid;

create table if not exists basak.pushed (
  trip_id uuid not null references basak.trips on delete cascade,
  kind text not null,
  at timestamptz not null default now(),
  primary key (trip_id, kind)
);
alter table basak.pushed enable row level security;

create or replace function public.rider_push_set(p_token uuid, p_fcm_token text, p_station_id uuid) returns void
language plpgsql security definer set search_path = basak, pg_temp as $$
declare d staff;
begin
  select st.* into d from riders r join staff st on st.id = r.driver_id where r.token = p_token;
  if not found then raise exception 'unauthorized'; end if;
  if length(p_fcm_token) not between 20 and 4096
     or not exists (select 1 from stations where id = p_station_id and line_id = d.line_id) then
    raise exception 'bad_input';
  end if;
  -- نفس الموبايل بتسجيل أقدم ما بياخد الإشعار مرتين.
  update riders set fcm_token = null where fcm_token = p_fcm_token and token <> p_token;
  update riders set fcm_token = p_fcm_token, push_station = p_station_id where token = p_token;
end $$;

-- بتناديها دالة notify بمفتاح السيرفر بس: بترجّع الإشعارات اللي لسا ما انبعتت
-- لرحلة السواق وبتعلّمها منبعتة.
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

-- توكن ما عاد صالح (انحذف التطبيق).
create or replace function public.push_forget(p_fcm_token text) returns void
language sql security definer set search_path = basak, pg_temp as $$
  update riders set fcm_token = null where fcm_token = p_fcm_token
$$;

revoke execute on function public.push_claim(uuid), public.push_forget(text) from public, anon, authenticated;
grant execute on function public.push_claim(uuid), public.push_forget(text) to service_role;
grant execute on function public.rider_push_set(uuid, text, uuid) to anon;

-- ---------- الباص خربان، نصوص الرسائل، والتقارير ----------

alter table basak.staff add column if not exists broken_at timestamptz;

create table if not exists basak.settings (key text primary key, value text not null);
alter table basak.settings enable row level security;

-- النص اللي كتبه المسؤول، أو الافتراضي. لازم يطابقوا اللي بـ lib/core/sms_text.dart.
create or replace function basak.sms_text(p_key text) returns text
language sql stable set search_path = basak, pg_temp as $$
  select coalesce((select value from settings where key = p_key),
                  case p_key when 'sms_start' then 'باصك: الباص طلع، جهّز حالك.'
                             else 'باصك: ما في مواصلات اليوم، الباص خربان.' end)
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
  -- خرب كمان مرة بعد ما تصلّح: بينبعت إشعار من جديد.
  on conflict (driver_id, day) do update set
    pushed_at = case when breakdowns.fixed_at is null then breakdowns.pushed_at end,
    fix_pushed_at = case when breakdowns.fixed_at is null then breakdowns.fix_pushed_at end,
    fixed_at = null;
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
    'breakdowns', (select coalesce(jsonb_agg(jsonb_build_object('driver', s.name, 'at', b.at, 'fixed_at', b.fixed_at)
                                              order by b.at), '[]')
      from breakdowns b join staff s on s.id = b.driver_id where b.day between p_from and p_to));
end $$;

grant execute on function
  public.driver_breakdown(uuid, bigint), public.admin_set_sms(uuid, text, text),
  public.admin_report(uuid, date, date)
to anon;

-- ---------- تعديل المحطة ----------
-- تعديل مكان المحطة واسمها من غير ما يتغير ترتيبها.
create or replace function public.admin_update_station(p_token uuid, p_station_id uuid, p_name text, p_lat float8, p_lng float8)
returns void language plpgsql security definer set search_path = basak, pg_temp as $$
declare v_line uuid;
begin
  perform auth(p_token, 'admin');
  if coalesce(trim(p_name), '') = '' then raise exception 'bad_input'; end if;
  update stations set name = trim(p_name), lat = p_lat, lng = p_lng where id = p_station_id
   returning line_id into v_line;
  if not found then raise exception 'bad_input'; end if;
  -- عشان موبايلات السواق والموظفين يجيبوا المحطات من جديد.
  update lines set version = version + 1 where id = v_line;
end $$;

grant execute on function public.admin_update_station(uuid, uuid, text, float8, float8) to anon;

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

-- ---------- تصليحات مراجعة التطبيق والرسائل، ومواعيد المحطات ودوام السواق.

alter table basak.staff add column if not exists sms_on boolean;
alter table basak.stations add column if not exists arrive_min int check (arrive_min between 0 and 1439);
alter table basak.stations add column if not exists depart_min int check (depart_min between 0 and 1439);
alter table basak.lines add column if not exists report_min int check (report_min between 0 and 1439);

-- الجلسة بتتجدد طول ما صاحبها بيستعمل التطبيق (90 يوم من آخر استعمال).
create or replace function basak.auth(p_token uuid, p_role text) returns basak.staff
language plpgsql set search_path = basak, pg_temp as $$
declare s basak.staff;
begin
  select st.* into s from sessions se join staff st on st.id = se.staff_id
   where se.token = p_token and se.expires_at > now() and st.role = p_role;
  if not found then raise exception 'unauthorized'; end if;
  update sessions set expires_at = now() + interval '90 days'
   where token = p_token and expires_at < now() + interval '60 days';
  return s;
end $$;

-- محاولات الكود الغلط: ما بتقفل التسجيل على كل الموظفين.
create or replace function public.rider_join(p_code text) returns jsonb
language plpgsql security definer set search_path = basak, pg_temp as $$
declare
  d staff;
  t uuid;
  h json := nullif(current_setting('request.headers', true), '')::json;
  -- عنوان Cloudflare ما بقدر الطالب يزوّره، بعكس x-forwarded-for.
  real_ip text := nullif(h ->> 'cf-connecting-ip', '');
  ip text := coalesce(real_ip, client_ip());
  everyone int;
  mine int;
begin
  select count(*), count(*) filter (where key = ip and at > now() - interval '15 minutes')
    into everyone, mine from failures where kind = 'join' and at > now() - interval '1 hour';
  -- لما يكثر التخمين بنوقف بس اللي غلط قبل، إذا منعرف عنوانه أكيد.
  if mine >= 10 or everyone >= 5000
     or (everyone >= 200 and (real_ip is null
          or exists (select 1 from failures where kind = 'join' and key = ip and at > now() - interval '1 hour'))) then
    return jsonb_build_object('error', 'too_many');
  end if;
  select * into d from staff where role = 'driver' and employee_code = p_code;
  if not found then
    insert into failures (kind, key) values ('join', ip);
    return jsonb_build_object('error', 'bad_code');
  end if;
  insert into riders (driver_id) values (d.id) returning token into t;
  return jsonb_build_object('token', t, 'driver_name', d.name,
                            'line_name', (select name from lines where id = d.line_id));
end $$;

-- رمز دخول جديد للسواق (إذا ضاع القديم). بيطلّعه من أي موبايل داخل عليه.
create or replace function public.admin_reset_code(p_token uuid, p_driver_id uuid) returns jsonb
language plpgsql security definer set search_path = basak, extensions, pg_temp as $$
declare v_login text := digits(6); v_phone text;
begin
  perform auth(p_token, 'admin');
  update staff set code_hash = crypt(v_login, gen_salt('bf')) where id = p_driver_id and role = 'driver'
   returning phone into v_phone;
  if not found then raise exception 'bad_input'; end if;
  delete from sessions where staff_id = p_driver_id;
  delete from failures where kind = 'login' and key = v_phone;
  return jsonb_build_object('login_code', v_login);
end $$;

-- السواق فعّل أو وقّف رسائل SMS، عشان الموظف يعرف.
create or replace function public.driver_sms_state(p_token uuid, p_on boolean) returns void
language plpgsql security definer set search_path = basak, pg_temp as $$
declare d staff := auth(p_token, 'driver');
begin
  update staff set sms_on = p_on where id = d.id;
end $$;

-- الرسائل بتنبعت من رصيد السواق: أرقام جوال وأوريدو بس (059 و056).
create or replace function public.rider_sms_set(p_token uuid, p_phone text, p_station_id uuid) returns jsonb
language plpgsql security definer set search_path = basak, pg_temp as $$
declare d staff;
begin
  select st.* into d from riders r join staff st on st.id = r.driver_id where r.token = p_token;
  if not found then raise exception 'unauthorized'; end if;
  if p_phone is null or p_phone !~ '^05[69][0-9]{7}$' then
    return jsonb_build_object('error', 'bad_phone');
  end if;
  if not exists (select 1 from stations where id = p_station_id and line_id = d.line_id) then
    return jsonb_build_object('error', 'bad_input');
  end if;
  delete from sms_subs where rider_token = p_token or (driver_id = d.id and phone = p_phone);
  -- حد للرسائل اللي بتنبعت من شريحة السواق.
  if (select count(*) from sms_subs where driver_id = d.id) >= 60 then
    return jsonb_build_object('error', 'sms_full');
  end if;
  insert into sms_subs (rider_token, driver_id, phone, station_id) values (p_token, d.id, p_phone, p_station_id);
  return jsonb_build_object('ok', true);
end $$;

-- الموظف ترك السواق: ما عاد يوصله إشعار.
create or replace function public.rider_push_off(p_token uuid) returns void
language sql security definer set search_path = basak, pg_temp as $$
  update riders set fcm_token = null where token = p_token
$$;

create or replace function basak.stations_json(p_line uuid) returns jsonb
language sql stable set search_path = basak, pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'lat', lat, 'lng', lng,
                                               'arrive', arrive_min, 'depart', depart_min) order by ord), '[]')
    from stations where line_id = p_line
$$;

create or replace function public.admin_set_station_times(p_token uuid, p_station_id uuid, p_arrive int, p_depart int)
returns void language plpgsql security definer set search_path = basak, pg_temp as $$
declare v_line uuid;
begin
  perform auth(p_token, 'admin');
  update stations set arrive_min = p_arrive, depart_min = p_depart where id = p_station_id
   returning line_id into v_line;
  if not found then raise exception 'bad_input'; end if;
  update lines set version = version + 1 where id = v_line;
end $$;

-- متى لازم يكون السواق موجود (دقايق من نص الليل).
create or replace function public.admin_set_line_report(p_token uuid, p_line_id uuid, p_report int) returns void
language plpgsql security definer set search_path = basak, pg_temp as $$
begin
  perform auth(p_token, 'admin');
  update lines set report_min = p_report where id = p_line_id;
  if not found then raise exception 'bad_input'; end if;
end $$;

create or replace function basak.sms_text(p_key text) returns text
language sql stable set search_path = basak, pg_temp as $$
  select coalesce((select value from settings where key = p_key),
                  case p_key when 'sms_start' then 'باصك: الباص طلع.'
                             else 'باصك: ما في مواصلات اليوم، الباص خربان.' end)
$$;

create or replace function public.driver_home(p_token uuid) returns jsonb
language plpgsql security definer set search_path = basak, pg_temp as $$
declare d staff := auth(p_token, 'driver');
begin
  return jsonb_build_object(
    'driver_name', d.name, 'employee_code', d.employee_code,
    'line_name', (select name from lines where id = d.line_id),
    'stations', stations_json(d.line_id),
    'report_min', (select report_min from lines where id = d.line_id),
    'sms_start', sms_text('sms_start'), 'sms_broken', sms_text('sms_broken'));
end $$;

create or replace function public.admin_overview(p_token uuid) returns jsonb
language plpgsql security definer set search_path = basak, pg_temp as $$
begin
  perform auth(p_token, 'admin');
  return jsonb_build_object(
    'sms_start', sms_text('sms_start'), 'sms_broken', sms_text('sms_broken'),
    'lines', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'report_min', report_min, 'stations', stations_json(id))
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
    -- حالة رسائل هالموظف: السواق مفعّلها؟ ورقمه لسا بقائمته؟
    'sms_on', d.sms_on,
    'sms_listed', exists (select 1 from sms_subs where rider_token = p_token),
    'broken_text', case when broken is not null then sms_text('sms_broken') end);
end $$;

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

  -- إذا السواق بلّغ عطل بعد ما طلع، ما بنبعت «الباص طلع» متأخر.
  if t.started_at > now() - interval '10 minutes' and (d.broken_at is null or d.broken_at < t.started_at) then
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

grant execute on function
  public.admin_reset_code(uuid, uuid), public.driver_sms_state(uuid, boolean), public.rider_push_off(uuid),
  public.admin_set_station_times(uuid, uuid, int, int), public.admin_set_line_report(uuid, uuid, int)
to anon;

-- دالة تجهيز أول مسؤول كانت مؤقتة.
drop function if exists public.setup_first_admin(text, text);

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

-- اليوم اللي ما بيمشي عادي: الرحلة ما بدأت، العطلة، سواق اليوم، وكود موظفين جديد.
-- بيتطبق مرة بعد update-9. بعده update-10-cron.sql لتنبيه المسؤول.

-- أيام دوام الخط (الإثنين 1 .. الأحد 7). الافتراضي السبت للخميس. ويوم عطلة طارئ.
alter table basak.lines add column if not exists work_days int[] not null default '{6,7,1,2,3,4}';
alter table basak.lines add column if not exists holiday_on date;
-- موبايل المسؤول للإشعارات.
alter table basak.staff add column if not exists fcm_token text;

-- سواق اليوم: sub_id بيسوق بدل driver_id بهاليوم.
create table if not exists basak.subs (
  day date not null,
  driver_id uuid not null references basak.staff on delete cascade,
  sub_id uuid not null references basak.staff on delete cascade,
  primary key (day, driver_id),
  unique (day, sub_id),
  check (driver_id <> sub_id)
);
alter table basak.subs enable row level security;
-- مين ساق الرحلة فعلياً. driver_id بيضل صاحب الخط.
alter table basak.trips add column if not exists by_id uuid references basak.staff on delete set null;

-- تنبيهات انبعتت (عطلة، ما بدأ)، عشان ما تتكرر.
create table if not exists basak.line_alerts (
  line_id uuid not null references basak.lines on delete cascade,
  day date not null,
  kind text not null,
  primary key (line_id, day, kind)
);
alter table basak.line_alerts enable row level security;

create or replace function basak.today() returns date
language sql stable as $$ select (now() at time zone 'Asia/Hebron')::date $$;

-- على مين بيشتغل هالسواق بهاليوم: حاله، أو اللي ساق بداله.
create or replace function basak.acting_id(p_staff uuid, p_day date) returns uuid
language sql stable set search_path = basak, pg_temp as $$
  select coalesce((select driver_id from subs where sub_id = p_staff and day = p_day), p_staff)
$$;

create or replace function basak.off_reason(p_line uuid) returns text
language sql stable set search_path = basak, pg_temp as $$
  select case when holiday_on = today() then 'holiday'
              when not (extract(isodow from today())::int = any(work_days)) then 'weekly' end
    from lines where id = p_line
$$;

-- صاحب الجلسة نفسه.
create or replace function basak.self(p_token uuid, p_role text) returns basak.staff
language plpgsql set search_path = basak, pg_temp as $$
declare s basak.staff;
begin
  select st.* into s from sessions se join staff st on st.id = se.staff_id
   where se.token = p_token and se.expires_at > now() and st.role = p_role;
  if not found then raise exception 'unauthorized'; end if;
  update sessions set expires_at = now() + interval '90 days'
   where token = p_token and expires_at < now() + interval '60 days';
  return s;
end $$;

-- وظائف السواق (مزامنة، عطل، رسائل، إشعارات) بتشتغل على خط اللي ساق بداله اليوم.
create or replace function basak.auth(p_token uuid, p_role text) returns basak.staff
language plpgsql set search_path = basak, pg_temp as $$
declare s basak.staff := basak.self(p_token, p_role);
begin
  if p_role = 'driver' then
    select * into s from staff where id = acting_id(s.id, today());
  end if;
  return s;
end $$;

-- الحضور إلك إنت، مش للي سايق بداله.
create or replace function public.driver_present(p_token uuid, p_ago_ms bigint) returns void
language plpgsql security definer set search_path = basak, pg_temp as $$
declare
  d staff := self(p_token, 'driver');
  v_at timestamptz := now() - least(greatest(coalesce(p_ago_ms, 0), 0), 86400000) * interval '1 millisecond';
begin
  -- كبستين ورا بعض، أو إعادة إرسال: بتنحسب مرة.
  if not exists (select 1 from attendance where staff_id = d.id and at > v_at - interval '4 hours' and at < v_at + interval '4 hours') then
    insert into attendance (staff_id, at, day) values (d.id, v_at, (v_at at time zone 'Asia/Hebron')::date);
  end if;
  delete from attendance where staff_id = d.id and at < now() - interval '400 days';
end $$;

create or replace function public.driver_home(p_token uuid) returns jsonb
language plpgsql security definer set search_path = basak, pg_temp as $$
declare me staff := self(p_token, 'driver'); d staff;
begin
  select * into d from staff where id = acting_id(me.id, today());
  return jsonb_build_object(
    'day', today(),
    'driver_name', me.name, 'employee_code', d.employee_code,
    'line_name', (select name from lines where id = d.line_id),
    'stations', stations_json(d.line_id),
    'report_min', (select report_min from lines where id = d.line_id),
    'report_back_min', (select report_back_min from lines where id = d.line_id),
    'present_at', present_today(me.id),
    'sms_start', sms_text('sms_start'), 'sms_broken', sms_text('sms_broken'),
    'sub_for', case when d.id <> me.id then d.name end,
    'sub_by', (select s.name from subs x join staff s on s.id = x.sub_id where x.driver_id = me.id and x.day = today()),
    'off', off_reason(d.line_id));
end $$;

create or replace function public.driver_sync(p_token uuid, p_batch jsonb) returns void
language plpgsql security definer set search_path = basak, pg_temp as $$
declare
  me staff := self(p_token, 'driver');
  v_owner uuid;
  v_trip uuid := (p_batch ->> 'trip_id')::uuid;
  v_started timestamptz := now() - (p_batch ->> 'started_ago_ms')::bigint * interval '1 millisecond';
  v_ended timestamptz := now() - (p_batch ->> 'ended_ago_ms')::bigint * interval '1 millisecond';
  e jsonb;
  p jsonb := p_batch -> 'position';
  v_pos_at timestamptz;
begin
  select driver_id into v_owner from trips where id = v_trip and (driver_id = me.id or by_id = me.id);
  if v_owner is null then
    if exists (select 1 from trips where id = v_trip) then raise exception 'unauthorized'; end if;
    -- حسب يوم الرحلة، حتى لو انبعتت بعدين.
    v_owner := acting_id(me.id, (v_started at time zone 'Asia/Hebron')::date);
    insert into trips (id, driver_id, by_id, started_at, dir)
    values (v_trip, v_owner, me.id, v_started, case when p_batch ->> 'dir' = 'back' then 'back' else 'go' end)
    on conflict (id) do nothing;
    if found then
      update trips set ended_at = v_started where driver_id = v_owner and id <> v_trip
         and ended_at is null and started_at < v_started;
    end if;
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
  delete from trips where driver_id = v_owner and started_at < now() - interval '400 days';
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
    'off', off_reason(l.id),
    -- حالة رسائل هالموظف: السواق مفعّلها؟ ورقمه لسا بقائمته؟
    'sms_on', d.sms_on,
    'sms_listed', exists (select 1 from sms_subs where rider_token = p_token),
    -- بيبين وقت العطل، أو إذا الرحلة ما بدأت بموعدها.
    'contact_phone', (select value from settings where key = 'contact_phone'),
    'broken_text', case when broken is not null then sms_text('sms_broken') end);
end $$;

create or replace function public.admin_overview(p_token uuid) returns jsonb
language plpgsql security definer set search_path = basak, pg_temp as $$
begin
  perform auth(p_token, 'admin');
  return jsonb_build_object(
    'sms_start', sms_text('sms_start'), 'sms_broken', sms_text('sms_broken'),
    'contact_phone', (select value from settings where key = 'contact_phone'),
    'lines', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'report_min', report_min, 'report_back_min', report_back_min,
                                        'work_days', to_jsonb(work_days), 'holiday', coalesce(holiday_on = today(), false),
                                        'stations', stations_json(id))
                                        order by created_at), '[]') from lines),
    'drivers', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', s.id, 'name', s.name, 'phone', s.phone, 'line_id', s.line_id, 'line_name', l.name,
        'employee_code', s.employee_code,
        'riders', (select count(*) from riders r where r.driver_id = s.id),
        'sub_id', x.sub_id, 'sub_name', (select name from staff where id = x.sub_id),
        'present_at', present_today(s.id),
        'on_road', coalesce(t.ended_at is null and coalesce(t.pos_at, t.started_at) > now() - interval '6 hours', false),
        'last_start', t.started_at, 'last_dir', t.dir, 'last_station_id', e.station_id, 'last_at', e.at
      ) order by s.name), '[]')
      from staff s join lines l on l.id = s.line_id
      left join subs x on x.driver_id = s.id and x.day = today()
      left join lateral (select * from trips where driver_id = s.id order by started_at desc limit 1) t on true
      left join lateral (select station_id, at from events where trip_id = t.id order by at desc limit 1) e on true
     where s.role = 'driver'));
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
        'by', case when t.by_id <> t.driver_id then (select name from staff where id = t.by_id) end,
        'present_at', (select max(a.at) from attendance a where a.staff_id = coalesce(t.by_id, s.id)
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

-- سواق اليوم. p_sub_id فاضي (أو هو نفسه) بيلغي البديل.
create or replace function public.admin_set_sub(p_token uuid, p_driver_id uuid, p_sub_id uuid) returns jsonb
language plpgsql security definer set search_path = basak, pg_temp as $$
begin
  perform auth(p_token, 'admin');
  if not exists (select 1 from staff where id = p_driver_id and role = 'driver') then
    return jsonb_build_object('error', 'bad_input');
  end if;
  delete from subs where day < today() - 40;
  if p_sub_id is null or p_sub_id = p_driver_id then
    delete from subs where day = today() and driver_id = p_driver_id;
    return jsonb_build_object('ok', true);
  end if;
  if not exists (select 1 from staff where id = p_sub_id and role = 'driver') then
    return jsonb_build_object('error', 'bad_input');
  end if;
  if exists (select 1 from subs where day = today() and sub_id = p_sub_id and driver_id <> p_driver_id) then
    return jsonb_build_object('error', 'sub_busy');
  end if;
  insert into subs (day, driver_id, sub_id) values (today(), p_driver_id, p_sub_id)
  on conflict (day, driver_id) do update set sub_id = excluded.sub_id;
  return jsonb_build_object('ok', true);
end $$;

-- كود موظفين جديد: كل اللي دخلوا بالقديم بيطلعوا، ولازم يدخلوا من جديد.
create or replace function public.admin_new_employee_code(p_token uuid, p_driver_id uuid) returns jsonb
language plpgsql security definer set search_path = basak, pg_temp as $$
declare v_old text; v_new text;
begin
  perform auth(p_token, 'admin');
  select employee_code into v_old from staff where id = p_driver_id and role = 'driver' for update;
  if not found then raise exception 'bad_input'; end if;
  loop
    v_new := digits(employee_code_length());
    exit when v_new <> v_old and not exists (select 1 from staff where employee_code = v_new);
  end loop;
  update staff set employee_code = v_new where id = p_driver_id;
  delete from sms_subs where driver_id = p_driver_id;
  delete from riders where driver_id = p_driver_id;
  return jsonb_build_object('employee_code', v_new);
end $$;

create or replace function public.admin_set_work_days(p_token uuid, p_line_id uuid, p_days int[]) returns void
language plpgsql security definer set search_path = basak, pg_temp as $$
begin
  perform auth(p_token, 'admin');
  if coalesce(array_length(p_days, 1), 0) not between 1 and 7 or not (p_days <@ array[1,2,3,4,5,6,7]) then
    raise exception 'bad_input';
  end if;
  update lines set work_days = p_days where id = p_line_id;
  if not found then raise exception 'bad_input'; end if;
end $$;

create or replace function public.admin_set_holiday(p_token uuid, p_line_id uuid, p_on boolean) returns void
language plpgsql security definer set search_path = basak, pg_temp as $$
begin
  perform auth(p_token, 'admin');
  update lines set holiday_on = case when p_on then today() end where id = p_line_id;
  if not found then raise exception 'bad_input'; end if;
end $$;

create or replace function public.admin_push_set(p_token uuid, p_fcm_token text) returns void
language plpgsql security definer set search_path = basak, pg_temp as $$
declare d staff := auth(p_token, 'admin');
begin
  if length(coalesce(p_fcm_token, '')) not between 10 and 4096 then raise exception 'bad_input'; end if;
  update staff set fcm_token = null where fcm_token = p_fcm_token;
  update staff set fcm_token = p_fcm_token where id = d.id;
end $$;

-- بعد الخروج ما في إشعارات على هالموبايل.
create or replace function public.staff_logout(p_token uuid) returns void
language sql security definer set search_path = basak, pg_temp as $$
  update staff set fcm_token = null
   where role = 'admin' and id = (select staff_id from sessions where token = p_token);
  delete from sessions where token = p_token
$$;

create or replace function public.push_forget(p_fcm_token text) returns void
language sql security definer set search_path = basak, pg_temp as $$
  update riders set fcm_token = null where fcm_token = p_fcm_token;
  update staff set fcm_token = null where fcm_token = p_fcm_token
$$;

-- تنبيهات ما إلها علاقة برحلة: العطلة للموظفين، و«ما بدأ» للمسؤول. كل واحد مرة.
create or replace function public.push_claim_cron() returns jsonb
language plpgsql security definer set search_path = basak, pg_temp as $$
declare
  l lines;
  dr staff;
  v_dir text;
  v_today date := today();
  now_min int := extract(hour from now() at time zone 'Asia/Hebron')::int * 60
                 + extract(minute from now() at time zone 'Asia/Hebron')::int;
  start_min int;
  tokens jsonb;
  admins jsonb;
  result jsonb := '[]';
begin
  -- العطلة: بتوصل موظفين الخط. وإذا انلغت بعد ما وصلتهم، بيوصلهم خبر.
  for l in select * from lines loop
    select jsonb_agg(r.fcm_token) into tokens from riders r join staff s on s.id = r.driver_id
     where s.line_id = l.id and r.fcm_token is not null;
    if l.holiday_on = v_today then
      insert into line_alerts values (l.id, v_today, 'holiday') on conflict do nothing;
      if found then
        delete from line_alerts where line_id = l.id and day = v_today and kind = 'workday';
        if tokens is not null then
          result := result || jsonb_build_object('title', 'اليوم عطلة', 'body', 'ما في باص اليوم (' || l.name || ')', 'tokens', tokens);
        end if;
      end if;
    else
      delete from line_alerts where line_id = l.id and day = v_today and kind = 'holiday';
      if found then
        insert into line_alerts values (l.id, v_today, 'workday') on conflict do nothing;
        if tokens is not null then
          result := result || jsonb_build_object('title', 'انلغت العطلة', 'body', 'الباص ماشي اليوم (' || l.name || ')', 'tokens', tokens);
        end if;
      end if;
    end if;
  end loop;

  -- ما بدأ: بعد الموعد بخمس دقايق، ولحد ساعة بعده.
  select jsonb_agg(fcm_token) into admins from staff where role = 'admin' and fcm_token is not null;
  if admins is null then return result; end if;
  for l in select * from lines loop
    continue when off_reason(l.id) is not null;
    foreach v_dir in array array['go', 'back'] loop
      if v_dir = 'go' then
        select coalesce(depart_min, arrive_min) into start_min from stations where line_id = l.id order by ord limit 1;
      else
        select coalesce(back_depart_min, back_arrive_min) into start_min from stations where line_id = l.id order by ord desc limit 1;
      end if;
      continue when start_min is null or now_min < start_min + 5 or now_min > start_min + 60;
      for dr in select * from staff where role = 'driver' and line_id = l.id loop
        -- سواق بدون موظفين (احتياط) ما إله رحلة نستناها.
        continue when not exists (select 1 from riders where driver_id = dr.id)
                  and not exists (select 1 from sms_numbers where driver_id = dr.id);
        continue when (dr.broken_at at time zone 'Asia/Hebron')::date = v_today;
        continue when exists (select 1 from trips where driver_id = dr.id and dir = v_dir
                               and (started_at at time zone 'Asia/Hebron')::date = v_today);
        insert into line_alerts values (l.id, v_today, 'late:' || v_dir || ':' || dr.id) on conflict do nothing;
        if found then
          result := result || jsonb_build_object('title', 'الباص ما بدأ',
            'body', dr.name || ' (' || l.name || '): موعده ' || to_char(make_time(start_min / 60, start_min % 60, 0), 'FMHH12:MI')
                    || '، وما وصلنا إنه طلع', 'tokens', admins);
        end if;
      end loop;
    end loop;
  end loop;
  delete from line_alerts where day < v_today - 7;
  return result;
end $$;

revoke execute on function public.push_claim_cron() from public, anon, authenticated;
grant execute on function public.push_claim_cron() to service_role;
grant execute on function public.admin_set_sub(uuid, uuid, uuid), public.admin_new_employee_code(uuid, uuid),
  public.admin_set_work_days(uuid, uuid, int[]), public.admin_set_holiday(uuid, uuid, boolean),
  public.admin_push_set(uuid, text) to anon, authenticated;

-- للتصميم الجديد: السواق بحط «اليوم عطلة» وبغيّر كود الموظفين، والموظف بشوف مين سواق اليوم.
-- بيتطبق مرة بعد update-10.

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
    'off', off_reason(l.id),
    -- سواق اليوم، إذا المسؤول حط بديل.
    'driver', coalesce((select x2.name from subs x join staff x2 on x2.id = x.sub_id where x.driver_id = d.id and x.day = today()), d.name),
    -- حالة رسائل هالموظف: السواق مفعّلها؟ ورقمه لسا بقائمته؟
    'sms_on', d.sms_on,
    'sms_listed', exists (select 1 from sms_subs where rider_token = p_token),
    -- بيبين وقت العطل، أو إذا الرحلة ما بدأت بموعدها.
    'contact_phone', (select value from settings where key = 'contact_phone'),
    'broken_text', case when broken is not null then sms_text('sms_broken') end);
end $$;

create or replace function public.driver_set_holiday(p_token uuid, p_on boolean) returns jsonb
language plpgsql security definer set search_path = basak, pg_temp as $$
declare d staff := auth(p_token, 'driver');
begin
  -- خط فيه أكتر من باص: ما بنسكّر الخط كله بكبسة سواق واحد.
  if exists (select 1 from staff s where s.role = 'driver' and s.line_id = d.line_id and s.id <> d.id
              and (exists (select 1 from riders where driver_id = s.id)
                   or exists (select 1 from sms_numbers where driver_id = s.id))) then
    return jsonb_build_object('error', 'line_shared');
  end if;
  update lines set holiday_on = case when p_on then today() end where id = d.line_id;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.driver_new_employee_code(p_token uuid) returns jsonb
language plpgsql security definer set search_path = basak, pg_temp as $$
declare me staff := self(p_token, 'driver'); v_new text;
begin
  -- البديل ما بغيّر كود خط غيره.
  if acting_id(me.id, today()) <> me.id then
    return jsonb_build_object('error', 'sub_no_code');
  end if;
  loop
    v_new := digits(employee_code_length());
    exit when v_new <> me.employee_code and not exists (select 1 from staff where employee_code = v_new);
  end loop;
  update staff set employee_code = v_new where id = me.id;
  delete from sms_subs where driver_id = me.id;
  delete from riders where driver_id = me.id;
  return jsonb_build_object('employee_code', v_new);
end $$;

grant execute on function public.driver_set_holiday(uuid, boolean), public.driver_new_employee_code(uuid) to anon, authenticated;

-- نسخ أو نقل محطات من خط لخط. بيتطبق مرة بعد update-11.
-- بالخط التاني بتنضاف قبل آخر محطة (مقر العمل)، وإذا فيه أقل من محطتين بآخره.
create or replace function public.admin_copy_stations(p_token uuid, p_ids uuid[], p_line_id uuid, p_move boolean)
returns jsonb language plpgsql security definer set search_path = basak, pg_temp as $$
declare
  v_from uuid; v_ids uuid[]; v_new uuid[]; v_target uuid[]; v_cut int; v_numbers int := 0;
begin
  perform auth(p_token, 'admin');
  -- القفل بيمنع تعديلين مع بعض على نفس الخطوط.
  perform 1 from lines where id = p_line_id for update;
  if not found then raise exception 'bad_input'; end if;
  select array_agg(id order by ord) into v_ids from stations where id = any(p_ids);
  if v_ids is null or cardinality(v_ids) <> cardinality(p_ids)
     or (select count(distinct line_id) from stations where id = any(v_ids)) <> 1 then
    raise exception 'bad_input';
  end if;
  select line_id into v_from from stations where id = v_ids[1];
  if v_from = p_line_id then raise exception 'bad_input'; end if;
  perform 1 from lines where id = v_from for update;

  select coalesce(array_agg(id order by ord), '{}') into v_target from stations where line_id = p_line_id;

  if p_move then
    v_new := v_ids;
    update stations set line_id = p_line_id where id = any(v_ids);
    -- رقم مربوط بمحطة انتقلت ما عاد إله محطة على خطه.
    update sms_numbers set station_id = null
     where station_id = any(v_ids) and driver_id in (select id from staff where line_id = v_from);
    get diagnostics v_numbers = row_count;
    update lines set version = version + 1 where id = v_from;
  else
    with src as (select gen_random_uuid() as new_id, s.* from stations s where s.id = any(v_ids)),
    ins as (
      insert into stations (id, line_id, name, lat, lng, ord, arrive_min, depart_min, back_arrive_min, back_depart_min)
      select new_id, p_line_id, name, lat, lng, ord, arrive_min, depart_min, back_arrive_min, back_depart_min from src
    )
    select array_agg(new_id order by ord) into v_new from src;
  end if;

  v_cut := case when cardinality(v_target) >= 2 then cardinality(v_target) - 1 else cardinality(v_target) end;
  v_target := v_target[1:v_cut] || v_new || v_target[v_cut + 1:];
  update stations s set ord = t.n from unnest(v_target) with ordinality as t(id, n) where s.id = t.id;
  update lines set version = version + 1 where id = p_line_id;
  return jsonb_build_object('count', cardinality(v_new), 'unassigned_numbers', v_numbers);
end $$;

grant execute on function public.admin_copy_stations(uuid, uuid[], uuid, boolean) to anon, authenticated;

-- إعادة تسمية الخط، وحذفه إذا ما فيه محطات. بيتطبق مرة بعد update-12.
create or replace function public.admin_rename_line(p_token uuid, p_line_id uuid, p_name text) returns void
language plpgsql security definer set search_path = basak, pg_temp as $$
begin
  perform auth(p_token, 'admin');
  if coalesce(trim(p_name), '') = '' then raise exception 'bad_input'; end if;
  update lines set name = trim(p_name), version = version + 1 where id = p_line_id;
  if not found then raise exception 'bad_input'; end if;
end $$;

-- سواقين الخط ما بنحذفهم ولا بنحذف رحلاتهم: بننقلهم لـ p_move_to قبل الحذف.
create or replace function public.admin_delete_line(p_token uuid, p_line_id uuid, p_move_to uuid default null)
returns jsonb language plpgsql security definer set search_path = basak, pg_temp as $$
declare v_version int;
begin
  perform auth(p_token, 'admin');
  select version into v_version from lines where id = p_line_id for update;
  if not found then return jsonb_build_object('ok', true); end if;
  if exists (select 1 from stations where line_id = p_line_id) then
    return jsonb_build_object('error', 'line_has_stations');
  end if;
  if exists (select 1 from staff where line_id = p_line_id) then
    if p_move_to is null or p_move_to = p_line_id then
      return jsonb_build_object('error', 'line_has_drivers');
    end if;
    -- رقم نسخة جديد، عشان تطبيقات موظفينه تجيب محطات الخط الجديد.
    update lines set version = greatest(version, v_version) + 1 where id = p_move_to;
    if not found then raise exception 'bad_input'; end if;
    update staff set line_id = p_move_to where line_id = p_line_id;
  end if;
  delete from lines where id = p_line_id;
  return jsonb_build_object('ok', true);
end $$;

grant execute on function public.admin_rename_line(uuid, uuid, text), public.admin_delete_line(uuid, uuid, uuid)
  to anon, authenticated;
