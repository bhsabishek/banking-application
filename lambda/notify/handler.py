"""Notification Lambda: SQS invokes it with a batch of transfer events, it emails each one through SES.

No polling loop and no pod: the SQS event source mapping (terraform/notify_lambda.tf) calls lambda_handler.
Partial batch response: only the messages that failed are returned to the queue (and, after 5 failed
receives, moved by SQS to the dead-letter queue); the ones that were emailed are deleted by Lambda.
"""
import json, logging, os
import boto3

log = logging.getLogger()
log.setLevel(logging.INFO)

_ses = None

def ses_client():
    global _ses
    if _ses is None:  # created on first use, so importing this file (tests) needs no AWS region
        _ses = boto3.client('ses')
    return _ses

def build_email(event: dict):
    amount = f"{event['amount']:,}"
    subject = f"NovaBank: {amount} credits sent to {event['to']}"
    body = f"Transfer #{event['transfer_id']} completed.\n\nFrom: {event['from']}\nTo: {event['to']}\nAmount: {amount} credits\n"
    return subject, body

def handle(record: dict, ses, sender: str, recipient: str):
    subject, body = build_email(json.loads(record['body']))
    ses.send_email(Source=sender, Destination={'ToAddresses': [recipient]},
                   Message={'Subject': {'Data': subject}, 'Body': {'Text': {'Data': body}}})

def lambda_handler(event, context):
    address = os.environ['NOTIFY_EMAIL']
    failures = []
    for record in event['Records']:
        try:
            handle(record, ses_client(), address, address)
        except Exception:
            log.exception('email failed for message %s: it goes back to the queue (dead-letter queue after 5 tries)', record['messageId'])
            failures.append({'itemIdentifier': record['messageId']})
    return {'batchItemFailures': failures}
