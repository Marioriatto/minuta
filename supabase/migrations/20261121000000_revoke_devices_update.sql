-- Seguridad (RNF de seguridad / RLS): cierra la brecha por la que `authenticated`
-- podía hacer UPDATE directo de devices.config y devices.name sobre sus propias
-- filas, saltándose la validación de set_lights / set_thresholds.
--
-- La app no actualiza `devices` directamente (solo select, Realtime y RPCs), y las
-- funciones SECURITY DEFINER no dependen de estos permisos, así que nada se rompe.
--
-- En PostgreSQL, revocar un privilegio a nivel de tabla revoca también los
-- privilegios de columna correspondientes: esto quita tanto un UPDATE de tabla
-- como los UPDATE (config, name) de columna.

revoke update on table public.devices from anon, authenticated;

-- Comprobación tras aplicar (debe devolver 0 filas):
--   select grantee, column_name
--     from information_schema.column_privileges
--    where table_schema = 'public' and table_name = 'devices'
--      and privilege_type = 'UPDATE' and grantee in ('anon', 'authenticated');
