import json
import handler

class FakeSES:
    def __init__(self): self.sent = []
    def send_email(self, **kwargs): self.sent.append(kwargs)

EVENT = {'type': 'transfer.completed', 'transfer_id': 7, 'from': 'alice', 'to': 'bob', 'amount': 2500}

def record(message_id, body):
    return {'messageId': message_id, 'body': body}

def test_email_content_and_addresses():
    ses = FakeSES()
    handler.handle(record('m1', json.dumps(EVENT)), ses, 'me@example.com', 'me@example.com')
    mail = ses.sent[0]
    assert mail['Source'] == 'me@example.com' and mail['Destination'] == {'ToAddresses': ['me@example.com']}
    assert '2,500' in mail['Message']['Subject']['Data'] and 'bob' in mail['Message']['Subject']['Data']
    assert 'Transfer #7' in mail['Message']['Body']['Text']['Data']

def test_only_failed_messages_are_reported_back_to_the_queue(monkeypatch):
    ses = FakeSES()
    monkeypatch.setenv('NOTIFY_EMAIL', 'me@example.com')
    monkeypatch.setattr(handler, 'ses_client', lambda: ses)
    batch = {'Records': [record('bad', 'not json'), record('good', json.dumps(EVENT))]}  # "bad" ends in the dead-letter queue
    result = handler.lambda_handler(batch, None)
    assert result == {'batchItemFailures': [{'itemIdentifier': 'bad'}]} and len(ses.sent) == 1
