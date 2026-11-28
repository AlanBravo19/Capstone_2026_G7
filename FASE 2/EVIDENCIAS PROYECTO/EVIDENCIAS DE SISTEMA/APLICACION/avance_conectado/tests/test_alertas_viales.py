from datetime import datetime, timedelta, timezone
from uuid import uuid4

from test_testigos_equipo import prueba_aviso


def test_difusion_vial_por_revision_territorio_y_vigencia(client, ciudadano, supervisor_org1, operador_org2, db):
    headers = ciudadano['headers']
    key = {**headers, 'Idempotency-Key': str(uuid4())}
    body = {**prueba_aviso(), 'vial': {'tipo': 'encerrona', 'lat': -36.60583, 'lon': -72.10416}}
    feed = '/alertas-viales?lat=-36.60&lon=-72.10'
    def read(url=feed):
        result = client.get(url, headers=headers)
        assert result.status_code == 200, result.text
        return result.json()
    created = client.post('/avisos-testigo', headers=key, json=body)
    assert created.status_code == 201, created.text
    aid = created.json()['id_aviso']
    assert client.post('/avisos-testigo', headers=key, json=body).status_code == 200
    assert client.post('/avisos-testigo', headers=key, json={**body, 'vial': {**body['vial'], 'tipo': 'peligro'}}).status_code == 409
    def contains(rows):
        return any(row['id_aviso'] == aid for row in rows)
    assert not contains(read())
    assert contains(client.get('/gestion/testigos', headers=supervisor_org1).json())
    decision = {'decision': 'publicar', 'motivo': 'Revisión con datos de ensayo'}
    url = f'/gestion/testigos/{aid}/revision'
    assert client.post(url, headers=operador_org2, json=decision).status_code == 403
    assert client.post(url, headers=supervisor_org1, json=decision).status_code == 204
    row = next(r for r in read() if r['id_aviso'] == aid)
    assert set(row) == {'id_aviso', 'lat', 'lon', 'tipo_vial', 'vence_en'}
    assert (row['lat'], row['lon']) == (-36.606, -72.104)
    assert not contains(read('/alertas-viales?lat=-33.45&lon=-70.66'))
    db("UPDATE aviso_testigo SET observado_en=CURRENT_TIMESTAMP - interval '31 minutes' WHERE id_aviso=%s",(aid,))
    assert not contains(read())
    retirar = f'/gestion/testigos/{aid}/retirar-alerta'
    assert client.post(retirar, headers=operador_org2).status_code == 404
    assert client.post(retirar, headers=supervisor_org1).status_code == 204
    db("UPDATE aviso_testigo SET observado_en=CURRENT_TIMESTAMP WHERE id_aviso=%s",(aid,))
    assert not contains(read())


def test_avisos_privados_y_antiguos_no_se_publican(client, ciudadano, supervisor_org1):
    body = prueba_aviso()
    def send(data):
        return client.post('/avisos-testigo',headers={**ciudadano['headers'],'Idempotency-Key':str(uuid4())},json=data)
    aid = send(body).json()['id_aviso']
    assert client.post(f'/gestion/testigos/{aid}/revision',headers=supervisor_org1,
                       json={'decision':'publicar','motivo':'Revisión en pruebas'}).status_code == 409
    stale = (datetime.now(timezone.utc)-timedelta(minutes=6)).isoformat()
    assert send({**body,'vial':{'tipo':'peligro','lat':-36,'lon':-72},'observado_en':stale}).status_code == 422
