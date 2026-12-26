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
