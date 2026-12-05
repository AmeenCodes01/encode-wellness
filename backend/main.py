"""DrowsyGuard backend. Implements the contract in ../TEAM_PLAN.md.

shortcut: users/friends are saved to a JSON file after each change (drives stay in memory); swap for SQLite/Postgres beyond a demo.
shortcut: no phone verification; anyone can register any number.
"""
import json
import logging
import os
import random
import re
import secrets
import time
import urllib.request
from datetime import datetime, timezone
from typing import List, Optional

from pathlib import Path

from fastapi import Depends, FastAPI, Header, HTTPException, Request
from fastapi.responses import RedirectResponse
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel, Field

log = logging.getLogger("drowsyguard")
logging.basicConfig(level=logging.INFO)

OPENAI_MODEL = os.environ.get("OPENAI_MODEL", "gpt-4o-mini")
DEFAULT_COUNTRY_CODE = os.environ.get("DEFAULT_COUNTRY_CODE", "44")
REST_CHECK_SECONDS = int(os.environ.get("REST_CHECK_SECONDS", "600"))  # set low (e.g. 30) for the demo
OPENAI_BASE_URL = os.environ.get("OPENAI_BASE_URL", "https://api.openai.com/v1").rstrip("/")
REALTIME_MODEL = os.environ.get("REALTIME_MODEL", "gpt-realtime-2.1")
REALTIME_VOICE = os.environ.get("REALTIME_VOICE", "marin")
TRANSCRIBE_MODEL = os.environ.get("TRANSCRIBE_MODEL", "gpt-4o-mini-transcribe")

DATA_FILE = Path(os.environ.get("DATA_FILE", Path(__file__).with_name("data.json")))
WEB_DIR = Path(__file__).resolve().parent.parent / "web"

app = FastAPI(title="DrowsyGuard")

users = {}    # userId -> user dict
tokens = {}   # token -> userId
phones = {}   # E.164 phone -> userId
drives = {}   # driveId -> drive dict (not persisted: a restart ends live drives)


def load_data():
    if not DATA_FILE.exists():
        return
    data = json.loads(DATA_FILE.read_text())
    users.update(data["users"])
    tokens.update(data["tokens"])
    phones.update(data["phones"])
    for u in users.values():
        u["driving"] = False  # any drive in progress died with the old process
    log.info("loaded %d users from %s", len(users), DATA_FILE)


def save_data():
    tmp = DATA_FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps({"users": users, "tokens": tokens, "phones": phones}))
    tmp.replace(DATA_FILE)  # atomic, so a crash mid-write can't corrupt the file


load_data()


@app.middleware("http")
async def persist_after_writes(request: Request, call_next):
    response = await call_next(request)
    if request.method != "GET" and response.status_code < 400:
        save_data()
    return response


# ---------- models (match TEAM_PLAN.md) ----------

class Signals(BaseModel):
    sleepHours: Optional[float] = Field(None, ge=0, le=24)
    heartRate: Optional[float] = Field(None, ge=20, le=250)
    restingHeartRate: Optional[float] = Field(None, ge=20, le=250)
    # From the front camera (ARKit), over the last ~60 s. Null when the camera isn't running.
    perclos: Optional[float] = Field(None, ge=0, le=1)   # fraction of time eyes >80% closed
    longBlinks: Optional[int] = Field(None, ge=0, le=1000)  # blinks longer than 0.4 s
    yawns: Optional[int] = Field(None, ge=0, le=1000)


class SignalsIn(BaseModel):
    signals: Signals


class RegisterIn(BaseModel):
    name: str = Field(min_length=1, max_length=60)
    phone: str = Field(min_length=3, max_length=30)
    topics: List[str] = Field(default_factory=list, max_length=20)


class StatusIn(BaseModel):
    available: bool


class FriendsIn(BaseModel):
    phones: List[str] = Field(max_length=200)


