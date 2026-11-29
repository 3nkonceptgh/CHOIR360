-- Fix: aggregating uuid[] values with array_agg makes a 2-D array, so [1] returned a single
-- uuid and publishing an event failed. Read the first event's own row instead.
create or replace function public._events_notify() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  r record;
  e public.events;
begin
  for r in
    select n.choir_id, n.status, count(*) as how_many, (array_agg(n.id order by n.starts_at))[1] as first_id
    from new_rows n join old_rows o on o.id = n.id
    where n.status in ('published', 'cancelled') and o.status is distinct from n.status
    group by n.choir_id, n.status, coalesce(n.series_id, n.id)
  loop
    select * into e from public.events where id = r.first_id;
    perform public._notify(public._audience(r.choir_id, e.target_section_ids), r.choir_id, 'event',
      case when r.status = 'published' then 'New event: ' else 'Cancelled: ' end || e.title
        || case when r.how_many > 1 then format(' and %s more in the series', r.how_many - 1) else '' end,
      to_char(e.starts_at at time zone e.timezone, 'Dy DD Mon YYYY, HH24:MI') || case when e.venue <> '' then ', ' || e.venue else '' end,
      format('/app/c/%s/calendar/%s', r.choir_id, r.first_id), r.status = 'cancelled');
  end loop;
  return null;
end $$;
revoke execute on function public._events_notify() from public, anon, authenticated;
