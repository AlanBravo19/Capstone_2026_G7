"""Avisos privados independientes de la propiedad del vehículo y del consentimiento para difundir."""
from datetime import datetime, timezone, timedelta
from typing import Literal
from uuid import UUID, uuid4

from fastapi import APIRouter, Depends, Header, Query, HTTPException, Response
from pydantic import BaseModel, Field, field_validator
from ..antifraude import participante, limitar
from ..alertas import entorno
from ..db import obtener_conexion, fila_dict
from ..seguridad import usuario_actual, organizaciones_del_operador
from .colaboracion import rows, bitacora, bloquear_participante, caso_autorizado
from .avance import PLACAS
import re

router=APIRouter(tags=['avisos de testigos'])

class PuntoVial(BaseModel):
    tipo: Literal['encerrona','peligro']
    lat: float = Field(ge=-90, le=90, allow_inf_nan=False)
    lon: float = Field(ge=-180, le=180, allow_inf_nan=False)

class Aviso(BaseModel):
    vial: PuntoVial|None = None
    perspectiva:Literal['pasajero','testigo']
    id_organizacion:int
    observado_en:datetime
    zona:str=Field(min_length=3,max_length=200)
    descripcion:str=Field(min_length=10,max_length=3000)
    patente_observada:str|None=Field(default=None,max_length=16)

    @field_validator('zona','descripcion', mode='before')
    @classmethod
    def recortar(cls,v):
        return v.strip() if isinstance(v,str) else v

    @field_validator('patente_observada')
    @classmethod
    def normalizar(cls,v):
        if not v or not v.strip():return None
        placa=re.sub(r'[ .-]','',v.upper())
        if not any(re.fullmatch(patron,placa) for patron in PLACAS.values()):
            raise ValueError('Indica la patente completa o deja el campo vacío.')
        return placa

    @field_validator('observado_en')
    @classmethod
    def fecha(cls,v):
        if v.tzinfo is None or v>datetime.now(timezone.utc):
            raise ValueError('La hora de observación debe incluir zona horaria y no puede ser futura.')
        return v

@router.post('/avisos-testigo',status_code=201)
def crear(datos:Aviso,response:Response,idempotency_key:UUID=Header(...),usuario=Depends(participante),conn=Depends(obtener_conexion)):
    uid=usuario['id_usuario'];cur=conn.cursor()
    cur.execute('SELECT id_aviso FROM aviso_testigo WHERE id_usuario=%s AND clave_envio=%s',(uid,idempotency_key))
    anterior=cur.fetchone()
    if not anterior:limitar(conn,f'aviso-testigo:{uid}',10)
    bloquear_participante(cur,uid)
    cur.execute('SELECT id_aviso,id_organizacion,perspectiva,observado_en,zona,descripcion,patente_observada,tipo_vial,ST_Y(punto_vial::geometry),ST_X(punto_vial::geometry) FROM aviso_testigo WHERE id_usuario=%s AND clave_envio=%s',(uid,idempotency_key))
    previo=cur.fetchone()
    contenido=(datos.id_organizacion,datos.perspectiva,datos.observado_en,datos.zona,datos.descripcion,datos.patente_observada)
    v=datos.vial
    tipo,lat,lon=(v.tipo,round(v.lat,3),round(v.lon,3)) if v else (None,None,None)
    if previo:
        if tuple(previo[1:])!=contenido+(tipo,lat,lon):raise HTTPException(409,'La clave ya corresponde a otro aviso')
        response.status_code=200
        return {'id_aviso':previo[0]}
    cur.execute("SELECT 1 FROM organizacion WHERE id_organizacion=%s AND estado='activa'",(datos.id_organizacion,))
    if not cur.fetchone():raise HTTPException(422,'Selecciona una organización activa')
    if v and datos.observado_en < datetime.now(timezone.utc)-timedelta(minutes=5):
        raise HTTPException(422,'Este aviso rápido requiere una observación reciente.')
    aid=uuid4()
    cur.execute('''INSERT INTO aviso_testigo(id_aviso,id_usuario,clave_envio,id_organizacion,perspectiva,observado_en,zona,descripcion,patente_observada,tipo_vial,punto_vial,entorno_vial)
                   VALUES(%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,ST_SetSRID(ST_MakePoint(%s,%s),4326)::geography,%s)''',(aid,uid,idempotency_key,*contenido,tipo,lon,lat,entorno() if v else None))
    return {'id_aviso':aid}

class ObservacionVial(BaseModel):
    vial: PuntoVial
    observado_en: datetime


