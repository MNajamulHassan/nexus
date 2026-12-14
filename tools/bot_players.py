#!/usr/bin/env python3
"""Fake players for testing a match on one device.

Each bot signs in anonymously like the app, joins a lobby by its join code,
and during the match walks around the play area through the same server
calls a phone makes. Hider bots head for task zones and finish them; a seeker
bot chases the bot hiders and catches whoever the server says is in range.

Dev project only. Usage:
    python3 tools/bot_players.py JOINCODE [--bots 3] [--no-chase]
"""

import argparse
import json
import math
import random
import sys
import threading
import time
import urllib.error
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

ENV = json.loads((Path(__file__).resolve().parent.parent / "env/dev.json").read_text())
URL = ENV["SUPABASE_URL"].rstrip("/")
KEY = ENV["SUPABASE_PUBLISHABLE_KEY"]
NAMES = ["Ayesha", "Bilal", "Zara", "Hamza", "Sana", "Omar"]
TICK = 3.0  # seconds between location reports, same as the app
HIDER_SPEED, SEEKER_SPEED = 1.6, 2.4  # m/s, well under the server's 12 m/s cap

chase = True  # --no-chase: the seeker wanders and never catches anyone
positions = {}  # player_id -> (lat, lon), shared so the seeker bot can chase
lock = threading.Lock()


def call(method, path, token=None, body=None):
    req = urllib.request.Request(
        URL + path,
        method=method,
        data=None if body is None else json.dumps(body).encode(),
        headers={
            "apikey": KEY,
            "Authorization": f"Bearer {token or KEY}",
            "Content-Type": "application/json",
            "Prefer": "return=representation",
        },
    )
    try:
        with urllib.request.urlopen(req, timeout=15) as res:
            raw = res.read()
            return json.loads(raw) if raw else None
    except urllib.error.HTTPError as e:
        raise RuntimeError(e.read().decode()[:200]) from None


def rpc(token, name, **params):
    return call("POST", f"/rest/v1/rpc/{name}", token, params)


def contains(poly, lat, lon):
    inside = False
    for (a_lat, a_lon), (b_lat, b_lon) in zip(poly, poly[1:] + poly[:1]):
        if (a_lat > lat) != (b_lat > lat):
            x = a_lon + (lat - a_lat) * (b_lon - a_lon) / (b_lat - a_lat)
            if lon < x:
                inside = not inside
    return inside


def meters(a, b):
    dy = (b[0] - a[0]) * 111_320
    dx = (b[1] - a[1]) * 111_320 * math.cos(math.radians(a[0]))
    return math.hypot(dx, dy)


def step(pos, target, dist):
    d = meters(pos, target)
    if d <= dist:
        return target
    f = dist / d
    return (pos[0] + (target[0] - pos[0]) * f, pos[1] + (target[1] - pos[1]) * f)


