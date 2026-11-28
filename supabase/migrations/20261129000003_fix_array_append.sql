-- Fix: appending text to a text[] needs an explicit ::text (else Postgres reads the literal as an array).
create or replace function public.member_update(p_choir uuid, p_id uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  m public.memberships;
  n public.memberships;
  v_full boolean;
  v_sensitive boolean;
  v_changed text[] := '{}';
  v_num text;
  pr public.member_private;
begin
  select * into m from public.memberships where id = p_id and choir_id = p_choir;
  if m.id is null or not public.can_view_member(p_choir, m.section_id) then perform public._invalid('Member not found.'); end if;
  if not public.has_choir_perm(p_choir, 'members.edit', m.section_id) then perform public._deny(); end if;
  if m.archived then perform public._invalid('This record is archived. Restore it before editing.'); end if;
  v_full := public.has_choir_perm(p_choir, 'members.edit');
  v_sensitive := v_full and public.has_choir_perm(p_choir, 'members.view_sensitive');
  n := m;
  n.phone := public._txt(p, 'phone', m.phone, 40);
  n.voice_part := public._txt(p, 'voice_part', m.voice_part, 40);
  perform public._check_phone(n.phone, 'phone number');
  if v_full then
    n.full_name := public._txt(p, 'full_name', m.full_name, 120);
    n.email := lower(public._txt(p, 'email', m.email, 150));
    n.gender := public._txt(p, 'gender', m.gender, 20);
    n.joined_on := public._date(p, 'joined_on', m.joined_on, 'Date joined');
    if char_length(n.full_name) < 2 then perform public._invalid('Please enter the member''s full name.'); end if;
    if n.gender not in ('male', 'female', 'unspecified') then perform public._invalid('Unknown gender value.'); end if;
    perform public._check_email(n.email);
    if n.email <> '' and n.email <> m.email and exists (select 1 from public.memberships x where x.choir_id = p_choir and x.id <> m.id and not x.archived and lower(x.email) = n.email) then
      perform public._invalid('Another member of this choir already has this email.');
    end if;
    v_num := upper(public._txt(p, 'member_number', m.member_number, 30));
    if v_num <> m.member_number then
      if v_num = '' then perform public._invalid('A member number can be changed but not removed.'); end if;
      if exists (select 1 from public.memberships x where x.choir_id = p_choir and x.id <> m.id and x.member_number = v_num) then
        perform public._invalid('Another member of this choir already has this number.');
      end if;
      n.member_number := v_num;
    end if;
    if m.user_id is null and n.email <> m.email then n.user_id := public._account_for(p_choir, n.email); end if;
  elsif p ?| array['full_name', 'email', 'gender', 'joined_on', 'member_number'] then
    perform public._deny('Your role lets you change contact details only.');
  end if;

  if n.full_name is distinct from m.full_name then v_changed := v_changed || 'full_name'::text; end if;
  if n.email is distinct from m.email then v_changed := v_changed || 'email'::text; end if;
  if n.phone is distinct from m.phone then v_changed := v_changed || 'phone'::text; end if;
  if n.gender is distinct from m.gender then v_changed := v_changed || 'gender'::text; end if;
  if n.voice_part is distinct from m.voice_part then v_changed := v_changed || 'voice_part'::text; end if;
  if n.joined_on is distinct from m.joined_on then v_changed := v_changed || 'joined_on'::text; end if;
  if n.member_number is distinct from m.member_number then v_changed := v_changed || 'member_number'::text; end if;

  update public.memberships set full_name = n.full_name, name_key = public._name_key(n.full_name), email = n.email, phone = n.phone,
    phone_key = public._phone_key(n.phone), gender = n.gender, voice_part = n.voice_part, joined_on = n.joined_on,
    member_number = n.member_number, user_id = n.user_id, updated_by = v_uid
  where id = m.id;
  if n.member_number is distinct from m.member_number then
    perform public._member_history(m, 'number', m.member_number, n.member_number, public._txt(p, 'reason', '', 500));
  end if;

  if v_sensitive and p ?| array['date_of_birth', 'address', 'occupation', 'emergency_contact_name', 'emergency_contact_phone', 'notes'] then
    select * into pr from public.member_private where membership_id = m.id;
    perform public._check_phone(p ->> 'emergency_contact_phone', 'emergency contact phone');
    insert into public.member_private (membership_id, choir_id, date_of_birth, address, occupation, emergency_contact_name, emergency_contact_phone)
    values (m.id, p_choir, public._date(p, 'date_of_birth', pr.date_of_birth, 'Date of birth'), public._txt(p, 'address', coalesce(pr.address, ''), 500),
            public._txt(p, 'occupation', coalesce(pr.occupation, ''), 120), public._txt(p, 'emergency_contact_name', coalesce(pr.emergency_contact_name, ''), 120),
            public._txt(p, 'emergency_contact_phone', coalesce(pr.emergency_contact_phone, ''), 40))
    on conflict (membership_id) do update set date_of_birth = excluded.date_of_birth, address = excluded.address, occupation = excluded.occupation,
      emergency_contact_name = excluded.emergency_contact_name, emergency_contact_phone = excluded.emergency_contact_phone;
    if p ? 'notes' then
      insert into public.member_notes (membership_id, choir_id, notes) values (m.id, p_choir, public._txt(p, 'notes', '', 2000))
      on conflict (membership_id) do update set notes = excluded.notes;
    end if;
    v_changed := v_changed || 'sensitive details'::text;
  end if;

  if cardinality(v_changed) > 0 then
    -- Sensitive values are named but never copied into the audit log.
    perform public._audit('member.update', 'members', m.organisation_id, p_choir, 'membership', m.id::text, n.full_name,
      'Changed: ' || array_to_string(v_changed, ', '));
  end if;
  return jsonb_build_object('changed', cardinality(v_changed) > 0);
end $$;

create or replace function public.member_import(p_choir uuid, p_rows jsonb, p_dry_run boolean, p_confirm int[] default '{}') returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  c public.choirs;
  r jsonb;
  i int := 0;
  v_report jsonb := '[]';
  v_errors text[];
  v_status text; v_section uuid; v_num text; v_email text; v_phone text; v_name text; v_gender text; v_joined date; v_dob date;
  v_dups jsonb;
  v_seen_emails text[] := '{}'; v_seen_nums text[] := '{}';
  v_saved int := 0; v_skipped int := 0;
  m public.memberships;
  v_sensitive boolean;
begin
  select * into c from public.choirs where id = p_choir;
  if c.id is null or not public.has_choir_perm(p_choir, 'members.import') or not public.has_choir_perm(p_choir, 'members.create') then perform public._deny(); end if;
  if jsonb_typeof(p_rows) <> 'array' then perform public._invalid('No rows to import.'); end if;
  if jsonb_array_length(p_rows) > 500 then perform public._invalid('At most 500 rows can be imported at a time.'); end if;
  v_sensitive := public.has_choir_perm(p_choir, 'members.view_sensitive');

  for r in select * from jsonb_array_elements(p_rows) loop
    i := i + 1;
    v_errors := '{}';
    v_name := btrim(coalesce(r ->> 'full_name', ''));
    v_email := lower(btrim(coalesce(r ->> 'email', '')));
    v_phone := btrim(coalesce(r ->> 'phone', ''));
    v_status := coalesce(nullif(lower(btrim(coalesce(r ->> 'status', ''))), ''), 'active');
    v_gender := coalesce(nullif(lower(btrim(coalesce(r ->> 'gender', ''))), ''), 'unspecified');
    v_num := upper(btrim(coalesce(r ->> 'member_number', '')));
    v_section := null; v_joined := null; v_dob := null;
    if char_length(v_name) < 2 or char_length(v_name) > 120 then v_errors := v_errors || 'Full name is missing or too long'::text; end if;
    if v_email <> '' and (v_email ~ '[[:space:]]' or v_email !~ '^[^@]+@[^@]+[.][^@]+') then v_errors := v_errors || 'Email is not valid'::text; end if;
    if v_phone <> '' and (char_length(v_phone) < 9 or char_length(v_phone) > 40 or v_phone ~ '[^-+0-9 ()]') then v_errors := v_errors || 'Phone number is not valid'::text; end if;
    if v_status not in ('applicant', 'pending', 'active', 'inactive', 'on_leave', 'alumni', 'exited') then v_errors := v_errors || 'Unknown status'::text; end if;
    if v_gender not in ('male', 'female', 'unspecified') then v_errors := v_errors || 'Unknown gender'::text; end if;
    if coalesce(r ->> 'section', '') <> '' then
      select id into v_section from public.sections where choir_id = p_choir and lower(name) = lower(btrim(r ->> 'section'));
      if v_section is null then v_errors := v_errors || ('No section called ' || (r ->> 'section'))::text; end if;
    end if;
    begin
      v_joined := nullif(r ->> 'joined_on', '')::date;
      if v_joined > current_date then v_errors := v_errors || 'Date joined is in the future'::text; end if;
    exception when others then v_errors := v_errors || 'Date joined is not a date'::text;
    end;
    begin
      v_dob := nullif(r ->> 'date_of_birth', '')::date;
      if v_dob > current_date then v_errors := v_errors || 'Date of birth is in the future'::text; end if;
    exception when others then v_errors := v_errors || 'Date of birth is not a date'::text;
    end;
    if v_email <> '' and (v_email = any (v_seen_emails) or exists (select 1 from public.memberships x where x.choir_id = p_choir and not x.archived and lower(x.email) = v_email)) then
      v_errors := v_errors || 'Email already used by another member'::text;
    end if;
    if v_num <> '' and (v_num = any (v_seen_nums) or exists (select 1 from public.memberships x where x.choir_id = p_choir and x.member_number = v_num)) then
      v_errors := v_errors || 'Member number already used'::text;
    end if;
    if char_length(coalesce(r ->> 'address', '')) > 500 or char_length(coalesce(r ->> 'occupation', '')) > 120 or char_length(coalesce(r ->> 'voice_part', '')) > 40 then
      v_errors := v_errors || 'A field is too long'::text;
    end if;
    v_dups := case when cardinality(v_errors) = 0 then public._member_duplicates(p_choir, v_name, v_phone, v_email) else '[]'::jsonb end;

    if cardinality(v_errors) > 0 then
      v_skipped := v_skipped + 1;
      v_report := v_report || jsonb_build_object('row', i, 'name', v_name, 'result', 'error', 'errors', to_jsonb(v_errors));
    elsif jsonb_array_length(v_dups) > 0 and not (i = any (coalesce(p_confirm, '{}'))) then
      v_skipped := v_skipped + 1;
      v_report := v_report || jsonb_build_object('row', i, 'name', v_name, 'result', 'duplicate', 'duplicates', v_dups);
    else
      if v_email <> '' then v_seen_emails := v_seen_emails || v_email; end if;
      if v_num <> '' then v_seen_nums := v_seen_nums || v_num; end if;
      if not p_dry_run then
        if v_num = '' and v_status in ('active', 'inactive', 'on_leave', 'alumni', 'exited') then v_num := public._next_member_number(p_choir); end if;
        insert into public.memberships (choir_id, organisation_id, user_id, member_number, status, section_id, full_name, name_key, email, phone, phone_key,
          gender, voice_part, joined_on, left_on, created_by, updated_by)
        values (p_choir, c.organisation_id, public._account_for(p_choir, v_email), v_num, v_status, v_section, v_name, public._name_key(v_name), v_email, v_phone,
          public._phone_key(v_phone), v_gender, left(coalesce(r ->> 'voice_part', ''), 40), v_joined,
          case when v_status in ('alumni', 'exited') then current_date end, v_uid, v_uid)
        returning * into m;
        if v_sensitive and (v_dob is not null or coalesce(r ->> 'address', '') <> '' or coalesce(r ->> 'occupation', '') <> ''
                            or coalesce(r ->> 'emergency_contact_name', '') <> '' or coalesce(r ->> 'emergency_contact_phone', '') <> '') then
          insert into public.member_private (membership_id, choir_id, date_of_birth, address, occupation, emergency_contact_name, emergency_contact_phone)
          values (m.id, p_choir, v_dob, left(coalesce(r ->> 'address', ''), 500), left(coalesce(r ->> 'occupation', ''), 120),
                  left(coalesce(r ->> 'emergency_contact_name', ''), 120), left(coalesce(r ->> 'emergency_contact_phone', ''), 40));
        end if;
        perform public._member_history(m, 'created', '', v_status, 'Imported from a spreadsheet.', coalesce(v_joined, current_date));
      end if;
      v_saved := v_saved + 1;
      v_report := v_report || jsonb_build_object('row', i, 'name', v_name, 'result', case when p_dry_run then 'ok' else 'saved' end,
        'member_number', case when p_dry_run then '' else v_num end, 'duplicates', v_dups);
    end if;
  end loop;

  if not p_dry_run then
    perform public._audit('member.import', 'members', c.organisation_id, p_choir, 'membership', '', '',
      format('Imported %s members (%s rows left out)', v_saved, v_skipped), '', jsonb_build_object('saved', v_saved, 'skipped', v_skipped));
  end if;
  return jsonb_build_object('dry_run', p_dry_run, 'ok', v_saved, 'left_out', v_skipped, 'rows', v_report);
end $$;

