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
