from datetime import datetime, timezone
from uuid import uuid4

from test_identidad_mvp import activar


def enviar(client, headers, lat, tipo='encerrona', clave=None, observado=None):
    return client.post('/alertas-viales', headers={**headers, 'Idempotency-Key': clave or str(uuid4())},
                       json={'vial': {'tipo':tipo,'lat':lat,'lon':-72.104},
                             'observado_en': observado or datetime.now(timezone.utc).isoformat()})


def conductor(client, db):
    uid, _, headers, _ = activar(client)
    db("""INSERT INTO vinculo_vehiculo(id_usuario,id_vehiculo,tipo,estado,id_organizacion_revision,revisado_por,revisado_en,motivo_revision,vence_revision_en)
          VALUES (%s,1,'conductor_autorizado','autorizado',1,1,CURRENT_TIMESTAMP,'Prueba local',CURRENT_TIMESTAMP+interval '2 days')""",(uid,))
    return uid, headers


def test_corroboracion_publica_sin_operador(client, db, supervisor_org1):
    uid, h1 = conductor(client,db)
    _, h2 = conductor(client,db)
    _, h3 = conductor(client,db)
    path = '/alertas-viales?lat=-36.605&lon=-72.104'
    now = datetime.now(timezone.utc).isoformat()
    key = str(uuid4())
    a = enviar(client,h1,-36.606,clave=key,observado=now)
    assert a.status_code == 201, a.text
    aid = a.json()['id_aviso']
    assert enviar(client,h1,-36.606,clave=key,observado=now).status_code == 200
    assert enviar(client,h1,-36.650,clave=key,observado=now).status_code == 409
    def feed(query):
        r=client.get(query,headers=h2)
        assert r.status_code==200,r.text
        return [x for x in r.json() if x['id_aviso']==aid]
    assert feed(path)==[]
    for count in (1,2,3):
        if count>1:
            other = enviar(client,h2 if count==2 else h3,-36.605)
            assert other.status_code==201 and other.json()['id_aviso']==aid,other.text
        rows=feed(path+'&comunidad=true')
        assert len(rows)==1 and rows[0]['aportes']==count
        assert set(rows[0])=={'id_aviso','tipo_vial','lat','lon','aportes','vence_en'}
    assert not any(x['id_aviso']==aid for x in client.get('/gestion/testigos',headers=supervisor_org1).json())
    assert enviar(client,h1,-36.605).status_code==409
    assert enviar(client,h1,-36.606,tipo='peligro').json()['id_aviso']!=aid
    assert enviar(client,h1,-36.62).json()['id_aviso']!=aid
    assert enviar(client,h1,-36.68).status_code==429
    assert not feed('/alertas-viales?lat=-33&lon=-71&comunidad=true')
    db("UPDATE aviso_testigo SET observado_en=CURRENT_TIMESTAMP-interval '31 minutes' WHERE id_aviso=%s",(aid,))
    assert feed(path+'&comunidad=true')==[]


def test_elegibilidad_y_cuota_diaria(client, db):
    uid, h, = conductor(client, db)
    _,_,unverified,_=activar(client)
    assert enviar(client,unverified,-35).status_code==403
    db("UPDATE vinculo_vehiculo SET vence_revision_en=CURRENT_TIMESTAMP WHERE id_usuario=%s",(uid,))
    assert enviar(client,h,-35).status_code==403
    db("UPDATE vinculo_vehiculo SET vence_revision_en=CURRENT_TIMESTAMP+interval '1 day' WHERE id_usuario=%s",(uid,))
    for i in range(8):
        r=enviar(client,h,-35-i*.01)
        assert r.status_code==201,r.text
        db("UPDATE aviso_testigo SET recibido_en=CURRENT_TIMESTAMP-interval '2 hours' WHERE id_aviso=%s",(r.json()['id_aviso'],))
    assert enviar(client,h,-35.9).status_code==429