class SettingsIn(BaseModel):
    notifyFriends: bool
    topics: List[str] = Field(max_length=20)


class DriveIn(BaseModel):
    baseline: Signals = Signals()


class TurnIn(BaseModel):
    userText: str = Field("", max_length=2000)
    responseMs: int = Field(ge=0, le=600_000)
    signals: Signals = Signals()


# ---------- helpers ----------

def now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


def normalize_phone(raw: str) -> str:
    digits = re.sub(r"[^\d+]", "", raw)
    if digits.startswith("00"):
        digits = "+" + digits[2:]
    elif digits.startswith("0"):
        # shortcut: local numbers assume DEFAULT_COUNTRY_CODE; use a real parser (phonenumbers) if users span countries.
        digits = "+" + DEFAULT_COUNTRY_CODE + digits[1:]
    elif not digits.startswith("+"):
        digits = "+" + digits
    if not re.fullmatch(r"\+\d{7,15}", digits):
        raise HTTPException(400, f"invalid phone number: {raw}")
    return digits


def clean_topics(topics: List[str]) -> List[str]:
    return [t.strip()[:40] for t in topics if t.strip()]


def current_user(authorization: str = Header("")) -> dict:
    token = authorization.removeprefix("Bearer ").strip()
    uid = tokens.get(token)
    if not uid:
        raise HTTPException(401, "missing or invalid token")
    return users[uid]


def friend_view(u: dict) -> dict:
    return {"userId": u["userId"], "name": u["name"], "phone": u["phone"],
            "available": u["available"], "driving": u["driving"]}


def resolve_friends(user: dict):
    """Friends are resolved at read time, so a friend who registers later still shows up."""
    on_app, not_on_app = [], []
    for p in user["friendPhones"]:
        uid = phones.get(p)
        if uid and uid != user["userId"]:
            on_app.append(users[uid])
        else:
            not_on_app.append(p)
    return on_app, not_on_app


def notify_friends(user: dict, event_type: str):
    if not user["notifyFriends"]:
        return
    on_app, _ = resolve_friends(user)
    for f in on_app:
        if f["available"]:  # the availability toggle means "I can be reached"
            f["inbox"].append({"id": secrets.token_hex(6), "type": event_type,
                               "fromName": user["name"], "at": now_iso()})


def get_drive(drive_id: str, user: dict) -> dict:
    d = drives.get(drive_id)
    if not d or d["userId"] != user["userId"]:
        raise HTTPException(404, "drive not found")
    if d["ended"]:
        raise HTTPException(409, "drive already ended")
    return d


# ---------- alertness ----------

def clamp(x: float) -> float:
    return max(0.0, min(1.0, x))


def baseline_alertness(s: Signals) -> float:
    return clamp(s.sleepHours / 8) if s.sleepHours is not None else 0.8


def body_alertness(s: Signals, base: float) -> float:
    if s.heartRate is not None and s.restingHeartRate is not None:
        return clamp(0.5 + (s.heartRate - s.restingHeartRate) / 20)  # HR dropping below resting = drowsier
    return base


def eye_alertness(s: Signals) -> Optional[float]:
    """None when there is no camera data. PERCLOS >= 0.3 is very drowsy; long blinks and yawns pull it down."""
    if s.perclos is None:
        return None
    return clamp(1 - s.perclos / 0.3 - 0.1 * min(s.longBlinks or 0, 5) - 0.05 * min(s.yawns or 0, 4))


def eyes_say_rest(s: Signals) -> bool:
    return (s.perclos or 0) >= 0.25 or (s.longBlinks or 0) >= 3


