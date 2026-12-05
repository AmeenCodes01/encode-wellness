#!/usr/bin/env bash
# Exercises every endpoint with curl. Usage: ./test_api.sh [base_url]   (server must be running, fresh state)
set -euo pipefail
B="${1:-http://localhost:8000}"
pass=0

# req METHOD PATH TOKEN [JSON] -> prints body; fails on non-2xx
req() {
  local args=(-sS -f -X "$1" "$B$2" -H "Content-Type: application/json")
  [ -n "$3" ] && args+=(-H "Authorization: Bearer $3")
  [ -n "${4:-}" ] && args+=(-d "$4")
  curl "${args[@]}"
}
# code METHOD PATH TOKEN [JSON] -> prints HTTP status only
code() {
  local args=(-sS -o /dev/null -w "%{http_code}" -X "$1" "$B$2" -H "Content-Type: application/json")
  [ -n "$3" ] && args+=(-H "Authorization: Bearer $3")
  [ -n "${4:-}" ] && args+=(-d "$4")
  curl "${args[@]}"
}
check() { # check "description" "jq expression that must be true" "$json"
  if echo "$3" | jq -e "$2" >/dev/null; then pass=$((pass+1)); echo "ok   $1"
  else echo "FAIL $1"; echo "     got: $3"; exit 1; fi
}

check "health" '.ok == true' "$(req GET / '')"

A=$(req POST /users '' '{"name":"Ameen","phone":"07700 900001","topics":["football","space"]}')
check "register A" '.token and (.userId|startswith("u_"))' "$A"
TA=$(echo "$A" | jq -r .token)
B_=$(req POST /users '' '{"name":"Sara","phone":"+447700900002","topics":["music"]}')
check "register B" '.token' "$B_"
TB=$(echo "$B_" | jq -r .token)

AID=$(echo "$A" | jq -r .userId)
R=$(req POST /users '' '{"name":"Ameen","phone":"+447700900001","topics":["football","space"]}')
check "re-register same phone -> same user, new token" ".userId == \"$AID\" and .token != \"$TA\"" "$R"
check "old token still works" '.friends|type=="array"' "$(req GET /friends "$TA" '')"
check "new token works" '.friends|type=="array"' "$(req GET /friends "$(echo "$R" | jq -r .token)" '')"
check "bad phone -> 400" '. == 400' "$(code POST /users '' '{"name":"X","phone":"abc"}')"
check "no token -> 401" '. == 401' "$(code GET /friends '')"

F=$(req PUT /me/friends "$TA" '{"phones":["07700900002","+447700900099"]}')
check "A adds B (+ one not on app)" '(.friends|length)==1 and .friends[0].name=="Sara" and .notOnApp==["+447700900099"]' "$F"
check "A's friends list shows B available" '.friends[0].available==true and .friends[0].driving==false' "$(req GET /friends "$TA" '')"

check "B toggles status off" '.ok' "$(req PUT /me/status "$TB" '{"available":false}')"
check "A sees B unavailable" '.friends[0].available==false' "$(req GET /friends "$TA" '')"
req PUT /me/status "$TB" '{"available":true}' >/dev/null

check "A settings" '.ok' "$(req PUT /me/settings "$TA" '{"notifyFriends":true,"topics":["football","space"]}')"

SINCE=$(date -u +%Y-%m-%dT%H:%M:%S)
D=$(req POST /drives "$TA" '{"baseline":{"sleepHours":5,"heartRate":70,"restingHeartRate":62}}')
check "A starts drive" '(.driveId|startswith("d_")) and ((.realtime == null and (.firstQuestion|length>0)) or (.realtime.clientSecret|length>0))' "$D"
DID=$(echo "$D" | jq -r .driveId)
if [ "$(echo "$D" | jq '.realtime != null')" = true ]; then
  echo "     (realtime mode)"
  check "refresh realtime key" '.realtime.clientSecret|length>0' "$(req POST "/drives/$DID/realtime-token" "$TA" '')"
else
  echo "     (text fallback mode)"
  check "refresh realtime key without OpenAI -> 503" '. == 503' "$(code POST "/drives/$DID/realtime-token" "$TA" '')"
fi

check "B inbox has drive_started" '.events[-1].type=="drive_started" and .events[-1].fromName=="Ameen"' "$(req GET "/inbox?since=$SINCE" "$TB" '')"
req PUT /me/friends "$TB" '{"phones":["+447700900001"]}' >/dev/null
check "B sees A driving" '.friends[0].driving==true' "$(req GET /friends "$TB" '')"

T=$(req POST "/drives/$DID/turn" "$TA" '{"userText":"Messi, Ronaldo and Pele","responseMs":1500,"signals":{"heartRate":70,"restingHeartRate":62}}')
check "good answer turn" '(.reply|type=="string") and (.alertness>=0 and .alertness<=1) and .suggestRest==false' "$T"

for i in 1 2 3 4 5; do
  T=$(req POST "/drives/$DID/turn" "$TA" '{"userText":"","responseMs":12000,"signals":{"heartRate":55,"restingHeartRate":62}}')
done
check "slow/empty answers -> low alertness + suggestRest" '.alertness < 0.4 and .suggestRest==true' "$T"

D2=$(req POST /drives "$TA" '{"baseline":{"sleepHours":8}}' | jq -r .driveId)
S=$(req POST "/drives/$D2/signals" "$TA" '{"signals":{"perclos":0.03,"longBlinks":0,"yawns":0}}')
check "camera: eyes open -> stays alert, no rest" '.alertness > 0.8 and .suggestRest==false' "$S"
S=$(req POST "/drives/$D2/signals" "$TA" '{"signals":{"perclos":0.3,"longBlinks":4,"yawns":2}}')
check "camera: eyes closing -> alertness drops + suggestRest" '.alertness < 0.7 and .suggestRest==true' "$S"
check "camera signals in /turn are accepted" '.suggestRest==true' "$(req POST "/drives/$D2/turn" "$TA" '{"userText":"yes","responseMs":1500,"signals":{"perclos":0.28}}')"
check "bad perclos -> 422" '. == 422' "$(code POST "/drives/$D2/signals" "$TA" '{"signals":{"perclos":2}}')"
req POST "/drives/$D2/end" "$TA" '' >/dev/null

check "B's turn on A's drive -> 404" '. == 404' "$(code POST "/drives/$DID/turn" "$TB" '{"userText":"hi","responseMs":1000}')"

check "A ends drive" '.ok' "$(req POST "/drives/$DID/end" "$TA" '')"
check "B inbox has drive_ended" '.events[-1].type=="drive_ended"' "$(req GET /inbox "$TB" '')"
check "B sees A not driving" '.friends[0].driving==false' "$(req GET /friends "$TB" '')"
check "turn after end -> 409" '. == 409' "$(code POST "/drives/$DID/turn" "$TA" '{"userText":"hi","responseMs":1000}')"

echo "all $pass checks passed"
