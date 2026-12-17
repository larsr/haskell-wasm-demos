#!/bin/sh
# Refreshes the snapshot in this folder from CelesTrak: one request per group,
# no retries. CelesTrak updates every two hours and blocks addresses that ask
# for the same group more often, or that cause many errors, so run this
# by hand, rarely, and stop at the first error.
set -e
cd "$(dirname "$0")"
for group in stations visual gnss active; do
  code=$(curl -sS -o "$group.json.new" -w '%{http_code}' \
    "https://celestrak.org/NORAD/elements/gp.php?GROUP=$group&FORMAT=json")
  if [ "$code" != 200 ]; then
    echo "CelesTrak answered $code for $group; stopping" >&2
    rm -f "$group.json.new"
    exit 1
  fi
  mv "$group.json.new" "$group.json"
  echo "$group: $(wc -c < "$group.json") bytes"
done
printf '{"downloaded": "%s"}\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > info.json
