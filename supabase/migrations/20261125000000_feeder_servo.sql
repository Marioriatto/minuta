-- Alimentación simplificada (RF-25 / APP-006): un servo inclina el biberón.
--
-- La app encola el comando `feed` en `commands` (igual que `buzz` de la cuna;
-- RLS + trigger commands_enforce_refs validan el dueño). El puente lo recoge en
-- el poll, mueve el servo (`SERVO,<ángulo>,<segundos>`) y sube el evento
-- `feeding_started`, que la app ya muestra en la actividad de Inicio.
--
-- Idempotente: si el tipo de módulo o el de evento ya existen (la base inicial
-- preveía alimentación), no se cambia nada.

insert into public.device_kinds (code, name, description, default_config)
values ('feeder', 'Alimentación',
        'Servo que inclina el biberón (RF-25)',
        '{"angle": 90, "seconds": 5}'::jsonb)
on conflict (code) do nothing;

-- Sin severidad: queda en la actividad, pero no genera alerta ni push.
insert into public.event_types (code, category, alert_severity, description)
values ('feeding_started', 'feeding', null, 'Alimentación iniciada')
on conflict (code) do nothing;

-- Después de aplicar, crear el módulo del prototipo (devuelve el código de
-- vinculación y el token para bridge.toml; guárdalos, no se vuelven a mostrar):
--   select * from public.provision_device('feeder', 'SN-PROTO-FEEDER');