@router.post('/alertas-viales', status_code=201)
def publicar_en_ruta(datos: ObservacionVial, response: Response, idempotency_key: UUID = Header(...),
                     usuario=Depends(participante), conn=Depends(obtener_conexion)):
    uid = usuario['id_usuario']
    cur = conn.cursor()
    bloquear_participante(cur, uid)
    ambiente = entorno()
    tipo = datos.vial.tipo
    lat, lon = round(datos.vial.lat, 3), round(datos.vial.lon, 3)
    cur.execute("""SELECT grupo_vial, tipo_vial, observado_en, ST_Y(punto_vial::geometry), ST_X(punto_vial::geometry)
                   FROM aviso_testigo WHERE id_usuario=%s AND clave_envio=%s""", (uid, idempotency_key))
    previo = cur.fetchone()
    if previo:
        if not previo[0] or tuple(previo[1:]) != (tipo, datos.observado_en, lat, lon):
            raise HTTPException(409, 'Este envío ya corresponde a otro aviso.')
        response.status_code = 200
        return {'id_aviso': previo[0]}
    ahora = datetime.now(timezone.utc)
    if datos.observado_en.tzinfo is None or not ahora-timedelta(minutes=5) <= datos.observado_en <= ahora+timedelta(seconds=5):
        raise HTTPException(422, 'Actualiza la ubicación y registra una observación reciente.')

    cur.execute("""SELECT v.id_organizacion_revision FROM vinculo_vehiculo v
                   JOIN organizacion o ON o.id_organizacion=v.id_organizacion_revision
                   WHERE v.id_usuario=%s AND v.estado='autorizado' AND v.fin IS NULL
                     AND v.vence_revision_en>CURRENT_TIMESTAMP AND o.estado='activa'
                   ORDER BY v.vence_revision_en DESC, v.id_vinculo_vehiculo LIMIT 1 FOR SHARE OF v,o""", (uid,))
    org = cur.fetchone()
    if not org:
        raise HTTPException(403, 'Para publicar en el mapa necesitas un vehículo con verificación vigente.')
    # Serialize the choice of anchor so simultaneous first reports share one marker.
    cur.execute("SELECT pg_advisory_xact_lock(hashtextextended(%s,0))", (f'vial:{ambiente}:{tipo}',))
    cur.execute("""SELECT id_aviso FROM aviso_testigo
                   WHERE grupo_vial=id_aviso AND publicada_vial AND tipo_vial=%s AND entorno_vial=%s
                     AND observado_en>CURRENT_TIMESTAMP-interval '30 minutes'
                     AND ST_DWithin(punto_vial, ST_SetSRID(ST_MakePoint(%s,%s),4326)::geography,300)
                   ORDER BY ST_Distance(punto_vial,ST_SetSRID(ST_MakePoint(%s,%s),4326)::geography),id_aviso LIMIT 1""",
                (tipo, ambiente, lon, lat, lon, lat))
    anchor = cur.fetchone()
    if anchor:
        cur.execute('SELECT 1 FROM aviso_testigo WHERE grupo_vial=%s AND id_usuario=%s',(anchor[0],uid))
        if cur.fetchone():
            raise HTTPException(409, 'Tu aviso ya cuenta en este lugar.')
    cur.execute("""SELECT count(*) FILTER (WHERE recibido_en>CURRENT_TIMESTAMP-interval '30 minutes'), count(*)
                   FROM aviso_testigo WHERE id_usuario=%s AND grupo_vial IS NOT NULL
                     AND recibido_en>CURRENT_TIMESTAMP-interval '24 hours'""", (uid,))
    media_hora, dia = cur.fetchone()
    if dia >= 8:
        raise HTTPException(429, 'Ya enviaste 8 avisos en las últimas 24 horas. Puedes seguir consultando el mapa.')
    if media_hora >= 3:
        raise HTTPException(429, 'Ya enviaste 3 avisos en los últimos 30 minutos. Puedes seguir consultando el mapa.')
    aid = uuid4()
    grupo = anchor[0] if anchor else aid
    cur.execute("""INSERT INTO aviso_testigo (id_aviso,id_usuario,clave_envio,id_organizacion,perspectiva,observado_en,
                    zona,descripcion,tipo_vial,punto_vial,entorno_vial,publicada_vial,grupo_vial)
                   VALUES (%s,%s,%s,%s,'testigo',%s,'Sector del trayecto','Aviso de la comunidad en ruta',
                    %s,ST_SetSRID(ST_MakePoint(%s,%s),4326)::geography,%s,true,%s)""",
                (aid,uid,idempotency_key,org[0],datos.observado_en,tipo,lon,lat,ambiente,grupo))
    return {'id_aviso': grupo}



@router.get('/mis-avisos-testigo')
def propios(usuario=Depends(usuario_actual),conn=Depends(obtener_conexion)):
    cur=conn.cursor()
    cur.execute('SELECT id_aviso,perspectiva,observado_en,zona,estado FROM aviso_testigo WHERE grupo_vial IS NULL AND id_usuario=%s ORDER BY recibido_en DESC LIMIT 100',(usuario['id_usuario'],))
    return rows(cur)

