-- الإشعارات المجانية: موبايل الموظف ومحطته، وشو لازم ينبعت لكل رحلة مرة وحدة.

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
begin
  select * into t from trips where driver_id = d.id and ended_at is null order by started_at desc limit 1;
  if not found then return result; end if;

  if t.started_at > now() - interval '10 minutes' then
    insert into pushed (trip_id, kind) values (t.id, 'start') on conflict do nothing;
    if found then
      select jsonb_agg(fcm_token) into tokens from riders where driver_id = d.id and fcm_token is not null;
      if tokens is not null then
        result := result || jsonb_build_object('title', 'الباص طلع',
          'body', (select name from lines where id = d.line_id), 'tokens', tokens);
      end if;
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
