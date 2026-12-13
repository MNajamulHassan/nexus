-- PostGIS lives in public, so its spatial_ref_sys table is exposed through
-- the REST API with insert/update/delete for anon and authenticated and no
-- RLS. Deleting SRID 4326 would break every distance and zone check.
--
-- NOTE: applied 2026-12-13 but had NO EFFECT. The grants were made by
-- supabase_admin (the table owner); postgres is not the grantor, so
-- Postgres silently skips the revoke. Kept so local files match the remote
-- migration history. The real fix is Supabase support running this as
-- supabase_admin, or moving PostGIS to the extensions schema.
revoke insert, update, delete, truncate on table public.spatial_ref_sys from anon, authenticated;
