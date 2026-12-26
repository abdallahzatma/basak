-- تصليحات مراجعة التطبيق والرسائل، ومواعيد المحطات ودوام السواق.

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
