-- Fix: the person assigned a task is refused (not silently ignored) when trying to change anything but its status.
create or replace function public.action_save(p_choir uuid, p_meeting uuid, p_id uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  m public.meetings;
  a public.action_items;
  who public.memberships;
  v_manage boolean := public.has_choir_perm(p_choir, 'meetings.manage');
  v_status text;
begin
  select * into m from public.meetings where id = p_meeting and choir_id = p_choir;
  if m.id is null then perform public._invalid('Meeting not found.'); end if;
  if p_id is not null then
    select * into a from public.action_items where id = p_id and meeting_id = m.id;
    if a.id is null then perform public._invalid('Task not found.'); end if;
  end if;
  if not v_manage then
    -- The person assigned may only change the status of their own task.
    if a.id is null or a.assigned_membership_id is distinct from public.my_membership(p_choir) then perform public._deny(); end if;
    if a.status = 'cancelled' then perform public._invalid('This task was cancelled.'); end if;
    if exists (select 1 from jsonb_object_keys(p) k where k <> 'status') then perform public._deny('You can only mark your own task done or open.'); end if;
    v_status := coalesce(nullif(p ->> 'status', ''), a.status);
    if v_status not in ('open', 'done') then perform public._invalid('Mark the task done or open.'); end if;
    update public.action_items set status = v_status, completed_at = case when v_status = 'done' then now() end,
      completed_by_name = case when v_status = 'done' then public._me_name() else '' end where id = a.id;
    return a.id;
  end if;
  v_status := coalesce(nullif(p ->> 'status', ''), coalesce(a.status, 'open'));
  if v_status not in ('open', 'done', 'cancelled') then perform public._invalid('Unknown status.'); end if;
  if char_length(public._txt(p, 'description', coalesce(a.description, ''), 1000)) < 2 then perform public._invalid('Describe the task.'); end if;
  if coalesce(p ->> 'assigned_membership_id', '') <> '' then
    select * into who from public.memberships where id::text = p ->> 'assigned_membership_id' and choir_id = p_choir and not archived;
    if who.id is null then perform public._invalid('Choose a member of this choir.'); end if;
  end if;
  if p_id is null then
    insert into public.action_items (meeting_id, choir_id, description, assigned_membership_id, assigned_name, due_date, status)
    values (m.id, p_choir, public._txt(p, 'description', '', 1000), who.id, coalesce(who.full_name, ''), public._date(p, 'due_date', null, 'Due date', false), v_status)
    returning * into a;
    if who.user_id is not null then
      perform public._notify(array[who.user_id], p_choir, 'meeting', 'Task for you: ' || left(a.description, 120), 'From ' || m.title, format('/app/c/%s/meetings/%s', p_choir, m.id));
    end if;
  else
    update public.action_items set description = public._txt(p, 'description', a.description, 1000), assigned_membership_id = who.id, assigned_name = coalesce(who.full_name, ''),
      due_date = public._date(p, 'due_date', a.due_date, 'Due date', false), status = v_status,
      completed_at = case when v_status = 'done' and a.status <> 'done' then now() when v_status <> 'done' then null else a.completed_at end,
      completed_by_name = case when v_status = 'done' and a.status <> 'done' then public._me_name() when v_status <> 'done' then '' else a.completed_by_name end
    where id = a.id;
  end if;
  return a.id;
end $$;
revoke execute on function public.action_save(uuid, uuid, uuid, jsonb) from public, anon;
grant execute on function public.action_save(uuid, uuid, uuid, jsonb) to authenticated;
