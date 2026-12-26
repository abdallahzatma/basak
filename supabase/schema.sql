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
