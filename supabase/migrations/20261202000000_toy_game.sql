-- Juguete (RF-27 / RF-28, JUG-001 y JUG-002): 3 botones con luz en el mismo
-- Arduino UNO. Se enciende un LED al azar y el bebé presiona su botón.
--
-- Flujo: la app encola en `commands` el comando `play` (params.seconds, 1-1800;
-- 120 por defecto) o `stop` → el puente lo recoge en el poll, manda
-- `TOY,<segundos>` al Arduino y registra `toy_game_started`. Al terminar, el
-- Arduino responde `G,<aciertos>,<fallos>` y el puente registra
-- `toy_game_ended` (payload: hits, misses, played_s; o interrupted si el
-- resultado no llegó). reported_state guarda playing / last_hits / last_misses.
--
-- device_ingest descarta en silencio los eventos cuyo tipo no está en
-- event_types: sin esta migración los eventos del juguete no se guardan.
--
-- Idempotente: si el tipo de módulo o los de evento ya existen, no se cambia nada.

insert into public.device_kinds (code, name, description, default_config)
values ('toy', 'Juguete',
        'Tres botones con luz: el bebé presiona el que se enciende (RF-27, RF-28)',
        '{"seconds": 120}'::jsonb)
on conflict (code) do nothing;

-- Sin severidad: quedan en la actividad, pero no generan alerta ni push.
insert into public.event_types (code, category, alert_severity, description)
values ('toy_game_started', 'toy', null, 'Juego del juguete iniciado'),
       ('toy_game_ended',   'toy', null, 'Juego del juguete terminado')
on conflict (code) do nothing;

-- Después de aplicar, crear el módulo del prototipo (devuelve el código de
-- vinculación y el token para bridge.toml; guárdalos, no se vuelven a mostrar):
--   select * from public.provision_device('toy', 'SN-PROTO-TOY');
--
-- Mientras la app no tenga pantalla del juguete, se puede iniciar un juego a
-- mano en el SQL Editor (ahí auth.uid() es nulo: el dueño sale del módulo, que
-- ya debe estar vinculado; el comando vence a los 2 minutos si el puente no corre):
--   insert into public.commands (owner_id, device_id, command, params)
--   select owner_id, id, 'play', '{"seconds": 60}'
--     from public.devices where serial_number = 'SN-PROTO-TOY';
