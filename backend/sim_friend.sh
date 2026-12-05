#!/usr/bin/env bash
# Play a second user from the terminal, to test the friends feature against a phone running the app.
#   ./sim_friend.sh register "Ameen" "+447700900123"   # once; saves the token in .sim_token
#   ./sim_friend.sh add "+447700900456" ["+44..."]     # who I notify / whose status I see (the phone's number)
#   ./sim_friend.sh available on|off                    # the phone should show me as Available / Off
#   ./sim_friend.sh drive start|end                     # the phone should get "Ameen started driving"
#   ./sim_friend.sh friends                             # what I see of my friends
#   ./sim_friend.sh inbox                               # alerts I received (when the phone's user drives)
# Server: BASE env var, default the live ngrok URL.
set -euo pipefail
cd "$(dirname "$0")"
BASE="${BASE:-https://b8db-193-221-143-82.ngrok-free.app}"
TOKEN_FILE="${TOKEN_FILE:-.sim_token}"
DRIVE_FILE="$TOKEN_FILE.drive"

call() { # METHOD PATH [JSON]
  local args=(-sS -X "$1" "$BASE$2" -H "Content-Type: application/json" -H "ngrok-skip-browser-warning: 1")
  [ -f "$TOKEN_FILE" ] && args+=(-H "Authorization: Bearer $(cat "$TOKEN_FILE")")
  [ -n "${3:-}" ] && args+=(-d "$3")
  curl "${args[@]}"
}

case "${1:-}" in
  register)
    out=$(call POST /users "$(jq -n --arg n "$2" --arg p "$3" '{name:$n, phone:$p, topics:["football"]}')")
    echo "$out" | jq -e .token >/dev/null || { echo "$out"; exit 1; }
    echo "$out" | jq -r .token > "$TOKEN_FILE"; echo "registered as $2 ($3)" ;;
  add)
    shift; call PUT /me/friends "$(jq -n '{phones: $ARGS.positional}' --args "$@")" | jq ;;
  available)
    call PUT /me/status "$(jq -n --argjson a "$([ "$2" = on ] && echo true || echo false)" '{available:$a}')" | jq ;;
  drive)
    if [ "$2" = start ]; then
      out=$(call POST /drives '{"baseline":{"sleepHours":7}}')
      echo "$out" | jq -r .driveId > "$DRIVE_FILE"; echo "$out" | jq '{driveId, voice: (.realtime != null)}'
    else
      call POST "/drives/$(cat "$DRIVE_FILE")/end" | jq
    fi ;;
  friends) call GET /friends | jq ;;
  inbox)   call GET /inbox | jq ;;
  *) sed -n '2,9p' "$0"; exit 1 ;;
esac
