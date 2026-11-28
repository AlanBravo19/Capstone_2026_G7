BEGIN;
SET LOCAL search_path=rutaalerta,public,extensions;
ALTER TABLE aviso_testigo
  ADD COLUMN IF NOT EXISTS tipo_vial text CHECK (tipo_vial IN ('encerrona','peligro')),
  ADD COLUMN IF NOT EXISTS punto_vial geography(Point,4326),
  ADD COLUMN IF NOT EXISTS entorno_vial text CHECK (entorno_vial IN ('operacion','prueba')),
  ADD COLUMN IF NOT EXISTS publicada_vial boolean NOT NULL DEFAULT false;
CREATE INDEX IF NOT EXISTS ix_aviso_vial_publicado ON aviso_testigo USING gist(punto_vial) WHERE publicada_vial;
COMMIT;