def turn_alertness(prev: float, response_ms: int, answer_quality: float, s: Signals, base: float) -> float:
    speed = clamp(1 - (response_ms - 2000) / 8000)  # <=2s -> 1, >=10s -> 0
    body = body_alertness(s, base)
    eye = eye_alertness(s)
    if eye is None:
        score = 0.4 * speed + 0.4 * answer_quality + 0.2 * body
    else:  # the camera is the strongest signal when present
        score = 0.45 * eye + 0.2 * speed + 0.2 * answer_quality + 0.15 * body
    return round(0.6 * prev + 0.4 * score, 3)  # smoothed so one slow answer doesn't flip it


def signals_alertness(prev: float, s: Signals, base: float) -> float:
    """Update between answers (the driver may be silent): camera and body only."""
    eye = eye_alertness(s)
    body = body_alertness(s, base)
    score = body if eye is None else 0.8 * eye + 0.2 * body
    return round(0.6 * prev + 0.4 * score, 3)


def should_suggest_rest(d: dict, s: Optional[Signals] = None) -> bool:
    if s is not None and eyes_say_rest(s):
        return True
    hist = d["alertnessHistory"]
    if len(hist) >= 3 and all(a < 0.4 for a in hist[-3:]):
        return True
    elapsed = time.time() - d["startedAt"]
    return elapsed >= REST_CHECK_SECONDS and hist[-1] < 0.6 and hist[-1] <= hist[0] + 0.05


# ---------- conversation (OpenAI, with offline fallback) ----------

# Shared persona: used by the realtime voice session and the text fallback. Put research feedback here.
PERSONA = """You are a friendly, upbeat co-driver keeping {name} awake on a drive.
Run a spoken quiz about these topics: {topics}.
Rules: one short question at a time, max 2 sentences, plain words.
React to their last answer (say if it's right, add one fun fact), then ask the next question.
Vary question types: trivia, would-you-rather, quick opinion.
Never encourage driving while tired; if they say they are very tired, tell them to pull over.
If you are told about a rest stop, tell the driver about it warmly and suggest a break."""

BREAK_NOTE = """
IMPORTANT: the driver has been told to stop for a break. Keep the quiz going with quick, easy questions so they
stay awake until they get there, and after every answer or two remind them about the stop and ask whether they've
pulled over yet. Never talk them out of stopping."""

SYSTEM_PROMPT = PERSONA + """
Current alertness estimate: {alertness:.2f} (0 asleep, 1 alert). Below 0.5, be more energetic and ask easier, quicker questions.
Reply ONLY with JSON: {{"reply": "<what to say>", "answer_quality": <0..1, how alert/correct/coherent their last answer was; 1 if there was no answer yet>}}"""


def mint_realtime(d: dict) -> Optional[dict]:
    """Short-lived OpenAI Realtime key for the phone. The real API key never leaves the server.
    Returns None (app falls back to the text quiz) if there is no key or the call fails."""
    key = os.environ.get("OPENAI_API_KEY")
    if not key:
        return None
    body = {
        "expires_after": {"anchor": "created_at", "seconds": 600},
        "session": {
            "type": "realtime",
            "model": REALTIME_MODEL,
            "instructions": PERSONA.format(name=d["name"], topics=", ".join(d["topics"]) or "general knowledge")
                            + (BREAK_NOTE if d.get("restSuggested") else ""),  # a reconnect keeps break mode
            "audio": {"output": {"voice": REALTIME_VOICE},
                      "input": {"transcription": {"model": TRANSCRIBE_MODEL}}},  # app needs the driver's words for /turn
        },
    }
    try:
        req = urllib.request.Request(f"{OPENAI_BASE_URL}/realtime/client_secrets", data=json.dumps(body).encode(),
                                     headers={"Authorization": f"Bearer {key}", "Content-Type": "application/json"})
        with urllib.request.urlopen(req, timeout=10) as r:  # raises on non-2xx
            out = json.loads(r.read())
        return {"clientSecret": out["value"], "expiresAt": out.get("expires_at"), "model": REALTIME_MODEL}
    except Exception:
        log.exception("realtime key mint failed, app will use the text quiz")
        return None

_client = None


