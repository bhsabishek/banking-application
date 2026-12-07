"""Notification worker: reads transfer events from SQS and emails them through SES.

Runs from the same image as the API (command: python worker.py). A message is deleted only after the
email was accepted by SES; on any error it is offered again after the visibility timeout and, after
5 failed tries, SQS moves it to the dead-letter queue.
"""
import json, logging, os, pathlib, time
import boto3
from botocore.config import Config

log = logging.getLogger('worker')

def build_email(event: dict):
    amount = f"{event['amount']:,}"
    subject = f"NovaBank: {amount} credits sent to {event['to']}"
    body = f"Transfer #{event['transfer_id']} completed.\n\nFrom: {event['from']}\nTo: {event['to']}\nAmount: {amount} credits\n"
    return subject, body

def handle(message: dict, ses, sender: str, recipient: str):
    subject, body = build_email(json.loads(message['Body']))
    ses.send_email(Source=sender, Destination={'ToAddresses': [recipient]},
                   Message={'Subject': {'Data': subject}, 'Body': {'Text': {'Data': body}}})

def poll_once(sqs, queue_url: str, ses, sender: str, recipient: str):
    response = sqs.receive_message(QueueUrl=queue_url, MaxNumberOfMessages=10, WaitTimeSeconds=20)
    for message in response.get('Messages', []):
        try:
            handle(message, ses, sender, recipient)
        except Exception:
            log.exception('email failed: the message goes back to the queue (dead-letter queue after 5 tries)')
            continue
        sqs.delete_message(QueueUrl=queue_url, ReceiptHandle=message['ReceiptHandle'])

def main():
    logging.basicConfig(level=logging.INFO, format='%(asctime)s %(levelname)s %(message)s')
    queue_url, address = os.environ['QUEUE_URL'], os.environ['NOTIFY_EMAIL']
    config = Config(retries={'max_attempts': 3})
    sqs, ses = boto3.client('sqs', config=config), boto3.client('ses', config=config)
    log.info('worker started')
    while True:
        pathlib.Path('/tmp/alive').touch()  # the Kubernetes liveness probe checks this file's age
        try:
            poll_once(sqs, queue_url, ses, address, address)
        except Exception:
            log.exception('could not read the queue')
            time.sleep(5)

if __name__ == '__main__':
    main()
