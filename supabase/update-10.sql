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
