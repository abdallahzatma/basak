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
