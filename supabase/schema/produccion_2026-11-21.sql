--
-- PostgreSQL database dump
--

\restrict JCKMyAPeq8iCrmJ92gZ2NJZehBmUCIHwKvYT9fcutACQci3g8rovKhvsPEitVDR

-- Dumped from database version 17.11
-- Dumped by pg_dump version 19.0

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET transaction_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: public; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA public;


--
-- Name: SCHEMA public; Type: COMMENT; Schema: -; Owner: -
--

COMMENT ON SCHEMA public IS 'standard public schema';


--
-- Name: authenticate_device(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.authenticate_device(p_token text) RETURNS uuid
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select ds.device_id from public.device_secrets ds
  where ds.token_hash = public.sha256_hex(coalesce(p_token, ''))
$$;


--
-- Name: bump_config_version(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.bump_config_version() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO ''
    AS $$
begin
  if new.config is distinct from old.config then
    new.config_version := old.config_version + 1;
  end if;
  return new;
end $$;


--
-- Name: cfg_bigint(text, bigint); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.cfg_bigint(p_key text, p_default bigint) RETURNS bigint
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select coalesce((select (value #>> '{}')::bigint from public.app_config where key = p_key), p_default)
$$;


--
-- Name: cfg_int(text, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.cfg_int(p_key text, p_default integer) RETURNS integer
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select coalesce((select (value #>> '{}')::integer from public.app_config where key = p_key), p_default)
$$;


SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: devices; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.devices (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    owner_id uuid,
    kind text NOT NULL,
    name text,
    serial_number text NOT NULL,
    firmware text,
    config jsonb DEFAULT '{}'::jsonb NOT NULL,
    config_version integer DEFAULT 1 NOT NULL,
    reported_state jsonb DEFAULT '{}'::jsonb NOT NULL,
    alert_state jsonb DEFAULT '{}'::jsonb NOT NULL,
    last_seen_at timestamp with time zone,
    registered_at timestamp with time zone DEFAULT now() NOT NULL,
    claimed_at timestamp with time zone,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT devices_config_check CHECK (((jsonb_typeof(config) = 'object'::text) AND (pg_column_size(config) < 8192))),
    CONSTRAINT devices_name_check CHECK (((name IS NULL) OR ((char_length(btrim(name)) >= 1) AND (char_length(btrim(name)) <= 60)))),
    CONSTRAINT devices_reported_state_check CHECK ((jsonb_typeof(reported_state) = 'object'::text)),
    CONSTRAINT devices_serial_number_check CHECK (((char_length(serial_number) >= 3) AND (char_length(serial_number) <= 64)))
);


--
-- Name: claim_device(text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.claim_device(p_code text, p_name text DEFAULT NULL::text) RETURNS public.devices
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_hash   text;
  v_device public.devices;
  v_id     uuid;
begin
  if auth.uid() is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  v_hash := public.sha256_hex(upper(regexp_replace(coalesce(p_code, ''), '[^A-Za-z0-9]', '', 'g')));

  select ds.device_id into v_id
  from public.device_secrets ds
  join public.devices d on d.id = ds.device_id
  where ds.claim_code_hash = v_hash and d.owner_id is null
  for update of d;

  if v_id is null then
    raise exception 'invalid_or_used_code' using errcode = 'P0002';
  end if;

  update public.devices d
     set owner_id   = auth.uid(),
         claimed_at = now(),
         name       = coalesce(nullif(btrim(p_name), ''), k.name),
         config     = k.default_config
    from public.device_kinds k
   where d.id = v_id and k.code = d.kind
  returning d.* into v_device;

  update public.device_secrets set claim_code_hash = null where device_id = v_id;
  return v_device;
end $$;


--
-- Name: close_expired_detections(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.close_expired_detections() RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_rows integer;
begin
  insert into public.events (owner_id, baby_id, device_id, type, description, payload, occurred_at)
  select dp.owner_id, dp.baby_id, dp.device_id, 'detection_ended',
         'Fin de un periodo de detección (terminó su duración)',
         jsonb_build_object('period_id', dp.id, 'automatic', true),
         dp.ends_at
    from public.detection_periods dp
   where dp.ends_at is not null
     and dp.ends_at <= now()
     and dp.ends_at > now() - interval '1 day'
     and not exists (
       select 1 from public.events e
        where e.owner_id = dp.owner_id
          and e.type = 'detection_ended'
          and e.payload ->> 'period_id' = dp.id::text
     );
  get diagnostics v_rows = row_count;
  return v_rows;
end $$;


--
-- Name: create_alert_from_event(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.create_alert_from_event() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_severity text;
begin
  select et.alert_severity into v_severity from public.event_types et where et.code = new.type;
  if v_severity is not null then
    insert into public.alerts (owner_id, baby_id, device_id, event_id, type, severity, payload, occurred_at)
    values (new.owner_id, new.baby_id, new.device_id, new.id, new.type, v_severity, new.payload, new.occurred_at);
  end if;
  return new;
end $$;


--
-- Name: detection_no_overlap(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.detection_no_overlap() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
begin
  perform pg_advisory_xact_lock(hashtextextended(new.device_id::text, 0));
  if exists (
    select 1 from public.detection_periods p
    where p.device_id = new.device_id
      and p.id <> new.id
      and tstzrange(p.starts_at, coalesce(p.ends_at, 'infinity'::timestamptz))
          && tstzrange(new.starts_at, coalesce(new.ends_at, 'infinity'::timestamptz))
  ) then
    raise exception 'detection_period_overlap' using errcode = '23P01';
  end if;
  return new;
end $$;


--
-- Name: device_ack_command(uuid, bigint, text, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.device_ack_command(p_device_id uuid, p_command_id bigint, p_status text, p_result jsonb DEFAULT NULL::jsonb) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
begin
  if p_status not in ('done', 'failed') then
    raise exception 'invalid_status' using errcode = '22023';
  end if;
  update public.commands
     set status = p_status, result = p_result, finished_at = now()
   where id = p_command_id and device_id = p_device_id and status in ('pending', 'sent');
end $$;


--
-- Name: device_ingest(uuid, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.device_ingest(p_device_id uuid, p_payload jsonb) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  r         jsonb;
  v_readings int := 0;
  v_events   int := 0;
  v_skipped  int := 0;
  v_count    int;
begin
  if not exists (select 1 from public.devices where id = p_device_id and owner_id is not null) then
    raise exception 'device_not_claimed' using errcode = 'P0002';
  end if;
  if jsonb_array_length(coalesce(p_payload -> 'readings', '[]'::jsonb)) > 500
     or jsonb_array_length(coalesce(p_payload -> 'events', '[]'::jsonb)) > 100 then
    raise exception 'payload_too_large' using errcode = '22023';
  end if;

  for r in select * from jsonb_array_elements(coalesce(p_payload -> 'readings', '[]'::jsonb)) loop
    if r ->> 'metric' not in ('weight', 'temperature', 'humidity', 'bottle_temperature')
       or r ->> 'value' is null then
      v_skipped := v_skipped + 1;
      continue;
    end if;
    insert into public.readings (device_id, metric, value, recorded_at)
    values (p_device_id, r ->> 'metric', (r ->> 'value')::double precision,
            coalesce((r ->> 'recorded_at')::timestamptz, now()))
    on conflict (device_id, metric, recorded_at) do nothing;
    get diagnostics v_count = row_count;
    v_readings := v_readings + v_count;
  end loop;

  for r in select * from jsonb_array_elements(coalesce(p_payload -> 'events', '[]'::jsonb)) loop
    if not exists (select 1 from public.event_types where code = r ->> 'type') then
      v_skipped := v_skipped + 1;
      continue;
    end if;
    insert into public.events (device_id, type, description, payload, occurred_at, dedupe_key)
    values (p_device_id, r ->> 'type', r ->> 'description',
            coalesce(r -> 'payload', '{}'::jsonb),
            coalesce((r ->> 'occurred_at')::timestamptz, now()),
            nullif(r ->> 'dedupe_key', ''))
    on conflict (dedupe_key) do nothing;
    get diagnostics v_count = row_count;
    v_events := v_events + v_count;
  end loop;

  update public.devices
     set last_seen_at   = now(),
         reported_state = reported_state || coalesce(p_payload -> 'state', '{}'::jsonb),
         firmware       = coalesce(p_payload ->> 'firmware', firmware)
   where id = p_device_id;

  return jsonb_build_object('readings', v_readings, 'events', v_events, 'skipped', v_skipped);
end $$;


--
-- Name: device_poll(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.device_poll(p_device_id uuid) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_dev    public.devices;
  v_period jsonb;
  v_cmds   jsonb;
begin
  select * into v_dev from public.devices where id = p_device_id and owner_id is not null;
  if not found then
    raise exception 'device_not_claimed' using errcode = 'P0002';
  end if;

  update public.devices set last_seen_at = now() where id = p_device_id;

  select jsonb_build_object('id', dp.id, 'baby_id', dp.baby_id, 'starts_at', dp.starts_at, 'ends_at', dp.ends_at)
    into v_period
  from public.detection_periods dp
  where dp.owner_id = v_dev.owner_id
    and dp.starts_at <= now()
    and (dp.ends_at is null or dp.ends_at > now())
  order by dp.starts_at desc
  limit 1;

  with picked as (
    update public.commands c
       set status = 'sent', sent_at = now()
     where c.id in (select id from public.commands
                    where device_id = p_device_id and status = 'pending' and expires_at > now()
                    order by created_at limit 20 for update skip locked)
    returning c.id, c.command, c.params, c.created_at
  )
  select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'command', p.command, 'params', p.params)
                            order by p.created_at), '[]'::jsonb)
    into v_cmds from picked p;

  return jsonb_build_object(
    'device_id', v_dev.id, 'kind', v_dev.kind,
    'config', v_dev.config, 'config_version', v_dev.config_version,
    'detection', v_period, 'commands', v_cmds, 'server_time', now());
end $$;


--
-- Name: device_register_capture(uuid, text, bigint, bigint); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.device_register_capture(p_device_id uuid, p_storage_path text, p_size_bytes bigint, p_event_id bigint DEFAULT NULL::bigint) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_id uuid;
begin
  insert into public.captures (device_id, storage_path, size_bytes, event_id)
  values (p_device_id, p_storage_path, p_size_bytes, p_event_id)
  returning id into v_id;
  return v_id;
end $$;


--
-- Name: enforce_capture_quota(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.enforce_capture_quota() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_max   bigint := public.cfg_bigint('captures_max_bytes', 1073741824);  -- 1 GB
  v_total bigint;
begin
  loop
    select coalesce(sum(c.size_bytes), 0) into v_total from public.captures c where c.owner_id = new.owner_id;
    exit when v_total <= v_max;
    delete from public.captures
     where id = (select c.id from public.captures c
                 where c.owner_id = new.owner_id and c.id <> new.id
                 order by c.created_at asc limit 1);
    exit when not found;
  end loop;
  return null;
end $$;


--
-- Name: enforce_ref_owner(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.enforce_ref_owner() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  j jsonb := to_jsonb(new);
begin
  if j->>'device_id' is not null and not exists (
       select 1 from public.devices d
       where d.id = (j->>'device_id')::uuid and d.owner_id = new.owner_id) then
    raise exception 'device_not_owned' using errcode = '42501';
  end if;
  if j->>'baby_id' is not null and not exists (
       select 1 from public.babies b
       where b.id = (j->>'baby_id')::uuid and b.owner_id = new.owner_id) then
    raise exception 'baby_not_owned' using errcode = '42501';
  end if;
  return new;
end $$;


--
-- Name: evaluate_thresholds(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.evaluate_thresholds() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_limits jsonb;
  v_prev   text;
  v_min    numeric;
  v_max    numeric;
  v_state  text;
begin
  if new.recorded_at < now() - interval '15 minutes' then
    return new;
  end if;

  select d.config -> 'thresholds' -> new.metric, d.alert_state ->> new.metric
    into v_limits, v_prev
  from public.devices d where d.id = new.device_id;

  if v_limits is null or jsonb_typeof(v_limits) <> 'object' then
    return new;
  end if;

  v_min := nullif(v_limits ->> 'min', '')::numeric;
  v_max := nullif(v_limits ->> 'max', '')::numeric;
  v_state := case
    when v_max is not null and new.value > v_max then 'high'
    when v_min is not null and new.value < v_min then 'low'
    else 'ok'
  end;

  if v_state is distinct from coalesce(v_prev, 'ok') then
    update public.devices
       set alert_state = jsonb_set(alert_state, array[new.metric], to_jsonb(v_state), true)
     where id = new.device_id;

    if v_state <> 'ok' then
      insert into public.events (device_id, type, payload, occurred_at)
      values (new.device_id, new.metric || '_' || v_state,
              jsonb_build_object('value', new.value, 'min', v_min, 'max', v_max),
              new.recorded_at);
    end if;
  end if;
  return new;
end $$;


--
-- Name: expire_commands(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.expire_commands() RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_rows integer;
begin
  update public.commands
     set status = 'expired', finished_at = now()
   where status in ('pending', 'sent') and expires_at < now();
  get diagnostics v_rows = row_count;
  return v_rows;
end $$;


--
-- Name: expire_lights_timers(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.expire_lights_timers() RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_rows integer;
begin
  update public.devices
     set config = config || '{"on":false,"ends_at":null}'::jsonb
   where kind = 'lights'
     and config ->> 'on' = 'true'
     and nullif(config ->> 'ends_at', '') is not null
     and (config ->> 'ends_at')::timestamptz <= now();
  get diagnostics v_rows = row_count;
  return v_rows;
end $$;


--
-- Name: fill_device_context(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fill_device_context() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_owner uuid;
  v_at    timestamptz;
  j       jsonb := to_jsonb(new);
begin
  if new.device_id is not null then
    select d.owner_id into v_owner from public.devices d where d.id = new.device_id;
    if v_owner is null then
      raise exception 'device_not_claimed' using errcode = 'P0002';
    end if;
    new.owner_id := v_owner;
  elsif new.owner_id is null then
    raise exception 'owner_required' using errcode = '23502';
  end if;

  if new.baby_id is null then
    v_at := coalesce((j->>'recorded_at')::timestamptz,
                     (j->>'occurred_at')::timestamptz,
                     (j->>'created_at')::timestamptz,
                     now());
    select dp.baby_id into new.baby_id
    from public.detection_periods dp
    where dp.owner_id = new.owner_id
      and dp.starts_at <= v_at
      and (dp.ends_at is null or dp.ends_at > v_at)
    order by dp.starts_at desc
    limit 1;
  end if;
  return new;
end $$;


--
-- Name: generate_feeding_reminders(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.generate_feeding_reminders() RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_rows integer;
begin
  insert into public.events (device_id, baby_id, type, payload, occurred_at, dedupe_key)
  select s.device_id, s.baby_id, 'feeding_reminder',
         jsonb_build_object('schedule_id', s.id, 'time', s.time_of_day),
         now(),
         'feed:' || s.id || ':' || to_char(now() at time zone u.timezone, 'YYYY-MM-DD')
  from public.feeding_schedules s
  join public.users u   on u.id = s.owner_id
  join public.devices d on d.id = s.device_id and d.owner_id = s.owner_id
  where s.enabled
    and extract(isodow from (now() at time zone u.timezone))::int = any (s.days_of_week)
    and ((now() at time zone u.timezone)::time - s.time_of_day)
        between interval '0 minutes' and interval '2 minutes'
  on conflict (dedupe_key) do nothing;
  get diagnostics v_rows = row_count;
  return v_rows;
end $$;


--
-- Name: guard_baby_weight(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.guard_baby_weight() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO ''
    AS $$
begin
  if coalesce(current_setting('cm.weighing', true), '') = 'on' then
    return new;
  end if;
  if tg_op = 'INSERT' then
    new.weight := null;
  elsif new.weight is distinct from old.weight then
    new.weight := old.weight;
  end if;
  return new;
end $$;


--
-- Name: handle_new_user(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.handle_new_user() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
begin
  insert into public.users (id) values (new.id) on conflict (id) do nothing;
  return new;
end $$;


--
-- Name: log_change(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.log_change() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_old   jsonb;
  v_new   jsonb;
  v_owner uuid;
  v_row   text;
begin
  if tg_op = 'DELETE' then
    v_old := to_jsonb(old); v_owner := old.owner_id; v_row := v_old ->> 'id';
  elsif tg_op = 'INSERT' then
    v_new := to_jsonb(new); v_owner := new.owner_id; v_row := v_new ->> 'id';
  else
    -- UPDATE: solo se guardan las columnas que cambiaron.
    v_new := (select coalesce(jsonb_object_agg(e.key, e.value), '{}'::jsonb)
              from jsonb_each(to_jsonb(new)) e
              where to_jsonb(old) -> e.key is distinct from e.value);
    v_old := (select coalesce(jsonb_object_agg(e.key, e.value), '{}'::jsonb)
              from jsonb_each(to_jsonb(old)) e
              where to_jsonb(new) -> e.key is distinct from e.value);
    v_new := v_new - 'updated_at';
    v_old := v_old - 'updated_at';
    if v_new = '{}'::jsonb then
      return new;
    end if;
    v_owner := new.owner_id; v_row := to_jsonb(new) ->> 'id';
  end if;

  insert into public.audit_log (actor, owner_id, table_name, op, row_id, old_data, new_data)
  values (auth.uid(), v_owner, tg_table_name, tg_op, v_row, v_old, v_new);

  if tg_op = 'DELETE' then return old; end if;
  return new;
end $$;


--
-- Name: mark_alerts_read(bigint[]); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mark_alerts_read(p_ids bigint[] DEFAULT NULL::bigint[]) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_rows integer;
begin
  if auth.uid() is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  update public.alerts a
     set read_at = now()
   where a.owner_id = auth.uid()
     and a.read_at is null
     and (p_ids is null or a.id = any (p_ids));
  get diagnostics v_rows = row_count;
  return v_rows;
end $$;


--
-- Name: notify_alert_push(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.notify_alert_push() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_url text;
begin
  if new.severity not in ('warning', 'critical') then
    return new;
  end if;
  select value #>> '{}' into v_url from public.app_config where key = 'push_function_url';
  if v_url is null then
    return new;
  end if;
  perform net.http_post(
    url     := v_url,
    body    := jsonb_build_object('alert_id', new.id),
    headers := '{"Content-Type": "application/json"}'::jsonb
  );
  return new;
exception when others then
  raise warning 'notify_alert_push: %', sqlerrm;
  return new;
end $$;


--
-- Name: provision_device(text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.provision_device(p_kind text, p_serial text) RETURNS TABLE(device_id uuid, claim_code text, device_token text)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_id    uuid;
  v_code  text := upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 16));
  v_token text := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
begin
  insert into public.devices (kind, serial_number) values (p_kind, p_serial) returning id into v_id;
  insert into public.device_secrets (device_id, claim_code_hash, token_hash)
  values (v_id, public.sha256_hex(v_code), public.sha256_hex(v_token));
  return query select v_id, v_code, v_token;
end $$;


--
-- Name: purge_old_data(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.purge_old_data() RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  n_readings int; n_events int; n_alerts int; n_audit int; n_commands int; n_captures int;
begin
  delete from public.readings
   where recorded_at < now() - make_interval(days => public.cfg_int('readings_raw_days', 3));
  get diagnostics n_readings = row_count;

  delete from public.events
   where occurred_at < now() - make_interval(days => public.cfg_int('events_days', 365));
  get diagnostics n_events = row_count;

  delete from public.alerts
   where created_at < now() - make_interval(days => public.cfg_int('alerts_days', 90));
  get diagnostics n_alerts = row_count;

  delete from public.audit_log
   where at < now() - make_interval(days => public.cfg_int('audit_days', 90));
  get diagnostics n_audit = row_count;

  delete from public.commands
   where created_at < now() - make_interval(days => public.cfg_int('commands_days', 30))
     and status in ('done', 'failed', 'expired');
  get diagnostics n_commands = row_count;

  -- El trigger captures_cleanup encola los archivos en storage_cleanup.
  delete from public.captures where expires_at < now();
  get diagnostics n_captures = row_count;

  return jsonb_build_object('readings', n_readings, 'events', n_events, 'alerts', n_alerts,
                            'audit_log', n_audit, 'commands', n_commands, 'captures', n_captures);
end $$;


--
-- Name: purge_user_audit(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.purge_user_audit() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
begin
  delete from public.audit_log where owner_id = old.id;
  return old;
end $$;


--
-- Name: queue_capture_file_cleanup(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.queue_capture_file_cleanup() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
begin
  insert into public.storage_cleanup (bucket, path) values ('captures', old.storage_path);
  return old;
end $$;


--
-- Name: register_push_token(text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.register_push_token(p_token text, p_platform text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
begin
  if auth.uid() is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  if p_platform not in ('android', 'ios')
     or p_token is null or char_length(p_token) not between 20 and 4096 then
    raise exception 'invalid_push_token' using errcode = '22023';
  end if;
  insert into public.push_tokens (owner_id, token, platform)
  values (auth.uid(), p_token, p_platform)
  on conflict (token) do update
    set owner_id = excluded.owner_id,
        platform = excluded.platform,
        last_seen_at = now();
end $$;


--
-- Name: rollup_readings_hourly(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.rollup_readings_hourly(p_hours integer DEFAULT 3) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_rows integer;
begin
  insert into public.readings_hourly
    (owner_id, baby_id, device_id, metric, bucket_start, avg_value, min_value, max_value, samples)
  select r.owner_id, r.baby_id, r.device_id, r.metric,
         date_trunc('hour', r.recorded_at),
         avg(r.value), min(r.value), max(r.value), count(*)
  from public.readings r
  where r.recorded_at >= date_trunc('hour', now() - make_interval(hours => p_hours))
  group by r.owner_id, r.baby_id, r.device_id, r.metric, date_trunc('hour', r.recorded_at)
  on conflict (device_id, metric, bucket_start,
               (coalesce(baby_id, '00000000-0000-0000-0000-000000000000'::uuid)))
  do update set avg_value = excluded.avg_value,
                min_value = excluded.min_value,
                max_value = excluded.max_value,
                samples   = excluded.samples;
  get diagnostics v_rows = row_count;
  return v_rows;
end $$;


--
-- Name: set_capture_expiry(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.set_capture_expiry() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO ''
    AS $$
begin
  new.expires_at := new.created_at + make_interval(days => public.cfg_int('captures_days', 30));
  return new;
end $$;


--
-- Name: set_lights(uuid, boolean, integer, integer, integer, boolean); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.set_lights(p_device_id uuid, p_on boolean, p_brightness integer, p_speed integer, p_minutes integer DEFAULT NULL::integer, p_keep_timer boolean DEFAULT false) RETURNS public.devices
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_row public.devices;
  v_timer jsonb;
begin
  if auth.uid() is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  if p_on is null or p_brightness is null or p_speed is null
     or p_brightness not between 0 and 100 or p_speed not between 0 and 100 then
    raise exception 'invalid_lights_values' using errcode = '22023';
  end if;
  if p_minutes is not null and p_minutes not between 1 and 720 then
    raise exception 'invalid_timer' using errcode = '22023';
  end if;

  select d.* into v_row from public.devices d
   where d.id = p_device_id and d.owner_id = auth.uid() and d.kind = 'lights'
   for update;
  if not found then
    raise exception 'device_not_found' using errcode = 'P0002';
  end if;

  if not p_on then
    v_timer := '{"timer_minutes":null,"ends_at":null}'::jsonb;
  elsif p_keep_timer
        and nullif(v_row.config ->> 'ends_at', '') is not null
        and (v_row.config ->> 'ends_at')::timestamptz > now() then
    v_timer := jsonb_build_object('timer_minutes', v_row.config -> 'timer_minutes',
                                  'ends_at', v_row.config -> 'ends_at');
  else
    v_timer := jsonb_build_object(
      'timer_minutes', p_minutes,
      'ends_at', case when p_minutes is not null
                      then to_jsonb(now() + make_interval(mins => p_minutes)) end);
  end if;

  update public.devices d
     set config = d.config || jsonb_build_object('on', p_on, 'brightness', p_brightness,
                                                 'speed', p_speed) || v_timer
   where d.id = p_device_id
  returning d.* into v_row;

  insert into public.events (device_id, type, description, payload)
  values (p_device_id, 'lights_changed', null,
          jsonb_build_object('on', p_on, 'brightness', p_brightness,
                             'speed', p_speed, 'minutes', p_minutes));
  return v_row;
end $$;


--
-- Name: set_thresholds(uuid, numeric, numeric, numeric, numeric); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.set_thresholds(p_device_id uuid, p_temp_min numeric, p_temp_max numeric, p_hum_min numeric, p_hum_max numeric) RETURNS public.devices
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_row public.devices;
begin
  if auth.uid() is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  if (p_temp_min is not null and p_temp_min not between -20 and 60)
     or (p_temp_max is not null and p_temp_max not between -20 and 60)
     or (p_temp_min is not null and p_temp_max is not null and p_temp_min >= p_temp_max)
     or (p_hum_min is not null and p_hum_min not between 0 and 100)
     or (p_hum_max is not null and p_hum_max not between 0 and 100)
     or (p_hum_min is not null and p_hum_max is not null and p_hum_min >= p_hum_max) then
    raise exception 'invalid_thresholds' using errcode = '22023';
  end if;

  update public.devices d
     set config = jsonb_set(d.config, '{thresholds}', jsonb_build_object(
           'temperature', jsonb_strip_nulls(jsonb_build_object('min', p_temp_min, 'max', p_temp_max)),
           'humidity',    jsonb_strip_nulls(jsonb_build_object('min', p_hum_min,  'max', p_hum_max))),
           true)
   where d.id = p_device_id and d.owner_id = auth.uid() and d.kind = 'cradle'
  returning d.* into v_row;

  if not found then
    raise exception 'device_not_found' using errcode = 'P0002';
  end if;
  return v_row;
end $$;


--
-- Name: set_updated_at(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.set_updated_at() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO ''
    AS $$
begin
  new.updated_at := now();
  return new;
end $$;


--
-- Name: sha256_hex(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sha256_hex(p_text text) RETURNS text
    LANGUAGE sql IMMUTABLE
    SET search_path TO ''
    AS $$
  select encode(sha256(convert_to(p_text, 'utf8')), 'hex')
$$;


--
-- Name: detection_periods; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.detection_periods (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    owner_id uuid DEFAULT auth.uid() NOT NULL,
    baby_id uuid NOT NULL,
    device_id uuid NOT NULL,
    starts_at timestamp with time zone DEFAULT now() NOT NULL,
    ends_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT detection_periods_check CHECK (((ends_at IS NULL) OR (ends_at > starts_at)))
);


--
-- Name: start_detection(uuid, uuid, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.start_detection(p_device_id uuid, p_baby_id uuid, p_minutes integer DEFAULT NULL::integer) RETURNS public.detection_periods
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_uid uuid := auth.uid();
  v_row public.detection_periods;
begin
  if v_uid is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  if not exists (
    select 1 from public.devices d
     where d.id = p_device_id and d.owner_id = v_uid and d.kind = 'mattress'
  ) then
    raise exception 'mattress_not_linked' using errcode = 'P0001';
  end if;

  if not exists (
    select 1 from public.babies b
     where b.id = p_baby_id and b.owner_id = v_uid and b.archived_at is null
  ) then
    raise exception 'baby_not_found' using errcode = 'P0002';
  end if;

  if p_minutes is not null and (p_minutes < 1 or p_minutes > 1440) then
    raise exception 'invalid_duration' using errcode = '22023';
  end if;

  if exists (
    select 1 from public.detection_periods dp
     where dp.owner_id = v_uid
       and dp.starts_at <= now()
       and (dp.ends_at is null or dp.ends_at > now())
  ) then
    raise exception 'detection_already_active' using errcode = 'P0001';
  end if;

  insert into public.detection_periods (owner_id, baby_id, device_id, starts_at, ends_at)
  values (
    v_uid, p_baby_id, p_device_id, now(),
    case when p_minutes is null then null
         else now() + make_interval(mins => p_minutes) end
  )
  returning * into v_row;

  insert into public.events (owner_id, baby_id, device_id, type, description, payload, occurred_at)
  values (
    v_uid, p_baby_id, p_device_id, 'detection_started',
    'Inicio de un periodo de detección',
    jsonb_build_object('period_id', v_row.id, 'minutes', p_minutes),
    v_row.starts_at
  );

  return v_row;
end $$;


--
-- Name: stop_detection(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.stop_detection() RETURNS public.detection_periods
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_uid uuid := auth.uid();
  v_row public.detection_periods;
begin
  if v_uid is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  update public.detection_periods dp
     set ends_at = greatest(now(), dp.starts_at + interval '1 second')
   where dp.id = (
     select p.id from public.detection_periods p
      where p.owner_id = v_uid
        and p.starts_at <= now()
        and (p.ends_at is null or p.ends_at > now())
      order by p.starts_at desc
      limit 1
   )
  returning dp.* into v_row;

  if not found then
    raise exception 'no_active_detection' using errcode = 'P0002';
  end if;

  insert into public.events (owner_id, baby_id, device_id, type, description, payload, occurred_at)
  values (
    v_uid, v_row.baby_id, v_row.device_id, 'detection_ended',
    'Fin de un periodo de detección',
    jsonb_build_object('period_id', v_row.id),
    v_row.ends_at
  );

  return v_row;
end $$;


--
-- Name: unregister_push_token(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.unregister_push_token(p_token text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
begin
  if auth.uid() is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  delete from public.push_tokens where token = p_token and owner_id = auth.uid();
end $$;


--
-- Name: babies; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.babies (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    owner_id uuid DEFAULT auth.uid() NOT NULL,
    name text NOT NULL,
    birth date NOT NULL,
    weight numeric(5,3),
    registered_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    archived_at timestamp with time zone,
    CONSTRAINT babies_birth_check CHECK ((birth <= (CURRENT_DATE + 1))),
    CONSTRAINT babies_name_check CHECK (((char_length(btrim(name)) >= 1) AND (char_length(btrim(name)) <= 50))),
    CONSTRAINT babies_weight_check CHECK (((weight > (0)::numeric) AND (weight <= (30)::numeric)))
);


--
-- Name: weigh_baby(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.weigh_baby(p_baby_id uuid) RETURNS public.babies
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_device public.devices;
  v_weight numeric;
  v_row    public.babies;
begin
  if auth.uid() is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  select d.* into v_device
    from public.devices d
   where d.owner_id = auth.uid() and d.kind = 'mattress'
   order by d.last_seen_at desc nulls last
   limit 1;

  if not found then
    raise exception 'mattress_not_linked' using errcode = 'P0001';
  end if;
  if v_device.last_seen_at is null or v_device.last_seen_at < now() - interval '30 seconds' then
    raise exception 'mattress_offline' using errcode = 'P0001';
  end if;

  v_weight := case jsonb_typeof(v_device.reported_state -> 'weight_kg')
                when 'number' then (v_device.reported_state ->> 'weight_kg')::numeric
              end;
  if v_weight is null or v_weight < 1 or v_weight > 30 then
    raise exception 'no_weight_reading' using errcode = 'P0001';
  end if;

  perform set_config('cm.weighing', 'on', true);
  update public.babies b
     set weight = round(v_weight, 3)
   where b.id = p_baby_id and b.owner_id = auth.uid() and b.archived_at is null
  returning b.* into v_row;
  if not found then
    raise exception 'baby_not_found' using errcode = 'P0002';
  end if;
  perform set_config('cm.weighing', 'off', true);
  return v_row;
end $$;


--
-- Name: alerts; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.alerts (
    id bigint NOT NULL,
    owner_id uuid NOT NULL,
    baby_id uuid,
    device_id uuid,
    event_id bigint,
    type text NOT NULL,
    severity text NOT NULL,
    payload jsonb DEFAULT '{}'::jsonb NOT NULL,
    occurred_at timestamp with time zone DEFAULT now() NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    read_at timestamp with time zone,
    pushed_at timestamp with time zone,
    CONSTRAINT alerts_severity_check CHECK ((severity = ANY (ARRAY['info'::text, 'warning'::text, 'critical'::text])))
);


--
-- Name: alerts_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.alerts ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.alerts_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: app_config; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.app_config (
    key text NOT NULL,
    value jsonb NOT NULL,
    description text
);


--
-- Name: audit_log; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.audit_log (
    id bigint NOT NULL,
    at timestamp with time zone DEFAULT now() NOT NULL,
    actor uuid,
    owner_id uuid,
    table_name text NOT NULL,
    op text NOT NULL,
    row_id text,
    old_data jsonb,
    new_data jsonb,
    CONSTRAINT audit_log_op_check CHECK ((op = ANY (ARRAY['INSERT'::text, 'UPDATE'::text, 'DELETE'::text])))
);


--
-- Name: audit_log_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.audit_log ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.audit_log_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: captures; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.captures (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    owner_id uuid NOT NULL,
    baby_id uuid,
    device_id uuid,
    event_id bigint,
    storage_path text NOT NULL,
    size_bytes bigint DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    expires_at timestamp with time zone DEFAULT (now() + '30 days'::interval) NOT NULL,
    CONSTRAINT captures_size_bytes_check CHECK ((size_bytes >= 0))
);


--
-- Name: commands; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.commands (
    id bigint NOT NULL,
    owner_id uuid DEFAULT auth.uid() NOT NULL,
    device_id uuid NOT NULL,
    command text NOT NULL,
    params jsonb DEFAULT '{}'::jsonb NOT NULL,
    status text DEFAULT 'pending'::text NOT NULL,
    result jsonb,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    sent_at timestamp with time zone,
    finished_at timestamp with time zone,
    expires_at timestamp with time zone DEFAULT (now() + '00:02:00'::interval) NOT NULL,
    CONSTRAINT commands_command_check CHECK ((command ~ '^[a-z][a-z0-9_]{1,40}$'::text)),
    CONSTRAINT commands_params_check CHECK (((jsonb_typeof(params) = 'object'::text) AND (pg_column_size(params) < 4096))),
    CONSTRAINT commands_status_check CHECK ((status = ANY (ARRAY['pending'::text, 'sent'::text, 'done'::text, 'failed'::text, 'expired'::text])))
);


--
-- Name: commands_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.commands ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.commands_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: device_kinds; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.device_kinds (
    code text NOT NULL,
    name text NOT NULL,
    description text,
    default_config jsonb DEFAULT '{}'::jsonb NOT NULL,
    CONSTRAINT device_kinds_code_check CHECK ((code ~ '^[a-z][a-z0-9_]{1,30}$'::text)),
    CONSTRAINT device_kinds_default_config_check CHECK ((jsonb_typeof(default_config) = 'object'::text))
);


--
-- Name: device_secrets; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.device_secrets (
    device_id uuid NOT NULL,
    claim_code_hash text,
    token_hash text NOT NULL
);


--
-- Name: event_types; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.event_types (
    code text NOT NULL,
    category text NOT NULL,
    alert_severity text,
    description text,
    CONSTRAINT event_types_alert_severity_check CHECK ((alert_severity = ANY (ARRAY['info'::text, 'warning'::text, 'critical'::text]))),
    CONSTRAINT event_types_category_check CHECK ((category = ANY (ARRAY['mattress'::text, 'environment'::text, 'room'::text, 'feeding'::text, 'toy'::text, 'lights'::text, 'system'::text]))),
    CONSTRAINT event_types_code_check CHECK ((code ~ '^[a-z][a-z0-9_]{1,40}$'::text))
);


--
-- Name: events; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.events (
    id bigint NOT NULL,
    owner_id uuid NOT NULL,
    baby_id uuid,
    device_id uuid,
    type text NOT NULL,
    description text,
    payload jsonb DEFAULT '{}'::jsonb NOT NULL,
    occurred_at timestamp with time zone DEFAULT now() NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    dedupe_key text,
    CONSTRAINT events_description_check CHECK (((description IS NULL) OR (char_length(description) <= 500))),
    CONSTRAINT events_payload_check CHECK (((jsonb_typeof(payload) = 'object'::text) AND (pg_column_size(payload) < 4096)))
);


--
-- Name: events_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.events ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.events_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: feeding_schedules; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.feeding_schedules (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    owner_id uuid DEFAULT auth.uid() NOT NULL,
    device_id uuid NOT NULL,
    baby_id uuid,
    time_of_day time without time zone NOT NULL,
    days_of_week smallint[] DEFAULT '{1,2,3,4,5,6,7}'::smallint[] NOT NULL,
    target_temperature_c numeric(4,1),
    amount numeric(7,2),
    amount_unit text,
    duration_minutes integer,
    enabled boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT feeding_schedules_amount_check CHECK (((amount IS NULL) OR (amount > (0)::numeric))),
    CONSTRAINT feeding_schedules_amount_unit_check CHECK ((amount_unit = ANY (ARRAY['ml'::text, 'g'::text]))),
    CONSTRAINT feeding_schedules_check CHECK (((amount IS NULL) = (amount_unit IS NULL))),
    CONSTRAINT feeding_schedules_days_of_week_check CHECK ((((cardinality(days_of_week) >= 1) AND (cardinality(days_of_week) <= 7)) AND (days_of_week <@ ARRAY[(1)::smallint, (2)::smallint, (3)::smallint, (4)::smallint, (5)::smallint, (6)::smallint, (7)::smallint]))),
    CONSTRAINT feeding_schedules_duration_minutes_check CHECK (((duration_minutes IS NULL) OR ((duration_minutes >= 1) AND (duration_minutes <= 240)))),
    CONSTRAINT feeding_schedules_target_temperature_c_check CHECK (((target_temperature_c IS NULL) OR ((target_temperature_c >= (0)::numeric) AND (target_temperature_c <= (100)::numeric))))
);


--
-- Name: push_tokens; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.push_tokens (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    owner_id uuid NOT NULL,
    token text NOT NULL,
    platform text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    last_seen_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT push_tokens_platform_check CHECK ((platform = ANY (ARRAY['android'::text, 'ios'::text]))),
    CONSTRAINT push_tokens_token_check CHECK (((char_length(token) >= 20) AND (char_length(token) <= 4096)))
);


--
-- Name: readings; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.readings (
    id bigint NOT NULL,
    owner_id uuid NOT NULL,
    baby_id uuid,
    device_id uuid NOT NULL,
    metric text NOT NULL,
    value double precision NOT NULL,
    recorded_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT readings_metric_check CHECK ((metric = ANY (ARRAY['weight'::text, 'temperature'::text, 'humidity'::text, 'bottle_temperature'::text]))),
    CONSTRAINT readings_value_check CHECK (((value > ('-1000000'::integer)::double precision) AND (value < (1000000)::double precision)))
);


--
-- Name: readings_hourly; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.readings_hourly (
    id bigint NOT NULL,
    owner_id uuid NOT NULL,
    baby_id uuid,
    device_id uuid NOT NULL,
    metric text NOT NULL,
    bucket_start timestamp with time zone NOT NULL,
    avg_value double precision NOT NULL,
    min_value double precision NOT NULL,
    max_value double precision NOT NULL,
    samples integer NOT NULL
);


--
-- Name: readings_hourly_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.readings_hourly ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.readings_hourly_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: readings_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.readings ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.readings_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: storage_cleanup; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.storage_cleanup (
    id bigint NOT NULL,
    bucket text NOT NULL,
    path text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: storage_cleanup_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.storage_cleanup ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.storage_cleanup_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: users; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.users (
    id uuid NOT NULL,
    registered_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    name text,
    username text,
    birth date,
    timezone text DEFAULT 'UTC'::text NOT NULL,
    CONSTRAINT users_birth_check CHECK (((birth IS NULL) OR (birth <= (CURRENT_DATE + 1)))),
    CONSTRAINT users_name_check CHECK (((name IS NULL) OR ((char_length(btrim(name)) >= 1) AND (char_length(btrim(name)) <= 80)))),
    CONSTRAINT users_username_check CHECK (((username IS NULL) OR (username ~ '^[a-z0-9_.]{3,30}$'::text)))
);


--
-- Name: alerts alerts_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.alerts
    ADD CONSTRAINT alerts_pkey PRIMARY KEY (id);


--
-- Name: app_config app_config_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.app_config
    ADD CONSTRAINT app_config_pkey PRIMARY KEY (key);


--
-- Name: audit_log audit_log_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.audit_log
    ADD CONSTRAINT audit_log_pkey PRIMARY KEY (id);


--
-- Name: babies babies_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.babies
    ADD CONSTRAINT babies_pkey PRIMARY KEY (id);


--
-- Name: captures captures_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.captures
    ADD CONSTRAINT captures_pkey PRIMARY KEY (id);


--
-- Name: captures captures_storage_path_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.captures
    ADD CONSTRAINT captures_storage_path_key UNIQUE (storage_path);


--
-- Name: commands commands_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.commands
    ADD CONSTRAINT commands_pkey PRIMARY KEY (id);


--
-- Name: detection_periods detection_periods_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.detection_periods
    ADD CONSTRAINT detection_periods_pkey PRIMARY KEY (id);


--
-- Name: device_kinds device_kinds_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.device_kinds
    ADD CONSTRAINT device_kinds_pkey PRIMARY KEY (code);


--
-- Name: device_secrets device_secrets_claim_code_hash_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.device_secrets
    ADD CONSTRAINT device_secrets_claim_code_hash_key UNIQUE (claim_code_hash);


--
-- Name: device_secrets device_secrets_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.device_secrets
    ADD CONSTRAINT device_secrets_pkey PRIMARY KEY (device_id);


--
-- Name: device_secrets device_secrets_token_hash_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.device_secrets
    ADD CONSTRAINT device_secrets_token_hash_key UNIQUE (token_hash);


--
-- Name: devices devices_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.devices
    ADD CONSTRAINT devices_pkey PRIMARY KEY (id);


--
-- Name: devices devices_serial_number_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.devices
    ADD CONSTRAINT devices_serial_number_key UNIQUE (serial_number);


--
-- Name: event_types event_types_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.event_types
    ADD CONSTRAINT event_types_pkey PRIMARY KEY (code);


--
-- Name: events events_dedupe_key_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.events
    ADD CONSTRAINT events_dedupe_key_key UNIQUE (dedupe_key);


--
-- Name: events events_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.events
    ADD CONSTRAINT events_pkey PRIMARY KEY (id);


--
-- Name: feeding_schedules feeding_schedules_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.feeding_schedules
    ADD CONSTRAINT feeding_schedules_pkey PRIMARY KEY (id);


--
-- Name: push_tokens push_tokens_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.push_tokens
    ADD CONSTRAINT push_tokens_pkey PRIMARY KEY (id);


--
-- Name: push_tokens push_tokens_token_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.push_tokens
    ADD CONSTRAINT push_tokens_token_key UNIQUE (token);


--
-- Name: readings_hourly readings_hourly_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.readings_hourly
    ADD CONSTRAINT readings_hourly_pkey PRIMARY KEY (id);


--
-- Name: readings readings_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.readings
    ADD CONSTRAINT readings_pkey PRIMARY KEY (id);


--
-- Name: storage_cleanup storage_cleanup_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.storage_cleanup
    ADD CONSTRAINT storage_cleanup_pkey PRIMARY KEY (id);


--
-- Name: users users_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.users
    ADD CONSTRAINT users_pkey PRIMARY KEY (id);


--
-- Name: users users_username_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.users
    ADD CONSTRAINT users_username_key UNIQUE (username);


--
-- Name: alerts_owner_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX alerts_owner_idx ON public.alerts USING btree (owner_id, created_at DESC);


--
-- Name: alerts_unread_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX alerts_unread_idx ON public.alerts USING btree (owner_id) WHERE (read_at IS NULL);


--
-- Name: audit_at_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX audit_at_idx ON public.audit_log USING btree (at);


--
-- Name: audit_owner_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX audit_owner_idx ON public.audit_log USING btree (owner_id, at DESC);


--
-- Name: babies_owner_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX babies_owner_idx ON public.babies USING btree (owner_id);


--
-- Name: captures_expires_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX captures_expires_idx ON public.captures USING btree (expires_at);


--
-- Name: captures_owner_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX captures_owner_idx ON public.captures USING btree (owner_id, created_at DESC);


--
-- Name: commands_device_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX commands_device_idx ON public.commands USING btree (device_id, status) WHERE (status = ANY (ARRAY['pending'::text, 'sent'::text]));


--
-- Name: commands_owner_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX commands_owner_idx ON public.commands USING btree (owner_id, created_at DESC);


--
-- Name: detection_open_per_device; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX detection_open_per_device ON public.detection_periods USING btree (device_id) WHERE (ends_at IS NULL);


--
-- Name: detection_owner_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX detection_owner_idx ON public.detection_periods USING btree (owner_id, starts_at DESC);


--
-- Name: devices_owner_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX devices_owner_idx ON public.devices USING btree (owner_id);


--
-- Name: events_occurred_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX events_occurred_idx ON public.events USING btree (occurred_at);


--
-- Name: events_owner_baby_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX events_owner_baby_idx ON public.events USING btree (owner_id, baby_id, occurred_at DESC);


--
-- Name: events_owner_type_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX events_owner_type_idx ON public.events USING btree (owner_id, type, occurred_at DESC);


--
-- Name: feeding_device_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX feeding_device_idx ON public.feeding_schedules USING btree (device_id);


--
-- Name: feeding_owner_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX feeding_owner_idx ON public.feeding_schedules USING btree (owner_id);


--
-- Name: push_tokens_owner_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX push_tokens_owner_idx ON public.push_tokens USING btree (owner_id);


--
-- Name: readings_device_metric_time_uq; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX readings_device_metric_time_uq ON public.readings USING btree (device_id, metric, recorded_at);


--
-- Name: readings_hourly_owner_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX readings_hourly_owner_idx ON public.readings_hourly USING btree (owner_id, baby_id, metric, bucket_start DESC);


--
-- Name: readings_hourly_uq; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX readings_hourly_uq ON public.readings_hourly USING btree (device_id, metric, bucket_start, COALESCE(baby_id, '00000000-0000-0000-0000-000000000000'::uuid));


--
-- Name: readings_owner_baby_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX readings_owner_baby_idx ON public.readings USING btree (owner_id, baby_id, metric, recorded_at DESC);


--
-- Name: readings_recorded_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX readings_recorded_idx ON public.readings USING btree (recorded_at);


--
-- Name: alerts alerts_notify_push; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER alerts_notify_push AFTER INSERT ON public.alerts FOR EACH ROW EXECUTE FUNCTION public.notify_alert_push();


--
-- Name: babies audit_babies; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_babies AFTER INSERT OR DELETE OR UPDATE ON public.babies FOR EACH ROW EXECUTE FUNCTION public.log_change();


--
-- Name: commands audit_commands; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_commands AFTER INSERT ON public.commands FOR EACH ROW EXECUTE FUNCTION public.log_change();


--
-- Name: detection_periods audit_detection; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_detection AFTER INSERT OR DELETE OR UPDATE ON public.detection_periods FOR EACH ROW EXECUTE FUNCTION public.log_change();


--
-- Name: devices audit_devices; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_devices AFTER UPDATE OF name, config ON public.devices FOR EACH ROW EXECUTE FUNCTION public.log_change();


--
-- Name: feeding_schedules audit_feeding; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_feeding AFTER INSERT OR DELETE OR UPDATE ON public.feeding_schedules FOR EACH ROW EXECUTE FUNCTION public.log_change();


--
-- Name: babies babies_updated_at; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER babies_updated_at BEFORE UPDATE ON public.babies FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();


--
-- Name: captures captures_cleanup; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER captures_cleanup BEFORE DELETE ON public.captures FOR EACH ROW EXECUTE FUNCTION public.queue_capture_file_cleanup();


--
-- Name: captures captures_fill_context; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER captures_fill_context BEFORE INSERT ON public.captures FOR EACH ROW EXECUTE FUNCTION public.fill_device_context();


--
-- Name: captures captures_quota; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER captures_quota AFTER INSERT ON public.captures FOR EACH ROW EXECUTE FUNCTION public.enforce_capture_quota();


--
-- Name: captures captures_set_expiry; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER captures_set_expiry BEFORE INSERT ON public.captures FOR EACH ROW EXECUTE FUNCTION public.set_capture_expiry();


--
-- Name: commands commands_enforce_refs; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER commands_enforce_refs BEFORE INSERT OR UPDATE ON public.commands FOR EACH ROW EXECUTE FUNCTION public.enforce_ref_owner();


--
-- Name: detection_periods detection_enforce_refs; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER detection_enforce_refs BEFORE INSERT OR UPDATE ON public.detection_periods FOR EACH ROW EXECUTE FUNCTION public.enforce_ref_owner();


--
-- Name: detection_periods detection_overlap; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER detection_overlap BEFORE INSERT OR UPDATE ON public.detection_periods FOR EACH ROW EXECUTE FUNCTION public.detection_no_overlap();


--
-- Name: devices devices_bump_config; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER devices_bump_config BEFORE UPDATE ON public.devices FOR EACH ROW EXECUTE FUNCTION public.bump_config_version();


--
-- Name: devices devices_updated_at; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER devices_updated_at BEFORE UPDATE ON public.devices FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();


--
-- Name: events events_create_alert; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER events_create_alert AFTER INSERT ON public.events FOR EACH ROW EXECUTE FUNCTION public.create_alert_from_event();


--
-- Name: events events_fill_context; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER events_fill_context BEFORE INSERT ON public.events FOR EACH ROW EXECUTE FUNCTION public.fill_device_context();


--
-- Name: feeding_schedules feeding_enforce_refs; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER feeding_enforce_refs BEFORE INSERT OR UPDATE ON public.feeding_schedules FOR EACH ROW EXECUTE FUNCTION public.enforce_ref_owner();


--
-- Name: feeding_schedules feeding_updated_at; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER feeding_updated_at BEFORE UPDATE ON public.feeding_schedules FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();


--
-- Name: babies guard_baby_weight; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER guard_baby_weight BEFORE INSERT OR UPDATE ON public.babies FOR EACH ROW EXECUTE FUNCTION public.guard_baby_weight();


--
-- Name: readings readings_fill_context; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER readings_fill_context BEFORE INSERT ON public.readings FOR EACH ROW EXECUTE FUNCTION public.fill_device_context();


--
-- Name: readings readings_thresholds; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER readings_thresholds AFTER INSERT ON public.readings FOR EACH ROW WHEN ((new.metric = ANY (ARRAY['temperature'::text, 'humidity'::text]))) EXECUTE FUNCTION public.evaluate_thresholds();


--
-- Name: users users_purge_audit; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER users_purge_audit AFTER DELETE ON public.users FOR EACH ROW EXECUTE FUNCTION public.purge_user_audit();


--
-- Name: users users_updated_at; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER users_updated_at BEFORE UPDATE ON public.users FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();


--
-- Name: alerts alerts_baby_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.alerts
    ADD CONSTRAINT alerts_baby_id_fkey FOREIGN KEY (baby_id) REFERENCES public.babies(id) ON DELETE CASCADE;


--
-- Name: alerts alerts_device_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.alerts
    ADD CONSTRAINT alerts_device_id_fkey FOREIGN KEY (device_id) REFERENCES public.devices(id) ON DELETE SET NULL;


--
-- Name: alerts alerts_event_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.alerts
    ADD CONSTRAINT alerts_event_id_fkey FOREIGN KEY (event_id) REFERENCES public.events(id) ON DELETE SET NULL;


--
-- Name: alerts alerts_owner_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.alerts
    ADD CONSTRAINT alerts_owner_id_fkey FOREIGN KEY (owner_id) REFERENCES public.users(id) ON DELETE CASCADE;


--
-- Name: alerts alerts_type_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.alerts
    ADD CONSTRAINT alerts_type_fkey FOREIGN KEY (type) REFERENCES public.event_types(code);


--
-- Name: babies babies_owner_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.babies
    ADD CONSTRAINT babies_owner_id_fkey FOREIGN KEY (owner_id) REFERENCES public.users(id) ON DELETE CASCADE;


--
-- Name: captures captures_baby_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.captures
    ADD CONSTRAINT captures_baby_id_fkey FOREIGN KEY (baby_id) REFERENCES public.babies(id) ON DELETE CASCADE;


--
-- Name: captures captures_device_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.captures
    ADD CONSTRAINT captures_device_id_fkey FOREIGN KEY (device_id) REFERENCES public.devices(id) ON DELETE SET NULL;


--
-- Name: captures captures_event_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.captures
    ADD CONSTRAINT captures_event_id_fkey FOREIGN KEY (event_id) REFERENCES public.events(id) ON DELETE SET NULL;


--
-- Name: captures captures_owner_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.captures
    ADD CONSTRAINT captures_owner_id_fkey FOREIGN KEY (owner_id) REFERENCES public.users(id) ON DELETE CASCADE;


--
-- Name: commands commands_device_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.commands
    ADD CONSTRAINT commands_device_id_fkey FOREIGN KEY (device_id) REFERENCES public.devices(id) ON DELETE CASCADE;


--
-- Name: commands commands_owner_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.commands
    ADD CONSTRAINT commands_owner_id_fkey FOREIGN KEY (owner_id) REFERENCES public.users(id) ON DELETE CASCADE;


--
-- Name: detection_periods detection_periods_baby_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.detection_periods
    ADD CONSTRAINT detection_periods_baby_id_fkey FOREIGN KEY (baby_id) REFERENCES public.babies(id) ON DELETE CASCADE;


--
-- Name: detection_periods detection_periods_device_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.detection_periods
    ADD CONSTRAINT detection_periods_device_id_fkey FOREIGN KEY (device_id) REFERENCES public.devices(id) ON DELETE CASCADE;


--
-- Name: detection_periods detection_periods_owner_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.detection_periods
    ADD CONSTRAINT detection_periods_owner_id_fkey FOREIGN KEY (owner_id) REFERENCES public.users(id) ON DELETE CASCADE;


--
-- Name: device_secrets device_secrets_device_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.device_secrets
    ADD CONSTRAINT device_secrets_device_id_fkey FOREIGN KEY (device_id) REFERENCES public.devices(id) ON DELETE CASCADE;


--
-- Name: devices devices_kind_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.devices
    ADD CONSTRAINT devices_kind_fkey FOREIGN KEY (kind) REFERENCES public.device_kinds(code);


--
-- Name: devices devices_owner_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.devices
    ADD CONSTRAINT devices_owner_id_fkey FOREIGN KEY (owner_id) REFERENCES public.users(id) ON DELETE SET NULL;


--
-- Name: events events_baby_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.events
    ADD CONSTRAINT events_baby_id_fkey FOREIGN KEY (baby_id) REFERENCES public.babies(id) ON DELETE CASCADE;


--
-- Name: events events_device_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.events
    ADD CONSTRAINT events_device_id_fkey FOREIGN KEY (device_id) REFERENCES public.devices(id) ON DELETE SET NULL;


--
-- Name: events events_owner_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.events
    ADD CONSTRAINT events_owner_id_fkey FOREIGN KEY (owner_id) REFERENCES public.users(id) ON DELETE CASCADE;


--
-- Name: events events_type_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.events
    ADD CONSTRAINT events_type_fkey FOREIGN KEY (type) REFERENCES public.event_types(code);


--
-- Name: feeding_schedules feeding_schedules_baby_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.feeding_schedules
    ADD CONSTRAINT feeding_schedules_baby_id_fkey FOREIGN KEY (baby_id) REFERENCES public.babies(id) ON DELETE CASCADE;


--
-- Name: feeding_schedules feeding_schedules_device_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.feeding_schedules
    ADD CONSTRAINT feeding_schedules_device_id_fkey FOREIGN KEY (device_id) REFERENCES public.devices(id) ON DELETE CASCADE;


--
-- Name: feeding_schedules feeding_schedules_owner_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.feeding_schedules
    ADD CONSTRAINT feeding_schedules_owner_id_fkey FOREIGN KEY (owner_id) REFERENCES public.users(id) ON DELETE CASCADE;


--
-- Name: push_tokens push_tokens_owner_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.push_tokens
    ADD CONSTRAINT push_tokens_owner_id_fkey FOREIGN KEY (owner_id) REFERENCES public.users(id) ON DELETE CASCADE;


--
-- Name: readings readings_baby_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.readings
    ADD CONSTRAINT readings_baby_id_fkey FOREIGN KEY (baby_id) REFERENCES public.babies(id) ON DELETE CASCADE;


--
-- Name: readings readings_device_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.readings
    ADD CONSTRAINT readings_device_id_fkey FOREIGN KEY (device_id) REFERENCES public.devices(id) ON DELETE CASCADE;


--
-- Name: readings_hourly readings_hourly_baby_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.readings_hourly
    ADD CONSTRAINT readings_hourly_baby_id_fkey FOREIGN KEY (baby_id) REFERENCES public.babies(id) ON DELETE CASCADE;


--
-- Name: readings_hourly readings_hourly_device_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.readings_hourly
    ADD CONSTRAINT readings_hourly_device_id_fkey FOREIGN KEY (device_id) REFERENCES public.devices(id) ON DELETE CASCADE;


--
-- Name: readings_hourly readings_hourly_owner_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.readings_hourly
    ADD CONSTRAINT readings_hourly_owner_id_fkey FOREIGN KEY (owner_id) REFERENCES public.users(id) ON DELETE CASCADE;


--
-- Name: readings readings_owner_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.readings
    ADD CONSTRAINT readings_owner_id_fkey FOREIGN KEY (owner_id) REFERENCES public.users(id) ON DELETE CASCADE;


--
-- Name: users users_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.users
    ADD CONSTRAINT users_id_fkey FOREIGN KEY (id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: alerts; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.alerts ENABLE ROW LEVEL SECURITY;

--
-- Name: alerts alerts_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY alerts_delete ON public.alerts FOR DELETE TO authenticated USING ((owner_id = ( SELECT auth.uid() AS uid)));


--
-- Name: alerts alerts_select; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY alerts_select ON public.alerts FOR SELECT TO authenticated USING ((owner_id = ( SELECT auth.uid() AS uid)));


--
-- Name: alerts alerts_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY alerts_update ON public.alerts FOR UPDATE TO authenticated USING ((owner_id = ( SELECT auth.uid() AS uid))) WITH CHECK ((owner_id = ( SELECT auth.uid() AS uid)));


--
-- Name: app_config; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.app_config ENABLE ROW LEVEL SECURITY;

--
-- Name: audit_log; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.audit_log ENABLE ROW LEVEL SECURITY;

--
-- Name: audit_log audit_select; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY audit_select ON public.audit_log FOR SELECT TO authenticated USING ((owner_id = ( SELECT auth.uid() AS uid)));


--
-- Name: babies; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.babies ENABLE ROW LEVEL SECURITY;

--
-- Name: babies babies_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY babies_delete ON public.babies FOR DELETE TO authenticated USING ((owner_id = ( SELECT auth.uid() AS uid)));


--
-- Name: babies babies_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY babies_insert ON public.babies FOR INSERT TO authenticated WITH CHECK ((owner_id = ( SELECT auth.uid() AS uid)));


--
-- Name: babies babies_select; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY babies_select ON public.babies FOR SELECT TO authenticated USING ((owner_id = ( SELECT auth.uid() AS uid)));


--
-- Name: babies babies_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY babies_update ON public.babies FOR UPDATE TO authenticated USING ((owner_id = ( SELECT auth.uid() AS uid))) WITH CHECK ((owner_id = ( SELECT auth.uid() AS uid)));


--
-- Name: captures; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.captures ENABLE ROW LEVEL SECURITY;

--
-- Name: captures captures_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY captures_delete ON public.captures FOR DELETE TO authenticated USING ((owner_id = ( SELECT auth.uid() AS uid)));


--
-- Name: captures captures_select; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY captures_select ON public.captures FOR SELECT TO authenticated USING ((owner_id = ( SELECT auth.uid() AS uid)));


--
-- Name: commands; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.commands ENABLE ROW LEVEL SECURITY;

--
-- Name: commands commands_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY commands_insert ON public.commands FOR INSERT TO authenticated WITH CHECK (((owner_id = ( SELECT auth.uid() AS uid)) AND (status = 'pending'::text)));


--
-- Name: commands commands_select; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY commands_select ON public.commands FOR SELECT TO authenticated USING ((owner_id = ( SELECT auth.uid() AS uid)));


--
-- Name: detection_periods; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.detection_periods ENABLE ROW LEVEL SECURITY;

--
-- Name: detection_periods detection_select; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY detection_select ON public.detection_periods FOR SELECT TO authenticated USING ((owner_id = ( SELECT auth.uid() AS uid)));


--
-- Name: device_kinds; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.device_kinds ENABLE ROW LEVEL SECURITY;

--
-- Name: device_kinds device_kinds_select; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY device_kinds_select ON public.device_kinds FOR SELECT TO authenticated USING (true);


--
-- Name: device_secrets; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.device_secrets ENABLE ROW LEVEL SECURITY;

--
-- Name: devices; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.devices ENABLE ROW LEVEL SECURITY;

--
-- Name: devices devices_select; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY devices_select ON public.devices FOR SELECT TO authenticated USING ((owner_id = ( SELECT auth.uid() AS uid)));


--
-- Name: devices devices_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY devices_update ON public.devices FOR UPDATE TO authenticated USING ((owner_id = ( SELECT auth.uid() AS uid))) WITH CHECK ((owner_id = ( SELECT auth.uid() AS uid)));


--
-- Name: event_types; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.event_types ENABLE ROW LEVEL SECURITY;

--
-- Name: event_types event_types_select; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY event_types_select ON public.event_types FOR SELECT TO authenticated USING (true);


--
-- Name: events; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.events ENABLE ROW LEVEL SECURITY;

--
-- Name: events events_select; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY events_select ON public.events FOR SELECT TO authenticated USING ((owner_id = ( SELECT auth.uid() AS uid)));


--
-- Name: feeding_schedules feeding_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY feeding_delete ON public.feeding_schedules FOR DELETE TO authenticated USING ((owner_id = ( SELECT auth.uid() AS uid)));


--
-- Name: feeding_schedules feeding_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY feeding_insert ON public.feeding_schedules FOR INSERT TO authenticated WITH CHECK ((owner_id = ( SELECT auth.uid() AS uid)));


--
-- Name: feeding_schedules; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.feeding_schedules ENABLE ROW LEVEL SECURITY;

--
-- Name: feeding_schedules feeding_select; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY feeding_select ON public.feeding_schedules FOR SELECT TO authenticated USING ((owner_id = ( SELECT auth.uid() AS uid)));


--
-- Name: feeding_schedules feeding_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY feeding_update ON public.feeding_schedules FOR UPDATE TO authenticated USING ((owner_id = ( SELECT auth.uid() AS uid))) WITH CHECK ((owner_id = ( SELECT auth.uid() AS uid)));


--
-- Name: push_tokens; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.push_tokens ENABLE ROW LEVEL SECURITY;

--
-- Name: push_tokens push_tokens_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY push_tokens_delete ON public.push_tokens FOR DELETE TO authenticated USING ((owner_id = ( SELECT auth.uid() AS uid)));


--
-- Name: push_tokens push_tokens_select; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY push_tokens_select ON public.push_tokens FOR SELECT TO authenticated USING ((owner_id = ( SELECT auth.uid() AS uid)));


--
-- Name: readings; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.readings ENABLE ROW LEVEL SECURITY;

--
-- Name: readings_hourly; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.readings_hourly ENABLE ROW LEVEL SECURITY;

--
-- Name: readings_hourly readings_hourly_select; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY readings_hourly_select ON public.readings_hourly FOR SELECT TO authenticated USING ((owner_id = ( SELECT auth.uid() AS uid)));


--
-- Name: readings readings_select; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY readings_select ON public.readings FOR SELECT TO authenticated USING ((owner_id = ( SELECT auth.uid() AS uid)));


--
-- Name: storage_cleanup; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.storage_cleanup ENABLE ROW LEVEL SECURITY;

--
-- Name: users; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.users ENABLE ROW LEVEL SECURITY;

--
-- Name: users users_select_own; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY users_select_own ON public.users FOR SELECT TO authenticated USING ((id = ( SELECT auth.uid() AS uid)));


--
-- Name: users users_update_own; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY users_update_own ON public.users FOR UPDATE TO authenticated USING ((id = ( SELECT auth.uid() AS uid))) WITH CHECK ((id = ( SELECT auth.uid() AS uid)));


--
-- Name: SCHEMA public; Type: ACL; Schema: -; Owner: -
--

REVOKE USAGE ON SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO anon;
GRANT USAGE ON SCHEMA public TO authenticated;
GRANT ALL ON SCHEMA public TO service_role;


--
-- Name: FUNCTION authenticate_device(p_token text); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.authenticate_device(p_token text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.authenticate_device(p_token text) TO service_role;


--
-- Name: FUNCTION bump_config_version(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.bump_config_version() FROM PUBLIC;
GRANT ALL ON FUNCTION public.bump_config_version() TO service_role;


--
-- Name: FUNCTION cfg_bigint(p_key text, p_default bigint); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.cfg_bigint(p_key text, p_default bigint) FROM PUBLIC;
GRANT ALL ON FUNCTION public.cfg_bigint(p_key text, p_default bigint) TO service_role;


--
-- Name: FUNCTION cfg_int(p_key text, p_default integer); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.cfg_int(p_key text, p_default integer) FROM PUBLIC;
GRANT ALL ON FUNCTION public.cfg_int(p_key text, p_default integer) TO service_role;


--
-- Name: TABLE devices; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT ON TABLE public.devices TO authenticated;
GRANT ALL ON TABLE public.devices TO service_role;


--
-- Name: FUNCTION claim_device(p_code text, p_name text); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.claim_device(p_code text, p_name text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.claim_device(p_code text, p_name text) TO authenticated;
GRANT ALL ON FUNCTION public.claim_device(p_code text, p_name text) TO service_role;


--
-- Name: FUNCTION close_expired_detections(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.close_expired_detections() FROM PUBLIC;
GRANT ALL ON FUNCTION public.close_expired_detections() TO service_role;


--
-- Name: FUNCTION create_alert_from_event(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.create_alert_from_event() FROM PUBLIC;
GRANT ALL ON FUNCTION public.create_alert_from_event() TO service_role;


--
-- Name: FUNCTION detection_no_overlap(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.detection_no_overlap() FROM PUBLIC;
GRANT ALL ON FUNCTION public.detection_no_overlap() TO service_role;


--
-- Name: FUNCTION device_ack_command(p_device_id uuid, p_command_id bigint, p_status text, p_result jsonb); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.device_ack_command(p_device_id uuid, p_command_id bigint, p_status text, p_result jsonb) FROM PUBLIC;
GRANT ALL ON FUNCTION public.device_ack_command(p_device_id uuid, p_command_id bigint, p_status text, p_result jsonb) TO service_role;


--
-- Name: FUNCTION device_ingest(p_device_id uuid, p_payload jsonb); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.device_ingest(p_device_id uuid, p_payload jsonb) FROM PUBLIC;
GRANT ALL ON FUNCTION public.device_ingest(p_device_id uuid, p_payload jsonb) TO service_role;


--
-- Name: FUNCTION device_poll(p_device_id uuid); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.device_poll(p_device_id uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.device_poll(p_device_id uuid) TO service_role;


--
-- Name: FUNCTION device_register_capture(p_device_id uuid, p_storage_path text, p_size_bytes bigint, p_event_id bigint); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.device_register_capture(p_device_id uuid, p_storage_path text, p_size_bytes bigint, p_event_id bigint) FROM PUBLIC;
GRANT ALL ON FUNCTION public.device_register_capture(p_device_id uuid, p_storage_path text, p_size_bytes bigint, p_event_id bigint) TO service_role;


--
-- Name: FUNCTION enforce_capture_quota(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.enforce_capture_quota() FROM PUBLIC;
GRANT ALL ON FUNCTION public.enforce_capture_quota() TO service_role;


--
-- Name: FUNCTION enforce_ref_owner(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.enforce_ref_owner() FROM PUBLIC;
GRANT ALL ON FUNCTION public.enforce_ref_owner() TO service_role;


--
-- Name: FUNCTION evaluate_thresholds(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.evaluate_thresholds() FROM PUBLIC;
GRANT ALL ON FUNCTION public.evaluate_thresholds() TO service_role;


--
-- Name: FUNCTION expire_commands(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.expire_commands() FROM PUBLIC;
GRANT ALL ON FUNCTION public.expire_commands() TO service_role;


--
-- Name: FUNCTION expire_lights_timers(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.expire_lights_timers() FROM PUBLIC;
GRANT ALL ON FUNCTION public.expire_lights_timers() TO service_role;


--
-- Name: FUNCTION fill_device_context(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.fill_device_context() FROM PUBLIC;
GRANT ALL ON FUNCTION public.fill_device_context() TO service_role;


--
-- Name: FUNCTION generate_feeding_reminders(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.generate_feeding_reminders() FROM PUBLIC;
GRANT ALL ON FUNCTION public.generate_feeding_reminders() TO service_role;


--
-- Name: FUNCTION guard_baby_weight(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.guard_baby_weight() FROM PUBLIC;


--
-- Name: FUNCTION handle_new_user(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.handle_new_user() FROM PUBLIC;
GRANT ALL ON FUNCTION public.handle_new_user() TO service_role;


--
-- Name: FUNCTION log_change(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.log_change() FROM PUBLIC;
GRANT ALL ON FUNCTION public.log_change() TO service_role;


--
-- Name: FUNCTION mark_alerts_read(p_ids bigint[]); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.mark_alerts_read(p_ids bigint[]) FROM PUBLIC;
GRANT ALL ON FUNCTION public.mark_alerts_read(p_ids bigint[]) TO authenticated;
GRANT ALL ON FUNCTION public.mark_alerts_read(p_ids bigint[]) TO service_role;


--
-- Name: FUNCTION notify_alert_push(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.notify_alert_push() FROM PUBLIC;


--
-- Name: FUNCTION provision_device(p_kind text, p_serial text); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.provision_device(p_kind text, p_serial text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.provision_device(p_kind text, p_serial text) TO service_role;


--
-- Name: FUNCTION purge_old_data(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.purge_old_data() FROM PUBLIC;
GRANT ALL ON FUNCTION public.purge_old_data() TO service_role;


--
-- Name: FUNCTION purge_user_audit(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.purge_user_audit() FROM PUBLIC;
GRANT ALL ON FUNCTION public.purge_user_audit() TO service_role;


--
-- Name: FUNCTION queue_capture_file_cleanup(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.queue_capture_file_cleanup() FROM PUBLIC;
GRANT ALL ON FUNCTION public.queue_capture_file_cleanup() TO service_role;


--
-- Name: FUNCTION register_push_token(p_token text, p_platform text); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.register_push_token(p_token text, p_platform text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.register_push_token(p_token text, p_platform text) TO authenticated;
GRANT ALL ON FUNCTION public.register_push_token(p_token text, p_platform text) TO service_role;


--
-- Name: FUNCTION rollup_readings_hourly(p_hours integer); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.rollup_readings_hourly(p_hours integer) FROM PUBLIC;
GRANT ALL ON FUNCTION public.rollup_readings_hourly(p_hours integer) TO service_role;


--
-- Name: FUNCTION set_capture_expiry(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.set_capture_expiry() FROM PUBLIC;
GRANT ALL ON FUNCTION public.set_capture_expiry() TO service_role;


--
-- Name: FUNCTION set_lights(p_device_id uuid, p_on boolean, p_brightness integer, p_speed integer, p_minutes integer, p_keep_timer boolean); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.set_lights(p_device_id uuid, p_on boolean, p_brightness integer, p_speed integer, p_minutes integer, p_keep_timer boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION public.set_lights(p_device_id uuid, p_on boolean, p_brightness integer, p_speed integer, p_minutes integer, p_keep_timer boolean) TO authenticated;
GRANT ALL ON FUNCTION public.set_lights(p_device_id uuid, p_on boolean, p_brightness integer, p_speed integer, p_minutes integer, p_keep_timer boolean) TO service_role;


--
-- Name: FUNCTION set_thresholds(p_device_id uuid, p_temp_min numeric, p_temp_max numeric, p_hum_min numeric, p_hum_max numeric); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.set_thresholds(p_device_id uuid, p_temp_min numeric, p_temp_max numeric, p_hum_min numeric, p_hum_max numeric) FROM PUBLIC;
GRANT ALL ON FUNCTION public.set_thresholds(p_device_id uuid, p_temp_min numeric, p_temp_max numeric, p_hum_min numeric, p_hum_max numeric) TO authenticated;
GRANT ALL ON FUNCTION public.set_thresholds(p_device_id uuid, p_temp_min numeric, p_temp_max numeric, p_hum_min numeric, p_hum_max numeric) TO service_role;


--
-- Name: FUNCTION set_updated_at(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.set_updated_at() FROM PUBLIC;
GRANT ALL ON FUNCTION public.set_updated_at() TO service_role;


--
-- Name: FUNCTION sha256_hex(p_text text); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.sha256_hex(p_text text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.sha256_hex(p_text text) TO service_role;


--
-- Name: TABLE detection_periods; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT ON TABLE public.detection_periods TO authenticated;
GRANT ALL ON TABLE public.detection_periods TO service_role;


--
-- Name: FUNCTION start_detection(p_device_id uuid, p_baby_id uuid, p_minutes integer); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.start_detection(p_device_id uuid, p_baby_id uuid, p_minutes integer) FROM PUBLIC;
GRANT ALL ON FUNCTION public.start_detection(p_device_id uuid, p_baby_id uuid, p_minutes integer) TO authenticated;


--
-- Name: FUNCTION stop_detection(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.stop_detection() FROM PUBLIC;
GRANT ALL ON FUNCTION public.stop_detection() TO authenticated;


--
-- Name: FUNCTION unregister_push_token(p_token text); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.unregister_push_token(p_token text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.unregister_push_token(p_token text) TO authenticated;
GRANT ALL ON FUNCTION public.unregister_push_token(p_token text) TO service_role;


--
-- Name: TABLE babies; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.babies TO authenticated;
GRANT ALL ON TABLE public.babies TO service_role;


--
-- Name: FUNCTION weigh_baby(p_baby_id uuid); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.weigh_baby(p_baby_id uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.weigh_baby(p_baby_id uuid) TO authenticated;
GRANT ALL ON FUNCTION public.weigh_baby(p_baby_id uuid) TO service_role;


--
-- Name: TABLE alerts; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,DELETE ON TABLE public.alerts TO authenticated;
GRANT ALL ON TABLE public.alerts TO service_role;


--
-- Name: COLUMN alerts.read_at; Type: ACL; Schema: public; Owner: -
--

GRANT UPDATE(read_at) ON TABLE public.alerts TO authenticated;


--
-- Name: SEQUENCE alerts_id_seq; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON SEQUENCE public.alerts_id_seq TO service_role;


--
-- Name: TABLE app_config; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.app_config TO service_role;


--
-- Name: TABLE audit_log; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT ON TABLE public.audit_log TO authenticated;
GRANT ALL ON TABLE public.audit_log TO service_role;


--
-- Name: SEQUENCE audit_log_id_seq; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON SEQUENCE public.audit_log_id_seq TO service_role;


--
-- Name: TABLE captures; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,DELETE ON TABLE public.captures TO authenticated;
GRANT ALL ON TABLE public.captures TO service_role;


--
-- Name: TABLE commands; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT ON TABLE public.commands TO authenticated;
GRANT ALL ON TABLE public.commands TO service_role;


--
-- Name: COLUMN commands.device_id; Type: ACL; Schema: public; Owner: -
--

GRANT INSERT(device_id) ON TABLE public.commands TO authenticated;


--
-- Name: COLUMN commands.command; Type: ACL; Schema: public; Owner: -
--

GRANT INSERT(command) ON TABLE public.commands TO authenticated;


--
-- Name: COLUMN commands.params; Type: ACL; Schema: public; Owner: -
--

GRANT INSERT(params) ON TABLE public.commands TO authenticated;


--
-- Name: SEQUENCE commands_id_seq; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON SEQUENCE public.commands_id_seq TO service_role;


--
-- Name: TABLE device_kinds; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT ON TABLE public.device_kinds TO authenticated;
GRANT ALL ON TABLE public.device_kinds TO service_role;


--
-- Name: TABLE device_secrets; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.device_secrets TO service_role;


--
-- Name: TABLE event_types; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT ON TABLE public.event_types TO authenticated;
GRANT ALL ON TABLE public.event_types TO service_role;


--
-- Name: TABLE events; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT ON TABLE public.events TO authenticated;
GRANT ALL ON TABLE public.events TO service_role;


--
-- Name: SEQUENCE events_id_seq; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON SEQUENCE public.events_id_seq TO service_role;


--
-- Name: TABLE feeding_schedules; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.feeding_schedules TO authenticated;
GRANT ALL ON TABLE public.feeding_schedules TO service_role;


--
-- Name: TABLE push_tokens; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,DELETE ON TABLE public.push_tokens TO authenticated;
GRANT ALL ON TABLE public.push_tokens TO service_role;


--
-- Name: TABLE readings; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT ON TABLE public.readings TO authenticated;
GRANT ALL ON TABLE public.readings TO service_role;


--
-- Name: TABLE readings_hourly; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT ON TABLE public.readings_hourly TO authenticated;
GRANT ALL ON TABLE public.readings_hourly TO service_role;


--
-- Name: SEQUENCE readings_hourly_id_seq; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON SEQUENCE public.readings_hourly_id_seq TO service_role;


--
-- Name: SEQUENCE readings_id_seq; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON SEQUENCE public.readings_id_seq TO service_role;


--
-- Name: TABLE storage_cleanup; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON TABLE public.storage_cleanup TO service_role;


--
-- Name: SEQUENCE storage_cleanup_id_seq; Type: ACL; Schema: public; Owner: -
--

GRANT ALL ON SEQUENCE public.storage_cleanup_id_seq TO service_role;


--
-- Name: TABLE users; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT ON TABLE public.users TO authenticated;
GRANT ALL ON TABLE public.users TO service_role;


--
-- Name: COLUMN users.name; Type: ACL; Schema: public; Owner: -
--

GRANT UPDATE(name) ON TABLE public.users TO authenticated;


--
-- Name: COLUMN users.username; Type: ACL; Schema: public; Owner: -
--

GRANT UPDATE(username) ON TABLE public.users TO authenticated;


--
-- Name: COLUMN users.birth; Type: ACL; Schema: public; Owner: -
--

GRANT UPDATE(birth) ON TABLE public.users TO authenticated;


--
-- Name: COLUMN users.timezone; Type: ACL; Schema: public; Owner: -
--

GRANT UPDATE(timezone) ON TABLE public.users TO authenticated;


--
-- PostgreSQL database dump complete
--

\unrestrict JCKMyAPeq8iCrmJ92gZ2NJZehBmUCIHwKvYT9fcutACQci3g8rovKhvsPEitVDR

