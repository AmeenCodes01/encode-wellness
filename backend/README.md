# DrowsyGuard backend (Python / FastAPI)

Implements the API contract in `../TEAM_PLAN.md`. Data is in memory: a restart wipes it.

## Run
```bash
uv venv --python 3.12 .venv && uv pip install -p .venv -r requirements.txt
export OPENAI_API_KEY=...        # optional: without it a canned quiz is used
.venv/bin/uvicorn main:app --host 0.0.0.0 --port 8000
```
Test (fresh server): `./test_api.sh` (or `./test_api.sh https://your-url`).

## Env vars
| Name | Default | What |
|---|---|---|
| `OPENAI_API_KEY` | unset | Enables realtime voice and the AI text quiz. Never commit it. |
| `REALTIME_MODEL` | `gpt-realtime-2.1` | Realtime voice model |
| `REALTIME_VOICE` | `marin` | Voice of the co-driver |
| `TRANSCRIBE_MODEL` | `gpt-4o-mini-transcribe` | Transcribes the driver so `/turn` can score them |
| `OPENAI_MODEL` | `gpt-4o-mini` | Text model for the fallback quiz |
| `REST_CHECK_SECONDS` | `600` | After this long with no improvement, suggest rest. Set `30` for the demo. |
| `DEFAULT_COUNTRY_CODE` | `44` | Used for numbers starting with `0` |

## Behaviour notes
- Friend alerts go only to friends who picked "available", and only if the driver has `notifyFriends` on.
- Friends are matched by phone number when read, so a friend who registers later shows up automatically.
- `POST /drives` returns a short-lived Realtime key (`realtime.clientSecret`) for the phone. If minting fails, `realtime` is null and the app uses the text quiz.
- If the AI call fails, the server logs it and uses the canned quiz, so the drive never stalls.
- `suggestRest` is true after 3 turns below 0.4 alertness, or after `REST_CHECK_SECONDS` with no improvement.