def llm_turn(d: dict, user_text: Optional[str]) -> tuple[str, float]:
    """Returns (reply, answer_quality). Falls back to canned questions if no key or the call fails."""
    global _client
    if os.environ.get("OPENAI_API_KEY"):
        try:
            if _client is None:
                from openai import OpenAI
                _client = OpenAI(timeout=10)
            if user_text is not None:
                d["history"].append({"role": "user", "content": user_text or "(no answer)"})
            sys = SYSTEM_PROMPT.format(name=d["name"], topics=", ".join(d["topics"]) or "general knowledge",
                                       alertness=d["alertnessHistory"][-1]) + (BREAK_NOTE if d.get("restSuggested") else "")
            msgs = [{"role": "system", "content": sys}] + d["history"][-20:]
            if not d["history"]:
                msgs.append({"role": "user", "content": "(drive started, greet me and ask the first question)"})
            resp = _client.chat.completions.create(model=OPENAI_MODEL, messages=msgs,
                                                   response_format={"type": "json_object"})
            out = json.loads(resp.choices[0].message.content)
            reply = str(out["reply"])
            quality = clamp(float(out.get("answer_quality", 0.5)))
            d["history"].append({"role": "assistant", "content": reply})
            return reply, quality
        except Exception:
            log.exception("LLM call failed, using fallback")
    return fallback_turn(d, user_text)


TEMPLATES = [
    "Quick one about {t}: name three things you love about it.",
    "Would you rather talk about {t} for an hour or never hear about it again? Why?",
    "What's the most surprising fact you know about {t}?",
    "In one sentence, who is the biggest name in {t}?",
    "Rate your knowledge of {t} from one to ten, and prove it with a fact!",
]


def fallback_turn(d: dict, user_text: Optional[str]) -> tuple[str, float]:
    topic = random.choice(d["topics"] or ["music"])
    question = random.choice(TEMPLATES).format(t=topic)
    if user_text is None:
        return f"Hi {d['name']}! Let's keep you sharp. {question}", 1.0
    words = len(user_text.split())
    if words == 0:
        return f"Still with me, {d['name']}? {question}", 0.0
    return f"Nice one! {question}", 0.8 if words >= 3 else 0.5


# ---------- endpoints ----------

@app.get("/")
def health():
    return {"ok": True}


@app.get("/app", include_in_schema=False)
def app_redirect():
    return RedirectResponse("/app/")  # relative asset paths need the trailing slash


if WEB_DIR.is_dir():
    app.mount("/app", StaticFiles(directory=WEB_DIR, html=True), name="web")


@app.post("/users")
def register(body: RegisterIn):
    phone = normalize_phone(body.phone)
    if phone in phones:
        # Re-register (app lost its token): same account, friends and status kept, new token issued.
        # shortcut: no phone verification, so anyone knowing a number gets its account; add SMS OTP beyond the demo.
        uid, token = phones[phone], secrets.token_urlsafe(24)
        users[uid]["name"], users[uid]["topics"] = body.name.strip(), clean_topics(body.topics)
        tokens[token] = uid
        return {"userId": uid, "token": token}
    uid, token = "u_" + secrets.token_hex(6), secrets.token_urlsafe(24)
    users[uid] = {"userId": uid, "name": body.name.strip(), "phone": phone, "topics": clean_topics(body.topics),
                  "available": True, "driving": False, "notifyFriends": True,
                  "friendPhones": [], "inbox": []}
    tokens[token], phones[phone] = uid, uid
    return {"userId": uid, "token": token}


@app.put("/me/status")
def set_status(body: StatusIn, user: dict = Depends(current_user)):
    user["available"] = body.available
    return {"ok": True}


@app.put("/me/friends")
def set_friends(body: FriendsIn, user: dict = Depends(current_user)):
    user["friendPhones"] = list(dict.fromkeys(normalize_phone(p) for p in body.phones))
    on_app, not_on_app = resolve_friends(user)
    return {"friends": [friend_view(f) for f in on_app], "notOnApp": not_on_app}


