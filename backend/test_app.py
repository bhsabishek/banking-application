from uuid import uuid4
from fastapi.testclient import TestClient
from main import app

def test_transfer():
    with TestClient(app) as client:
        assert client.get('/health/live').status_code == 200
        assert client.get('/health/ready').status_code == 200
        users = ['a'+uuid4().hex,'b'+uuid4().hex]
        headers=[]
        for name in users:
            body={'username':name,'password':'demo-password-123'}
            assert client.post('/api/register',json=body).status_code == 201
            token=client.post('/api/login',json=body).json()['token']
            headers.append({'Authorization':'Bearer '+token})
        assert client.post('/api/transfers',headers=headers[0],json={'recipient':users[1],'amount':2500}).status_code == 201
        assert client.get('/api/account',headers=headers[0]).json()['balance']==97500
        assert client.get('/api/account',headers=headers[1]).json()['balance']==102500
        assert client.post('/api/transfers',headers=headers[0],json={'recipient':users[1],'amount':999999}).status_code==400
        assert client.get('/api/transfers',headers=headers[0]).json()[0]['direction']=='sent'
