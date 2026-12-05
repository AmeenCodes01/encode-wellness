# DrowsyGuard: Team Plan (4h build)

Keep drivers awake with a voice quiz on topics they like, let friends know when they start driving, and suggest a rest stop when they are not getting more alert.

## The product in one flow

1. **Onboarding:** pick favourite topics, pick friends from Contacts, choose "notify friends when I drive" (on/off), grant permissions (Contacts, Microphone, Speech, Health, Location).
2. **Home:** big **Start Drive** button, **my availability toggle** ("friends can reach me"), and a **friends list with their statuses** (available / driving / off).
3. **Start Drive** (from the app button or the **Control Center control**):
   1. If notify is on, the friends who have the app get "Ameen started driving".
   2. Baseline: last night's sleep and resting heart rate from HealthKit (Apple Watch data syncs to the phone).
   3. The **voice quiz starts**: the AI asks questions on the chosen topics, hands-free.
4. **During the drive:** an alertness score from answer speed and accuracy, plus heart rate when available. If the score does not improve after N minutes, it says: "There's a cafe 5 minutes ahead. Want to stop?"
5. **End Drive:** friends see the status go back to normal.

Everyone has both roles: a **driver** and a **friend** of other drivers. The same app shows both.

---

## Who does what

### 1. UI (Claude artifacts, no GitHub)
Builds the screens and hands them to the Xcode person, either as **SwiftUI code** (preferred, drops straight in) or as an artifact mockup link that gets converted.

Screens:
- [ ] Onboarding 1: topics (chips, multi-select)
- [ ] Onboarding 2: friends ("Add from Contacts" button, list of picked friends)
- [ ] Onboarding 3: "Notify friends when I drive" toggle, then permissions explainer
- [ ] Home: Start Drive button, my availability toggle, friends list with status badges
- [ ] Drive screen: large and glanceable (driver must not need to read it), current question, alertness bar, rest-stop card, End Drive
- [ ] Friend alert: "X started driving" banner / list item

Rules: use only the models in **Shared contract** below. No networking, storage or permissions code. Dark mode, big tap targets.

### 2. Xcode person (owns the iOS project, builds and runs on the phone)
- [ ] Project setup (from the starter in this folder), signing, run on device
- [ ] Contacts picker (`CNContactPickerViewController`, no Contacts permission needed). Send **only the picked numbers** to the backend.
- [ ] `APIClient` for the endpoints below (mock base URL first, real one later)
- [ ] `StartDriveIntent` and the **Control Center control** "Start Drive" (`openAppWhenRun = true`)
- [ ] **Realtime voice (main path):** connect to OpenAI Realtime over **WebRTC** with the `realtime.clientSecret` from `POST /drives`. See **Voice flow** below. No official Swift SDK exists, so use a WebRTC Swift package.
- [ ] Fallback voice (only if `realtime` is null): `SFSpeechRecognizer` and `AVSpeechSynthesizer`, speak `firstQuestion` and each `/turn` `reply`
- [ ] HealthKit: read last night's sleep, latest heart rate, and resting heart rate. Send only these numbers.
- [ ] Rest stops: MapKit `MKLocalSearch` for cafes, gas stations and "rest area" near the user, plus ETA via `MKDirections`. All on-device.
- [ ] Poll `/friends` and `/inbox` every 10s while the app is open, and show friend alerts
- [ ] Integrate the UI person's views

### 3. Backend (Ameen)
- [ ] Pick the stack and deploy it somewhere the phone can reach (Vercel, Render, Fly, or `ngrok` from a laptop for the demo)
- [ ] **First 30 min: a mock server** that returns the fixed JSON below, so the Xcode person is never blocked
- [ ] Users, auth token, and phone-number matching (normalise everything to E.164)
- [ ] Friends and availability status
- [ ] Drive start/end, plus writing "started driving" events to each friend's inbox
- [x] **Realtime session:** mint a short-lived OpenAI Realtime key with the quiz persona and topics baked in. The real API key stays on the server. Research feedback goes into `PERSONA` in `backend/main.py`.
- [x] Alertness score and `suggestRest` in `/turn` (baseline vs current trend). Text-quiz fallback when realtime is unavailable.

---

## Shared contract (do not change without telling everyone)

All JSON. Header `Authorization: Bearer <token>` on every call except register.