@router.get('/gestion/testigos')
def bandeja(usuario=Depends(usuario_actual),conn=Depends(obtener_conexion)):
    cur=conn.cursor();orgs=organizaciones_del_operador(cur,usuario['id_usuario'])
    if not orgs:raise HTTPException(403,'Se requiere acceso institucional')
    cur.execute('''SELECT a.id_aviso,a.id_organizacion,a.perspectiva,a.observado_en,a.zona,a.descripcion,a.patente_observada,
                          a.estado,a.motivo_revision,c.folio,a.tipo_vial,a.publicada_vial, ST_X(a.punto_vial::geometry) AS lon, ST_Y(a.punto_vial::geometry) AS lat, a.observado_en + interval '30 minutes' AS vence_vial FROM aviso_testigo a LEFT JOIN caso c USING(id_caso)
                   WHERE a.grupo_vial IS NULL AND a.id_organizacion=ANY(%s) ORDER BY (a.estado='pendiente') DESC,a.recibido_en DESC LIMIT 200''',(orgs,))
    return rows(cur)

class Revision(BaseModel):
    decision:Literal['asociado','revisado','descartado','publicar']
    motivo:str=Field(min_length=10,max_length=500)
    id_caso:int|None=None

@router.post('/gestion/testigos/{aid}/revision',status_code=204)
def revisar(aid:UUID,d:Revision,usuario=Depends(usuario_actual),conn=Depends(obtener_conexion)):
    uid=usuario['id_usuario'];cur=conn.cursor();orgs=organizaciones_del_operador(cur,uid)
    cur.execute('SELECT id_usuario,id_organizacion,estado,tipo_vial,observado_en,entorno_vial FROM aviso_testigo WHERE grupo_vial IS NULL AND id_aviso=%s AND id_organizacion=ANY(%s) FOR UPDATE',(aid,orgs))
    row=cur.fetchone()
    if not row or row[0]==uid:raise HTTPException(403,'No puedes revisar este aviso')
    if row[2]!='pendiente':raise HTTPException(409,'El aviso ya fue revisado')
    if len(d.motivo.strip())<10:raise HTTPException(422,'Explica el fundamento de la decisión')
    publicar=d.decision=='publicar'
    if publicar and (row[3] is None or row[5]!=entorno() or row[4]+timedelta(minutes=30)<=datetime.now(timezone.utc)):
        raise HTTPException(409,'Este aviso no está disponible para publicación')
    if d.decision=='asociado':
        if not d.id_caso:raise HTTPException(422,'Selecciona el caso relacionado')
        caso=caso_autorizado(cur,d.id_caso,usuario,operador=True)
        if caso['id_organizacion']!=row[1] or caso['estado']=='cerrado':raise HTTPException(409,'Selecciona un caso abierto de la organización receptora')
        bitacora(cur,d.id_caso,uid,'aviso_testigo',f'Aviso {aid}: {d.motivo.strip()}','interna')
    elif d.id_caso is not None:raise HTTPException(422,'La decisión seleccionada no requiere caso')
    cur.execute('UPDATE aviso_testigo SET publicada_vial=%s,estado=%s,id_caso=%s,motivo_revision=%s,revisado_en=CURRENT_TIMESTAMP,revisado_por=%s WHERE id_aviso=%s',(publicar,'revisado' if publicar else d.decision,d.id_caso,d.motivo.strip(),uid,aid))



@router.get('/alertas-viales')
def alertas_viales(lat:float=Query(ge=-90,le=90),lon:float=Query(ge=-180,le=180), comunidad:bool=False,
                  usuario=Depends(usuario_actual),conn=Depends(obtener_conexion)):
    cur=conn.cursor()
    cur.execute("""WITH cercanos AS (
                 SELECT a.* FROM aviso_testigo a WHERE publicada_vial AND entorno_vial=%s
                 AND ((grupo_vial IS NULL AND estado='revisado') OR (%s AND grupo_vial=id_aviso))
                 AND observado_en > CURRENT_TIMESTAMP - interval '30 minutes'
                 AND ST_DWithin(punto_vial,ST_SetSRID(ST_MakePoint(%s,%s),4326)::geography,15000)
                 ORDER BY observado_en DESC, id_aviso LIMIT 100)
                 SELECT id_aviso,tipo_vial,ST_Y(punto_vial::geometry) AS lat,ST_X(punto_vial::geometry) AS lon,
                   observado_en + interval '30 minutes' AS vence_en,
                   CASE WHEN grupo_vial IS NOT NULL THEN (SELECT count(*) FROM aviso_testigo v
                     WHERE v.grupo_vial=c.id_aviso AND v.publicada_vial) END AS aportes
                 FROM cercanos c ORDER BY observado_en DESC, id_aviso""",(entorno(),comunidad,lon,lat))
    result = rows(cur)
    for row in result:
        if row['aportes'] is None:
            del row['aportes']
    return result


@router.post('/gestion/testigos/{aid}/retirar-alerta',status_code=204)
def retirar_alerta(aid:UUID,usuario=Depends(usuario_actual),conn=Depends(obtener_conexion)):
    cur=conn.cursor()
    orgs=organizaciones_del_operador(cur,usuario['id_usuario'])
    cur.execute('UPDATE aviso_testigo SET publicada_vial=false WHERE id_aviso=%s AND id_organizacion=ANY(%s) AND publicada_vial RETURNING id_aviso',(aid,orgs))
    if not cur.fetchone(): raise HTTPException(404,'No hay una alerta publicada en tu organización')
