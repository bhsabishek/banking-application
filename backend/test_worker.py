import json
import worker

class FakeSES:
    def __init__(self): self.sent = []
    def send_email(self, **kwargs): self.sent.append(kwargs)

class FakeSQS:
    def __init__(self, messages): self.messages, self.deleted = messages, []
    def receive_message(self, **kwargs): return {'Messages': self.messages}
    def delete_message(self, **kwargs): self.deleted.append(kwargs['ReceiptHandle'])

EVENT = {'type': 'transfer.completed', 'transfer_id': 7, 'from': 'alice', 'to': 'bob', 'amount': 2500}

def test_email_content_and_addresses():
    ses = FakeSES()
    worker.handle({'Body': json.dumps(EVENT)}, ses, 'me@example.com', 'me@example.com')
    mail = ses.sent[0]
    assert mail['Source'] == 'me@example.com' and mail['Destination'] == {'ToAddresses': ['me@example.com']}
    assert '2,500' in mail['Message']['Subject']['Data'] and 'bob' in mail['Message']['Subject']['Data']
    assert 'Transfer #7' in mail['Message']['Body']['Text']['Data']

def test_only_successfully_sent_messages_are_deleted():
    good = {'Body': json.dumps(EVENT), 'ReceiptHandle': 'good'}
    bad = {'Body': 'not json', 'ReceiptHandle': 'bad'}  # stays on the queue and ends in the dead-letter queue
    sqs, ses = FakeSQS([bad, good]), FakeSES()
    worker.poll_once(sqs, 'q', ses, 'me@example.com', 'me@example.com')
    assert sqs.deleted == ['good'] and len(ses.sent) == 1
