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

def _two_users(client):
    users = ['a'+uuid4().hex, 'b'+uuid4().hex]
    headers = []
    for name in users:
        body = {'username': name, 'password': 'demo-password-123'}
        assert client.post('/api/register', json=body).status_code == 201
        headers.append({'Authorization': 'Bearer '+client.post('/api/login', json=body).json()['token']})
    return users, headers

def test_transfer_queues_one_notification(monkeypatch):
    import json, main
    sent = []
    class FakeSQS:
        def send_message(self, **kwargs): sent.append(kwargs)
    monkeypatch.setattr(main, 'sqs', FakeSQS())
    monkeypatch.setattr(main, 'queue_url', 'test-queue')
    with TestClient(app) as client:
        users, headers = _two_users(client)
        assert client.post('/api/transfers', headers=headers[0], json={'recipient': users[1], 'amount': 2500}).status_code == 201
        # a rejected transfer must not queue anything
        assert client.post('/api/transfers', headers=headers[0], json={'recipient': users[1], 'amount': 999999}).status_code == 400
    assert len(sent) == 1 and sent[0]['QueueUrl'] == 'test-queue'
    assert json.loads(sent[0]['MessageBody']) | {'transfer_id': 0} == {'type': 'transfer.completed', 'transfer_id': 0, 'from': users[0], 'to': users[1], 'amount': 2500}

def test_queue_outage_does_not_fail_the_transfer(monkeypatch):
    import main
    class BrokenSQS:
        def send_message(self, **kwargs): raise RuntimeError('SQS is down')
    monkeypatch.setattr(main, 'sqs', BrokenSQS())
    monkeypatch.setattr(main, 'queue_url', 'test-queue')
    with TestClient(app) as client:
        users, headers = _two_users(client)
        assert client.post('/api/transfers', headers=headers[0], json={'recipient': users[1], 'amount': 100}).status_code == 201
        assert client.get('/api/account', headers=headers[0]).json()['balance'] == 99900
