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
