#!/bin/bash
# Two iPhone simulators use the real app together, against a throwaway Crew server on this machine. Records both screens.
set -euo pipefail
OUT="$PWD/two-phones-out"; mkdir -p "$OUT/shared"
TMP=$(mktemp -d)

# Crew server: the real migrations on a fresh Postgres, PostgREST, and pretend sign-in.
export PATH="$(brew --prefix postgresql@17)/bin:$PATH"
initdb -D "$TMP/pg" -U postgres -A trust >/dev/null
pg_ctl -D "$TMP/pg" -o "-p 5433 -k $TMP" -l "$OUT/postgres.log" -w start >/dev/null
export PGRST_DB_URI="postgres://postgres@127.0.0.1:5433/postgres" PGRST_DB_ANON_ROLE=anon PGRST_DB_SCHEMAS=public PGRST_SERVER_PORT=3001
PGRST_JWT_SECRET=$(openssl rand -hex 32); export PGRST_JWT_SECRET
for f in supabase/tests/stub.sql supabase/migrations/*.sql; do psql "$PGRST_DB_URI" -v ON_ERROR_STOP=1 -q -f "$f"; done
postgrest > "$OUT/postgrest.log" 2>&1 &
openssl req -x509 -newkey rsa:2048 -nodes -days 30 -subj "/CN=localhost" -keyout "$TMP/key.pem" -out "$TMP/cert.pem" \
  -addext "subjectAltName=DNS:localhost" -addext "extendedKeyUsage=serverAuth" 2>/dev/null
CERT="$TMP/cert.pem" CERT_KEY="$TMP/key.pem" python3 ci/two-phones/server.py > "$OUT/server.log" 2>&1 &
curl -sS --retry 20 --retry-connrefused --retry-delay 1 --cacert "$TMP/cert.pem" https://localhost:8443/auth/v1/settings; echo

read -r TYPE RUNTIME < <(xcrun simctl list devices available -j | python3 -c "
import json,sys
d=json.load(sys.stdin)['devices']
k=max((k for k in d if 'iOS' in k and any(x['name'].startswith('iPhone') for x in d[k])), key=lambda k:[int(n) for n in k.split('iOS-')[1].split('-')])
x=next(x for x in d[k] if x['name'].startswith('iPhone'))
print(x['deviceTypeIdentifier'], k)")
echo "Two of $TYPE on $RUNTIME"
A=$(xcrun simctl create "Phone 1" "$TYPE" "$RUNTIME"); B=$(xcrun simctl create "Phone 2" "$TYPE" "$RUNTIME")

xcodebuild build-for-testing -project LiftLog.xcodeproj -scheme TwoPhones -destination "id=$A" -derivedDataPath twobuild \
  SUPABASE_URL=https://localhost:8443 SUPABASE_KEY=local-test > "$OUT/build.log" 2>&1 || { grep -E "error:" "$OUT/build.log" | sort -u | head -40; exit 1; }
RUN=$(ls "$PWD"/twobuild/Build/Products/*.xctestrun)

for U in "$A" "$B"; do
  xcrun simctl boot "$U"; xcrun simctl bootstatus "$U" -b >/dev/null
  xcrun simctl keychain "$U" add-root-cert "$TMP/cert.pem"
  xcrun simctl status_bar "$U" override --time 9:41 --batteryState charged --batteryLevel 100
  xcrun simctl install "$U" twobuild/Build/Products/Debug-iphonesimulator/LiftLog.app
done
xcrun simctl io "$A" recordVideo --codec h264 --force "$OUT/phone1.mp4" 2>/dev/null & V1=$!
xcrun simctl io "$B" recordVideo --codec h264 --force "$OUT/phone2.mp4" 2>/dev/null & V2=$!
sleep 3

phone() { # name, simulator
  TEST_RUNNER_PHONE="$1" TEST_RUNNER_SHARED="$OUT/shared" xcodebuild test-without-building -xctestrun "$RUN" -destination "id=$2" \
    -derivedDataPath "$TMP/dd$1" > "$OUT/phone$1.log" 2>&1
}
phone 1 "$A" & P1=$!
phone 2 "$B" & P2=$!
OK=0; wait $P1 || OK=1; wait $P2 || OK=1
kill -INT $V1 $V2; wait $V1 $V2 || true
cat "$OUT"/shared/results-*.txt || true
grep -hE "error:" "$OUT"/phone?.log | sort -u | cut -c1-400 | head -40 || true
exit $OK