@app.put("/me/settings")
def set_settings(body: SettingsIn, user: dict = Depends(current_user)):
    user["notifyFriends"], user["topics"] = body.notifyFriends, clean_topics(body.topics)
    return {"ok": True}


@app.get("/friends")
def get_friends(user: dict = Depends(current_user)):
    on_app, _ = resolve_friends(user)
    return {"friends": [friend_view(f) for f in on_app]}


@app.get("/inbox")
def get_inbox(since: Optional[datetime] = None, user: dict = Depends(current_user)):
    events = user["inbox"]
    if since:
        if since.tzinfo is None:
            since = since.replace(tzinfo=timezone.utc)
        events = [e for e in events if datetime.fromisoformat(e["at"]) > since]
    return {"events": events}


@app.post("/drives")
def start_drive(body: DriveIn, user: dict = Depends(current_user)):
    drive_id = "d_" + secrets.token_hex(6)
    d = {"driveId": drive_id, "userId": user["userId"], "name": user["name"], "topics": user["topics"],
         "baseline": body.baseline, "alertnessHistory": [baseline_alertness(body.baseline)],
         "history": [], "startedAt": time.time(), "ended": False}
    drives[drive_id] = d
    user["driving"] = True
    notify_friends(user, "drive_started")
    realtime = mint_realtime(d)
    d["realtime"] = realtime is not None
    # In a realtime drive the voice model greets the driver itself, so no text question is generated.
    first_question = "" if realtime else llm_turn(d, None)[0]
    return {"driveId": drive_id, "firstQuestion": first_question, "realtime": realtime}


@app.post("/drives/{drive_id}/realtime-token")
def refresh_realtime(drive_id: str, user: dict = Depends(current_user)):
    """New key if the phone has to reconnect the voice session."""
    d = get_drive(drive_id, user)
    realtime = mint_realtime(d)
    if not realtime:
        raise HTTPException(503, "realtime unavailable")
    return {"realtime": realtime}


@app.post("/drives/{drive_id}/turn")
def drive_turn(drive_id: str, body: TurnIn, user: dict = Depends(current_user)):
    d = get_drive(drive_id, user)
    if d["realtime"]:
        # Voice model already replied; only score. shortcut: heuristic grading, add an LLM grader if scores look off.
        reply, quality = "", fallback_turn(d, body.userText)[1]
    else:
        reply, quality = llm_turn(d, body.userText)
    base = d["alertnessHistory"][0]
    a = turn_alertness(d["alertnessHistory"][-1], body.responseMs, quality, body.signals, base)
    d["alertnessHistory"].append(a)
    rest = should_suggest_rest(d, body.signals)
    d["restSuggested"] = d.get("restSuggested") or rest  # the AI stays in break mode for the rest of the drive
    return {"reply": reply, "alertness": a, "suggestRest": rest}


@app.post("/drives/{drive_id}/signals")
def drive_signals(drive_id: str, body: SignalsIn, user: dict = Depends(current_user)):
    """Periodic camera/watch update (e.g. every 15 s), so alertness moves even when the driver is quiet."""
    d = get_drive(drive_id, user)
    a = signals_alertness(d["alertnessHistory"][-1], body.signals, d["alertnessHistory"][0])
    d["alertnessHistory"].append(a)
    rest = should_suggest_rest(d, body.signals)
    d["restSuggested"] = d.get("restSuggested") or rest
    return {"reply": "", "alertness": a, "suggestRest": rest}


@app.post("/drives/{drive_id}/end")
def end_drive(drive_id: str, user: dict = Depends(current_user)):
    d = get_drive(drive_id, user)
    d["ended"] = True
    user["driving"] = False
    notify_friends(user, "drive_ended")
    return {"ok": True}
