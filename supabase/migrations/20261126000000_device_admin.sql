-- Administración de módulos desde la app (E4 Ampliaciones):
--   * APP-014 / RF-07: "Restablecer valores de fábrica" → reset_device_config.
--   * APP-003 / RF-06: "Desvincular" → unclaim_device.
--
-- Ambas son SECURITY DEFINER y solo actúan sobre módulos del usuario que llama
-- (`devices` no admite UPDATE directo desde la app desde revoke_devices_update).

-- Copia la configuración de fábrica del tipo de módulo (device_kinds) sobre la
-- actual. Solo para los tipos que tienen algo que configurar desde la app.
-- bump_config_version sube la versión y el puente la recibe en el siguiente poll.
create or replace function public.reset_device_config(p_device_id uuid)
returns public.devices
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_row public.devices;
begin
  if auth.uid() is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  update public.devices d
     set config = k.default_config
    from public.device_kinds k
   where d.id = p_device_id
     and d.owner_id = auth.uid()
     and d.kind in ('lights', 'cradle', 'feeder')
     and k.code = d.kind
  returning d.* into v_row;

  if not found then
    raise exception 'device_not_found' using errcode = 'P0002';
  end if;
  return v_row;
end $$;

-- Libera el módulo de la cuenta y revoca su token. El historial (lecturas,
-- eventos, alertas, capturas) se conserva: cada fila guarda su propio owner_id.
--   * Token: se reemplaza el hash por un valor que nunca coincide con un
--     sha256 (prefijo "revoked:"), así el puente recibe 401 de inmediato.
--   * Periodo de detección vigente: se cierra ahora y se registra su
--     `detection_ended` aquí mismo (como stop_detection), mientras el módulo
--     todavía tiene dueño: fill_device_context rechaza eventos de módulos sin
--     dueño.
--   * Comandos pendientes: pasan a `expired`.
--   * La configuración se deja como está (claim_device la reinicia al vincular).
-- Para volver a usar el hardware hay que provisionarlo de nuevo con otro serial
-- (serial_number es único): select * from public.provision_device(...).
create or replace function public.unclaim_device(p_device_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_period public.detection_periods;
begin
  if v_uid is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  perform 1 from public.devices
   where id = p_device_id and owner_id = v_uid
   for update;
  if not found then
    raise exception 'device_not_found' using errcode = 'P0002';
  end if;

  for v_period in
    update public.detection_periods
       set ends_at = now()
     where device_id = p_device_id
       and starts_at < now()
       and (ends_at is null or ends_at > now())
    returning *
  loop
    insert into public.events (owner_id, baby_id, device_id, type, description, payload, occurred_at)
    values (v_uid, v_period.baby_id, v_period.device_id, 'detection_ended',
            'Fin de un periodo de detección (módulo desvinculado)',
            jsonb_build_object('period_id', v_period.id, 'unclaimed', true),
            v_period.ends_at);
  end loop;

  update public.commands
     set status = 'expired', finished_at = now()
   where device_id = p_device_id
     and status in ('pending', 'sent');

  update public.device_secrets
     set token_hash = 'revoked:' || gen_random_uuid()::text,
         claim_code_hash = null
   where device_id = p_device_id;

  update public.devices
     set owner_id = null,
         claimed_at = null
   where id = p_device_id;
end $$;

-- El job cm-close-detections inserta todos los `detection_ended` atrasados en
-- una sola sentencia: si uno fuera de un módulo ya desvinculado, fill_device_context
-- lo rechazaría y el job fallaría para todos. Se limita a módulos con el mismo dueño.
create or replace function public.close_expired_detections()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_rows integer;
begin
  insert into public.events (owner_id, baby_id, device_id, type, description, payload, occurred_at)
  select dp.owner_id, dp.baby_id, dp.device_id, 'detection_ended',
         'Fin de un periodo de detección (terminó su duración)',
         jsonb_build_object('period_id', dp.id, 'automatic', true),
         dp.ends_at
    from public.detection_periods dp
    join public.devices d on d.id = dp.device_id and d.owner_id = dp.owner_id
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

revoke all on function public.reset_device_config(uuid) from public, anon;
revoke all on function public.unclaim_device(uuid) from public, anon;
grant execute on function public.reset_device_config(uuid) to authenticated, service_role;
grant execute on function public.unclaim_device(uuid) to authenticated, service_role;
