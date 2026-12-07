import json, logging, os
from contextlib import asynccontextmanager
from datetime import datetime, timedelta, timezone
import boto3
import jwt
from botocore.config import Config
from pwdlib import PasswordHash
from fastapi import FastAPI, Depends, HTTPException
from fastapi.security import HTTPBearer, HTTPAuthorizationCredentials
from pydantic import BaseModel, Field
from sqlalchemy import create_engine, String, Integer, BigInteger, ForeignKey, DateTime, select, text
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column, Session
from sqlalchemy.exc import IntegrityError

engine = create_engine(os.environ['DATABASE_URL'], pool_pre_ping=True)
secret = os.environ['JWT_SECRET']
if len(secret) < 32:
    raise RuntimeError('JWT_SECRET must be at least 32 characters')
# QUEUE_URL is set only in Kubernetes (IRSA gives the pod short-lived credentials): locally and in CI no event is queued.
queue_url = os.environ.get('QUEUE_URL')
sqs = boto3.client('sqs', config=Config(connect_timeout=2, read_timeout=3, retries={'max_attempts': 2})) if queue_url else None
log = logging.getLogger('uvicorn.error')
passwords = PasswordHash.recommended()
bearer = HTTPBearer()

class Base(DeclarativeBase): pass

class Account(Base):
    __tablename__ = 'accounts'
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    username: Mapped[str] = mapped_column(String(64), unique=True)
    password_hash: Mapped[str] = mapped_column(String(512))
    balance: Mapped[int] = mapped_column(BigInteger, default=100000)

class Transfer(Base):
    __tablename__ = 'transfers'
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    sender: Mapped[int] = mapped_column(ForeignKey('accounts.id'))
    recipient: Mapped[int] = mapped_column(ForeignKey('accounts.id'))
    amount: Mapped[int] = mapped_column(BigInteger)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))

class Credentials(BaseModel):
    username: str = Field(min_length=3, max_length=64, pattern=r'^[a-zA-Z0-9_]+$')
    password: str = Field(min_length=8, max_length=128)

class Payment(BaseModel):
    recipient: str = Field(min_length=3, max_length=64)
    amount: int = Field(gt=0, le=100000000, strict=True)

def queue_transfer_event(event: dict):
    # The transfer is already committed: a queue problem must never fail it.
    # shortcut: if the pod dies or SQS is down right now the notification is lost; upgrade to a transactional outbox table.
    if not sqs: return
    try: sqs.send_message(QueueUrl=queue_url, MessageBody=json.dumps(event))
    except Exception: log.exception('could not queue the transfer notification')

@asynccontextmanager
async def lifespan(app):
    Base.metadata.create_all(engine)
    yield
    engine.dispose()

app = FastAPI(title='NovaBank', lifespan=lifespan)

def db():
    with Session(engine) as session:
        yield session

def identity(auth: HTTPAuthorizationCredentials = Depends(bearer)):
    try:
        return int(jwt.decode(auth.credentials, secret, algorithms=['HS256'], options={'require':['exp','sub']})['sub'])
    except (jwt.InvalidTokenError, ValueError, TypeError):
        raise HTTPException(401, 'Invalid or expired token')

@app.get('/health/live')
def live(): return {'status':'ok'}

@app.get('/health/ready')
def ready(session: Session = Depends(db)):
    try: session.execute(text('SELECT 1'))
    except Exception: raise HTTPException(503, 'Database unavailable')
    return {'status':'ready'}

@app.post('/api/register', status_code=201)
def register(body: Credentials, session: Session = Depends(db)):
    session.add(Account(username=body.username, password_hash=passwords.hash(body.password)))
    try: session.commit()
    except IntegrityError:
        session.rollback()
        raise HTTPException(409, 'Username already exists')
    return {'message':'Account created with 1000 demo credits'}

@app.post('/api/login')
def login(body: Credentials, session: Session = Depends(db)):
    account = session.scalar(select(Account).where(Account.username == body.username))
    if not account or not passwords.verify(body.password, account.password_hash):
        raise HTTPException(401, 'Invalid credentials')
    return {'token':jwt.encode({'sub':str(account.id),'exp':datetime.now(timezone.utc)+timedelta(hours=1)},secret,algorithm='HS256')}

@app.get('/api/account')
def account(uid: int = Depends(identity), session: Session = Depends(db)):
    user = session.get(Account, uid)
    if not user: raise HTTPException(404, 'Account not found')
    return {'username':user.username,'balance':user.balance}

@app.post('/api/transfers', status_code=201)
def transfer(body: Payment, uid: int = Depends(identity), session: Session = Depends(db)):
    target = session.scalar(select(Account.id).where(Account.username == body.recipient))
    if target is None or target == uid: raise HTTPException(400, 'Invalid recipient')
    # Consistent lock order prevents opposite-direction transfer deadlocks.
    rows = session.scalars(select(Account).where(Account.id.in_([uid,target])).order_by(Account.id).with_for_update()).all()
    accounts = {a.id:a for a in rows}
    if len(accounts) != 2: raise HTTPException(404, 'Account missing')
    if accounts[uid].balance < body.amount: raise HTTPException(400, 'Insufficient balance')
    sender_name = accounts[uid].username
    accounts[uid].balance -= body.amount
    accounts[target].balance += body.amount
    record = Transfer(sender=uid,recipient=target,amount=body.amount)
    session.add(record)
    session.commit()
    queue_transfer_event({'type':'transfer.completed','transfer_id':record.id,'from':sender_name,'to':body.recipient,'amount':body.amount})
    return {'message':'Transfer completed'}

@app.get('/api/transfers')
def history(uid: int = Depends(identity), session: Session = Depends(db)):
    rows = session.scalars(select(Transfer).where((Transfer.sender==uid)|(Transfer.recipient==uid)).order_by(Transfer.id.desc()).limit(100)).all()
    return [{'id':r.id,'direction':'sent' if r.sender==uid else 'received','amount':r.amount,'created_at':r.created_at} for r in rows]
