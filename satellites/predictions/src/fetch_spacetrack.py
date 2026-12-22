"""Download the published element sets (GP history) of our satellites from
Space-Track, once, to data/spacetrack/ELEMENTS.json.

    python3 src/fetch_spacetrack.py ACCOUNT-FILE [FIRST LAST]

ACCOUNT-FILE has the account name on the first line and the password on the
second. Each record has CREATION_DATE, when it was published, so that a
prediction can be given only what was known at its cut-off. Space-Track asks
that the history is downloaded once and kept. Its site allows element sets to
be passed on, and analysis to be published, if the source is cited:
"Data from USSPACECOM, www.space-track.org".
"""
import http.cookiejar, json, os, sys, time, urllib.parse, urllib.request

BASE = "https://www.space-track.org"
SATS = {"GRACEFO-1": 43476, "Swarm-1": 39452, "Swarm-2": 39451, "Sentinel-1A": 39634, "Sentinel-6A": 46984}

user, password = open(sys.argv[1]).read().splitlines()[:2]
first, last = sys.argv[2:4] if len(sys.argv) > 3 else ("2021-12-20", "2026-08-01")
here = os.path.join(os.path.dirname(__file__), "..", "data", "spacetrack")
os.makedirs(here, exist_ok=True)
web = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()))
form = urllib.parse.urlencode({"identity": user.strip(), "password": password.strip()}).encode()
answer = web.open(BASE + "/ajaxauth/login", form, timeout=60).read().decode()
if "Failed" in answer:
    sys.exit("login failed: " + answer[:200])
for sat, number in SATS.items():
    path = f"{here}/{sat}.json"
    if os.path.exists(path):
        continue
    url = f"{BASE}/basicspacedata/query/class/gp_history/NORAD_CAT_ID/{number}/EPOCH/{first}--{last}/orderby/EPOCH%20asc/format/json"
    records = json.loads(web.open(url, timeout=300).read())
    json.dump(records, open(path, "w"))
    print(sat, number, records[0]["OBJECT_NAME"] if records else "", len(records), "element sets")
    time.sleep(5)
web.open(BASE + "/ajaxauth/logout", timeout=60)
