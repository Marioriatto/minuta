-- Habitación simplificada (RF-32): foto bajo demanda con la cámara de la PC.
--
-- Flujo: la app encola el comando `snapshot` en `commands` → el puente lo
-- recoge en el poll, toma la foto con OpenCV y la sube con
-- POST /functions/v1/device/capture → la Edge Function la guarda en el bucket
-- privado `captures` (ruta <owner_id>/<device_id>/<epoch_ms>.jpg) y registra la
-- fila con device_register_capture (ya existía, igual que la cuota de 1 GB, la
-- caducidad de 30 días y la cola storage_cleanup).
--
-- Idempotente: se puede aplicar dos veces sin duplicar nada.

insert into public.device_kinds (code, name, description, default_config)
values ('room', 'Habitación', 'Cámara de la PC del puente: fotos bajo demanda (RF-32)', '{}'::jsonb)
on conflict (code) do nothing;

-- Bucket privado: solo JPEG y como máximo 2 MB por foto.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('captures', 'captures', false, 2097152, array['image/jpeg'])
on conflict (id) do update
   set public = false,
       file_size_limit = excluded.file_size_limit,
       allowed_mime_types = excluded.allowed_mime_types;

-- Cada usuario solo puede LEER (y así pedir URLs firmadas de) sus propias fotos:
-- la primera carpeta de la ruta es su owner_id. Subir y borrar lo hace solo la
-- Edge Function / la limpieza con la clave de servicio, que ignora RLS.
drop policy if exists captures_owner_read on storage.objects;
create policy captures_owner_read on storage.objects
  for select to authenticated
  using (
    bucket_id = 'captures'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

-- Después de aplicar, crear el módulo del prototipo (código y token se ven una vez):
--   select * from public.provision_device('room', 'SN-PROTO-ROOM');