class Bot(threading.Thread):
    def __init__(self, name, code):
        super().__init__(daemon=True)
        self.name, self.code = name, code

    def log(self, msg):
        print(f"[{time.strftime('%H:%M:%S')}] {self.name:7} {msg}", flush=True)

    def setup(self):
        auth = call("POST", "/auth/v1/signup", body={})
        self.token, self.uid = auth["access_token"], auth["user"]["id"]
        # A sign-up trigger creates the profile row; set the name like the app does.
        call("PATCH", f"/rest/v1/profiles?id=eq.{self.uid}", self.token, {"display_name": self.name})
        self.game_id = rpc(self.token, "join_game", p_join_code=self.code)["game_id"]
        self.log("joined the lobby")

    def load_zones(self):
        self.play, self.blocked, self.tasks = None, [], []
        for z in rpc(self.token, "fetch_game_zones", p_game_id=self.game_id):
            ring = [(lat, lon) for lon, lat in json.loads(z["geojson"])["coordinates"][0][:-1]]
            if z["type"] == "PLAYABLE":
                self.play = ring
            elif z["type"] == "RESTRICTED":
                self.blocked.append(ring)
            elif z["type"] == "TASK":
                c = (sum(p[0] for p in ring) / len(ring), sum(p[1] for p in ring) / len(ring))
                self.tasks.append({"id": z["id"], "name": z["name"], "center": c, "ring": ring})
        random.shuffle(self.tasks)
        self.next_zone_check = 0

    def random_spot(self):
        lats, lons = [p[0] for p in self.play], [p[1] for p in self.play]
        while True:
            p = (random.uniform(min(lats), max(lats)), random.uniform(min(lons), max(lons)))
            if contains(self.play, *p) and not any(contains(r, *p) for r in self.blocked):
                return p

    def report(self):
        with lock:
            positions[self.uid] = self.pos
        rpc(
            self.token, "upsert_player_location",
            p_game_id=self.game_id, p_latitude=self.pos[0], p_longitude=self.pos[1],
            p_accuracy_meters=5, p_client_timestamp=datetime.now(timezone.utc).isoformat(),
        )

    def me(self):
        rows = call("GET", f"/rest/v1/game_players?game_id=eq.{self.game_id}&player_id=eq.{self.uid}&select=role,status", self.token)
        return rows[0]

    def run(self):
        try:
            self.setup()
            self.play_match()
        except Exception as e:  # keep the other bots going
            self.log(f"stopped: {e}")

    def play_match(self):
        status = "LOBBY"
        while status in ("CREATED", "LOBBY"):
            time.sleep(TICK)
            status = call("GET", f"/rest/v1/games?id=eq.{self.game_id}&select=status", self.token)[0]["status"]
        if status not in ("HIDING_PHASE", "ACTIVE"):
            return self.log(f"lobby ended ({status})")

        self.load_zones()
        me = self.me()
        self.role = me["role"]
        self.pos, self.target = self.random_spot(), None
        self.log(f"match started as {self.role}, {len(self.tasks)} task zones on the map")
        task = None  # (zone, done_at) while holding a task

        while True:
            game = rpc(self.token, "sync_match_state", p_game_id=self.game_id)
            status = game["status"] if isinstance(game, dict) else game[0]["status"]
            if status not in ("HIDING_PHASE", "ACTIVE"):
                return self.log(f"match over ({status})")
            me = self.me()
            if me["status"] == "ELIMINATED" or (self.role == "HIDER" and me["role"] == "SEEKER"):
                if me["role"] == "SEEKER" and self.role == "HIDER":  # Infected: now a seeker
                    self.role = "SEEKER"
                    self.log("was caught and is now a seeker")
                else:
                    self.log("was caught")
                    with lock:
                        positions.pop(self.uid, None)
                    return

            if self.role == "HIDER":
                task = self.hider_turn(status, task)
            else:
                self.seeker_turn(status)
            try:
                self.report()
            except RuntimeError as e:
                if "live match" in str(e):  # the catch we just made ended it
                    return self.log("match over")
                raise
            time.sleep(TICK)

    def hider_turn(self, status, task):
        if task:
            zone, done_at = task
            if time.time() < done_at:
                return task  # stand still inside the zone
            res = rpc(self.token, "complete_task", p_game_id=self.game_id, p_zone_id=zone["id"])
            self.log(f"finished {zone['name']}" if not (res or {}).get("error") else f"task failed: {res['error']}")
            self.tasks.remove(zone)
            return None
        if status == "ACTIVE" and self.tasks and time.time() >= self.next_zone_check:
            # Zones another player finished disappear; drop them, keep our order.
            live = {z["id"] for z in rpc(self.token, "fetch_game_zones", p_game_id=self.game_id)}
            self.tasks = [t for t in self.tasks if t["id"] in live]
            self.next_zone_check = time.time() + 10
        if status == "ACTIVE" and self.tasks:
            zone = self.tasks[0]
            self.pos = step(self.pos, zone["center"], HIDER_SPEED * TICK)
            if meters(self.pos, zone["center"]) < 1:
                self.report()
                res = rpc(self.token, "start_task", p_game_id=self.game_id, p_zone_id=zone["id"])
                if (res or {}).get("error"):
                    self.log(f"could not start {zone['name']}: {res['error']}")
                    self.tasks.remove(zone)
                    return None
                self.log(f"started {zone['name']} ({res['hold_seconds']}s hold)")
                return (zone, time.time() + res["hold_seconds"] + 1)
            return None
        if not self.target or meters(self.pos, self.target) < 2:
            self.target = self.random_spot()
        self.pos = step(self.pos, self.target, HIDER_SPEED * TICK)
        return None

    def seeker_turn(self, status):
        if status != "ACTIVE":
            return  # seekers wait at the start during the hiding phase
        for c in (rpc(self.token, "fetch_catch_candidates", p_game_id=self.game_id) or []) if chase else []:
            try:
                rpc(self.token, "attempt_catch", p_game_id=self.game_id, p_hider_id=c["hider_id"])
                self.log(f"caught a hider {c['distance_meters']:.0f} m away")
                break
            except RuntimeError as e:
                self.log(f"catch missed: {e}")
        with lock:
            prey = [p for uid, p in positions.items() if uid != self.uid and uid in hider_ids]
        if prey and chase:
            self.target = min(prey, key=lambda p: meters(self.pos, p))
        elif not self.target or meters(self.pos, self.target) < 2:
            self.target = self.random_spot()
        self.pos = step(self.pos, self.target, SEEKER_SPEED * TICK)


hider_ids = set()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("code", help="the lobby's 6-character join code")
    ap.add_argument("--bots", type=int, default=3)
    ap.add_argument("--no-chase", action="store_true", help="seeker wanders and never catches anyone")
    args = ap.parse_args()
    global chase
    chase = not args.no_chase
    bots = [Bot(n, args.code.upper()) for n in NAMES[: args.bots]]
    for b in bots:
        b.start()
        time.sleep(1)
    # The seeker chases bot hiders only; their ids are known once roles are set.
    while any(b.is_alive() for b in bots):
        for b in bots:
            if getattr(b, "role", None) == "HIDER":
                hider_ids.add(b.uid)
            elif getattr(b, "role", None) == "SEEKER":
                hider_ids.discard(getattr(b, "uid", None))
        time.sleep(1)


if __name__ == "__main__":
    sys.exit(main())
