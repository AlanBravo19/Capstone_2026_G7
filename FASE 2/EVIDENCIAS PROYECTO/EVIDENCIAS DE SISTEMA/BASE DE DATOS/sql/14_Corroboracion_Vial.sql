BEGIN;
SET LOCAL search_path=rutaalerta,public,extensions;
ALTER TABLE aviso_testigo ADD COLUMN IF NOT EXISTS grupo_vial uuid REFERENCES aviso_testigo(id_aviso);
CREATE UNIQUE INDEX IF NOT EXISTS ix_vial_grupo_ciudadano ON aviso_testigo(grupo_vial,id_usuario) WHERE grupo_vial IS NOT NULL;
CREATE INDEX IF NOT EXISTS ix_vial_cuota ON aviso_testigo(id_usuario,recibido_en) WHERE grupo_vial IS NOT NULL;
COMMIT;
