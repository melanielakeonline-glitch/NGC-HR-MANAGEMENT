-- Run once in Supabase: SQL Editor > New query > paste > Run.
-- Lets staff use the Availability page without the staff link or team code (like the Stars board):
-- they open the page and pick their name. The Team tab, the planner export and deleting
-- still need the manager password. The Daily checks page is not affected.
-- (availability-setup.sql already contains this change; this file is just the short version.)

create or replace function avail_open(p text, month_in text, staff_id_in text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if month_in !~ '^\d{4}-(0[1-9]|1[0-2])$' then raise exception 'bad_month'; end if;
  return jsonb_build_object(
    'today', _lisbon_today(),
    'deadline', avail_deadline(month_in),
    'locked', _avail_locked(month_in),
    'staff', _avail_staff(),
    'submitted', coalesce((select jsonb_agg(a.staff_id) from availability a where a.month = month_in), '[]'::jsonb),
    'mine', (select _avail_json(a) from availability a where a.month = month_in and a.staff_id = coalesce(staff_id_in, ''))
  );
end $$;

create or replace function avail_save(p text, token text, month_in text, staff_id_in text, staff_name_in text, days_in jsonb, note_in text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r availability; k text; v text; is_mgr boolean;
begin
  -- No login needed: staff are identified by their name plus the phone's private token.
  is_mgr := _mgr_ok(p);
  if month_in !~ '^\d{4}-(0[1-9]|1[0-2])$' then raise exception 'bad_month'; end if;
  if _avail_locked(month_in) and not is_mgr then raise exception 'locked'; end if;
  if coalesce(trim(staff_name_in), '') = '' or coalesce(trim(staff_id_in), '') = '' then raise exception 'name_needed'; end if;
  if not is_mgr and char_length(coalesce(token, '')) < 16 then raise exception 'bad_device'; end if;
  if days_in is null or jsonb_typeof(days_in) <> 'object' or char_length(days_in::text) > 4000 then raise exception 'bad_days'; end if;
  for k, v in select key, value #>> '{}' from jsonb_each(days_in) loop
    if k !~ '^\d{4}-\d{2}-\d{2}$' or left(k, 7) <> month_in then raise exception 'bad_days'; end if;
    if v not in ('day', 'lunch', 'eve') then raise exception 'bad_days'; end if;
  end loop;
  insert into availability (month, staff_id, staff_name, days, note, device_hash, by_manager)
  values (month_in, trim(staff_id_in), trim(staff_name_in), days_in, left(coalesce(note_in, ''), 500), _h('dev:' || coalesce(token, '')), is_mgr)
  on conflict (month, staff_id) do update
    set staff_name = excluded.staff_name, days = excluded.days, note = excluded.note,
        device_hash = excluded.device_hash, by_manager = excluded.by_manager, updated_at = now()
  returning * into r;
  return _avail_json(r);
end $$;

notify pgrst, 'reload schema';
