-- رسائل SMS: الموظف بطلبها، وأرقام المشتركين بتوصل لموبايل سواقهم بس.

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
