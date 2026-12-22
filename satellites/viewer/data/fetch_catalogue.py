"""Download the whole public catalogue of objects in orbit from Space-Track,
to catalogue.json: the newest element set of every object that has not
decayed, however old it is. One request; Space-Track allows this query once
per hour, so run it by hand, rarely.

    python3 -I satellites/viewer/data/fetch_catalogue.py ACCOUNT-FILE

ACCOUNT-FILE has the account name on the first line and the password on the
second. Element sets may be passed on if the source is cited: "Data from
USSPACECOM, www.space-track.org".

The file is a table, to keep it small: "fields" names the columns, "rows"
holds one list per object. The columns are those of an OMM record, so that
satellites-data.js can turn each row back into one.
"""
import http.cookiejar, json, os, sys, time, urllib.parse, urllib.request

BASE = "https://www.space-track.org"
FIELDS = ["OBJECT_NAME", "NORAD_CAT_ID", "OBJECT_TYPE", "EPOCH", "BSTAR", "ECCENTRICITY",
          "ARG_OF_PERICENTER", "INCLINATION", "MEAN_ANOMALY", "MEAN_MOTION", "RA_OF_ASC_NODE"]
TEXT = {"OBJECT_NAME", "OBJECT_TYPE", "EPOCH"}

user, password = open(sys.argv[1]).read().splitlines()[:2]
here = os.path.dirname(os.path.abspath(__file__))
web = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()))
form = urllib.parse.urlencode({"identity": user.strip(), "password": password.strip()}).encode()
answer = web.open(BASE + "/ajaxauth/login", form, timeout=60).read().decode()
if "Failed" in answer:
    sys.exit("login failed")
url = (f"{BASE}/basicspacedata/query/class/gp/decay_date/null-val/orderby/NORAD_CAT_ID%20asc"
       f"/predicates/{','.join(FIELDS)}/format/json")
records = json.loads(web.open(url, timeout=600).read())
web.open(BASE + "/ajaxauth/logout", timeout=60)

def value(field, v):
    if field in TEXT or v is None:
        return v
    return int(v) if field == "NORAD_CAT_ID" else float(v)

rows = [[value(f, r.get(f)) for f in FIELDS] for r in records if r.get("MEAN_MOTION") and r.get("EPOCH")]
out = {
    "source": "Space-Track (data from USSPACECOM, www.space-track.org)",
    "downloaded": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
    "fields": FIELDS,
    "rows": rows,
}
with open(os.path.join(here, "catalogue.json.new"), "w") as f:
    json.dump(out, f, separators=(",", ":"))
os.replace(os.path.join(here, "catalogue.json.new"), os.path.join(here, "catalogue.json"))
print(len(records), "records,", len(rows), "with elements")
