#!/usr/bin/env python3
"""Makes Directory/servers.json: Mastodon servers that aren't in joinmastodon.org's list, for Browse Servers
(decision CK). Run it about once a month; it takes about 1.5 hours, as no server gets more than two small
requests (robots.txt, then its public description) and there are 20 seconds between servers.

  python3 -I Tools/server_list.py <work folder>

Answers are kept in the work folder: an interrupted run goes on where it stopped. Use a new folder each month.
Sizes: FediDB (fedidb.com), CC BY 4.0. Left out: servers with under 100 people active a month, and those that don't
answer. A server without a public description, or whose robots.txt keeps programs out, is listed with FediDB's
facts. Servers mastodon.social has suspended or limited are listed with that fact and its reason (CL).
Never listed: servers about sexual interest in children (NEVER)."""
import datetime, hashlib, json, os, re, sys, time, urllib.error, urllib.request, urllib.robotparser

PAUSE, LEAST, AGENT = 20, 100, "ServerListReader/1.0"
NEVER = {"mapsupport.de"}
OUT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "Directory", "servers.json")
work = sys.argv[1]
os.makedirs(work, exist_ok=True)

def get(url, limit=2_000_000):
    request = urllib.request.Request(url, headers={"User-Agent": AGENT, "Accept": "application/json, text/plain"})
    with urllib.request.urlopen(request, timeout=20) as r:
        return r.read(limit).decode("utf-8", "replace")

def kept(name, load):
    """The saved answer, else a new one."""
    path = os.path.join(work, name)
    if not os.path.exists(path):
        value = load()
        with open(path + ".new", "w") as f: json.dump(value, f)
        os.replace(path + ".new", path)
        time.sleep(PAUSE)
    with open(path) as f: return json.load(f)

def fedidb():
    """The largest Mastodon servers by accounts, 40 at a time."""
    found, cursor = [], None
    for _ in range(20):
        page = json.loads(get("https://api.fedidb.org/v1/servers?software=mastodon&limit=40" + (f"&cursor={cursor}" if cursor else "")))
        found += page["data"]
        cursor = (page.get("meta") or {}).get("next_cursor")
        if not cursor: break
        time.sleep(PAUSE)
    return found

def about(host):
    try:
        robots = urllib.robotparser.RobotFileParser()
        try: robots.parse(get(f"https://{host}/robots.txt").splitlines())
        except urllib.error.HTTPError as e:
            if e.code not in (404, 410): return {"skip": f"robots.txt {e.code}"}
            robots.parse([])
        if not robots.can_fetch(AGENT, f"https://{host}/api/v2/instance"): return {"skip": "robots.txt"}
        time.sleep(2)
        i = json.loads(get(f"https://{host}/api/v2/instance"))
        signup = i.get("registrations") or {}
        return {"title": i.get("title"), "description": i.get("description"), "languages": i.get("languages"),
                "active": ((i.get("usage") or {}).get("users") or {}).get("active_month"), "source": i.get("source_url"),
                "open": signup.get("enabled"), "approval": signup.get("approval_required"),
                "picture": (i.get("thumbnail") or {}).get("url")}
    except Exception as e:
        return {"skip": f"{type(e).__name__} {e}"[:200]}

listed = {s["domain"].lower() for s in kept("joinmastodon.json", lambda: json.loads(get("https://api.joinmastodon.org/servers")))}
blocked = {b["digest"]: b for b in kept("blocks.json", lambda: json.loads(get("https://mastodon.social/api/v1/instance/domain_blocks")))}
if not listed or not blocked: sys.exit("The joinmastodon.org list or the block list is empty; nothing was changed.")
servers, skipped = [], []
candidates = sorted((s for s in kept("fedidb.json", fedidb) if (s["stats"].get("monthly_active_users") or 0) >= LEAST and s["domain"].lower() not in listed),
                    key=lambda s: -s["stats"]["monthly_active_users"])
for n, s in enumerate(candidates):
    host = s["domain"].lower()
    if not re.fullmatch(r"[a-z0-9.-]+", host): continue
    if host in NEVER: skipped.append((host, "never listed")); continue
    # Names with a blocked parent domain count too.
    names = [host.split(".", k)[-1] for k in range(host.count("."))]
    block = next((blocked[h] for h in (hashlib.sha256(d.encode()).hexdigest() for d in names) if h in blocked), None)
    a = kept(f"about_{host}.json", lambda: about(host))
    print(n + 1, "of", len(candidates), host, a.get("skip") or (a.get("description") or "")[:80].replace("\n", " "), flush=True)
    if "skip" in a:
        if not ("robots.txt" in a["skip"] or "404" in a["skip"]): skipped.append((host, a["skip"])); continue
        a = {"title": None, "description": s.get("description"), "languages": [], "active": None, "open": s.get("open_registration"), "approval": False, "picture": None}
    text = re.sub(r"\s+", " ", re.sub(r"<[^>]+>", " ", a["description"] or "")).strip()
    entry = {"domain": host, "description": text[:500], "languages": [l for l in a["languages"] or [] if isinstance(l, str)],
             "last_week_users": a["active"] or s["stats"]["monthly_active_users"], "total_users": s["stats"].get("user_count") or 0,
             "approval_required": bool(a["approval"]), "closed": a["open"] is False}
    if a["title"] and a["title"].lower() != host: entry["title"] = a["title"][:100]
    if (a["picture"] or "").startswith("https://"): entry["proxied_thumbnail"] = a["picture"]
    if block: entry["blocked_by"] = {"mastodon.social": {"severity": block["severity"], **({"reason": block["comment"]} if block.get("comment") else {})}}
    servers.append(entry)
if len(servers) < 100: sys.exit(f"Only {len(servers)} servers answered; the list was not changed.")
os.makedirs(os.path.dirname(OUT), exist_ok=True)
with open(OUT, "w") as f:
    json.dump({"date": datetime.date.today().isoformat(), "credit": "Sizes: FediDB (fedidb.com), CC BY 4.0. Descriptions: each server's own.",
               "servers": sorted(servers, key=lambda s: (-s["last_week_users"], s["domain"]))}, f, ensure_ascii=False, indent=0)
print("WROTE", len(servers), "servers; left out", len(skipped)); [print("  ", *x) for x in skipped]