| Method | Path | Body | Returns |
|---|---|---|---|
| POST | `/users` | `{name, phone, topics: [String]}` | `{userId, token}` (an already registered phone gets a new token for the same account) |
| PUT | `/me/status` | `{available: Bool}` | `{ok: true}` |
| PUT | `/me/friends` | `{phones: [String]}` | `{friends: [Friend], notOnApp: [String]}` |
| PUT | `/me/settings` | `{notifyFriends: Bool, topics: [String]}` | `{ok: true}` |
| GET | `/friends` | | `{friends: [Friend]}` |
| GET | `/inbox?since=<iso8601>` | | `{events: [Event]}` |
| POST | `/drives` | `{baseline: Signals}` | `{driveId, firstQuestion: String, realtime: Realtime?}` (also notifies friends if `notifyFriends`) |
| POST | `/drives/{id}/realtime-token` | | `{realtime: Realtime}` (new key to reconnect; 503 if unavailable) |
| POST | `/drives/{id}/turn` | `{userText: String, responseMs: Int, signals: Signals}` | `{reply: String, alertness: Double, suggestRest: Bool}` (`reply` is `""` in a realtime drive) |
| POST | `/drives/{id}/signals` | `{signals: Signals}` | `{reply: "", alertness, suggestRest}` (camera/watch update every ~15 s, no speech needed) |
| POST | `/drives/{id}/end` | | `{ok: true}` |

```
Friend  = { userId, name, phone, available: Bool, driving: Bool }
Event   = { id, type: "drive_started" | "drive_ended", fromName, at: iso8601 }
Signals = { sleepHours: Double?, heartRate: Double?, restingHeartRate: Double?,   // null if no watch
            perclos: Double?, longBlinks: Int?, yawns: Int? }                     // front camera, last 60 s; null if off
```

```
Realtime = { clientSecret: String, expiresAt: Int (unix seconds), model: String }   // null = use the text fallback
```

`alertness` is 0 (asleep) to 1 (alert). `suggestRest: true` means the app runs the MapKit search and has the AI announce the nearest stop.

### Voice flow (realtime drive)
1. `POST /drives` returns `realtime.clientSecret`. The key works for 10 min to *start* a connection, so connect right away.
2. WebRTC: send your SDP offer to `POST https://api.openai.com/v1/realtime/calls` with headers `Authorization: Bearer <clientSecret>` and `Content-Type: application/sdp`. The response body is the SDP answer. Mic audio goes up, the AI's voice comes back on the audio track, and JSON events travel on the data channel.
3. Kick off the greeting by sending `{"type":"response.create"}` on the data channel. The quiz persona and topics are already set by the backend.
4. On every `conversation.item.input_audio_transcription.completed` event (the driver's words, in `transcript`), call `/turn` with `userText` = transcript and `responseMs` = time from the AI finishing speaking to the driver starting. Ignore `reply`.
5. If `suggestRest` is true: run MapKit, then send `{"type":"conversation.item.create","item":{"type":"message","role":"user","content":[{"type":"input_text","text":"(system) Tell the driver: there is a cafe 5 minutes ahead, suggest a break."}]}}` followed by `{"type":"response.create"}`.
6. If the connection drops, call `/drives/{id}/realtime-token` and reconnect. If that fails, switch to the text fallback.

---

## Timeline

| Time | Everyone |
|---|---|
| 0:00–0:20 | Read this file together. Agree on screens and the contract. Backend shares the mock URL. |
| 0:20–2:45 | Build in parallel against mocks and stubs |
| 2:45–3:30 | Swap mocks for real. Test on two phones (driver and friend). |
| 3:30–4:00 | Fix bugs, script and rehearse the demo |

**Demo script:** Phone A (driver) taps Start Drive in Control Center → Phone B (friend) shows "Ameen started driving" → quiz talks on A → force low alertness → "Cafe 5 min ahead".

---

## Known limits (decide early)

- **Background notifications need push (APNs), which needs a paid Apple Developer account ($99).** Without one, friends see alerts only while their app is open (polling). That's fine for the demo. Add push only if someone already has a paid account.
- **Watch data is not live.** HealthKit gives the latest synced samples, not a real-time stream. A live heart rate needs a watchOS app. Stretch goal only.
- **HealthKit and Control Center on a free Apple ID:** check both in the first 30 min on the Xcode person's phone. Neither works in the simulator in a useful way (no health data, mic behaves differently).
- **Safety:** the drive experience must be voice-only. Nothing the driver has to read or tap while moving except End Drive.
- **Privacy:** send only picked contacts and derived health numbers to the backend. Never send the whole address book or raw health data. No phone verification at registration (hackathon shortcut: anyone can claim a number).

## Out of scope today
Android, SMS to non-app users, a watchOS app, accounts with real phone verification, background driving detection.
