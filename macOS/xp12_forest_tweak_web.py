#!/usr/bin/env python3
"""
XP12 Forest Tweak - browser window for macOS / Linux (1.7)
Starts a small web server on this computer only (127.0.0.1, random port, secret token in the address) and opens
the window in the default browser. The work itself is done by xp12_forest_tweak.py (same folder), exactly as in
the console version: same steps, same backups, same log. The server stops by itself 10 minutes after the window
was closed, or with Quit.
  python3 xp12_forest_tweak_web.py ["/path/to/X-Plane 12"]      (--console: the old text menu)
(c) E11i0t09. Free community project, not for sale. License: CC BY-NC-SA 4.0 with additional permission (free use also for companies and flight schools), see the LICENSE file.
"""
import json
import os
import re
import secrets
import sys
import threading
import time
import traceback
import webbrowser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import xp12_forest_tweak as T      # noqa: E402

TOKEN = os.environ.pop("XP12FT_TOKEN", "") or secrets.token_urlsafe(16)      # 1.7.1: kept over a restart after an update
LOCK = threading.Lock()            # one tool action at a time (state, preview, jobs)
JOB = {"name": None, "log": [], "prog": None, "ask": None, "answer": None, "done": True, "ok": True, "auto_yes": False}
CTX = {"xp": None, "targets": None, "gf": [], "use_gf": True, "upd": {}, "cands": [], "last_ping": time.time()}
KEY_NAMES = {"de": "Germany", "dk": "Denmark", "bnl": "Netherlands, Belgium, Luxembourg", "at": "Austria",
             "ch": "Switzerland", "fr": "France", "gb": "England and Wales", "cz": "Czech Republic"}
MAP_FILE_KEY = {"sh": "de", "ni": "de", "nrw": "de", "by": "de", "bb": "de", "he": "de", "th": "de", "st": "de",
                "sl": "de", "dk": "dk", "nl": "bnl", "at": "at", "fr": "fr", "gb": "gb", "cz": "cz"}
MAP_STATES = {"sh": ["SH"], "ni": ["NI", "HB", "HH"], "nrw": ["NW"], "by": ["BY"], "bb": ["BB"], "he": ["HE"],
              "th": ["TH"], "st": ["ST"], "sl": ["SL"]}


# ---------------------------------------------------------------- 1.7.1: update in the window (macOS / Linux)
# Downloads the ZIP of this system from the latest GitHub release, checks its SHA-256 against the checksum GitHub
# shows for the file, replaces the files of the tool (old ones kept in _update_backup/<version> until the new ones
# are in place, put back on any error) and starts the tool again on the same address, so this tab just reloads.
UPD = {"step": "", "pct": 0, "err": "", "done": False, "cancel": False, "running": False}


def update_info():
    rel = CTX["upd"].get("rel") or {}
    want = "_macOS.zip" if T.IS_MAC else "_Linux.zip"
    asset = next((a for a in rel.get("assets") or [] if str(a.get("name", "")).endswith(want)), None)
    body = str(rel.get("body") or "").splitlines()
    news, on = [], False
    for ln in body:
        if re.match(r"^\s*#+\s*New in", ln):
            on = True
            continue
        if on and re.match(r"^\s*#", ln):
            break
        if on and re.match(r"^\s*[-*] ", ln):
            t = re.sub(r"^\s*[-*]\s+", "", ln)
            news.append(re.sub(r"\*\*|`|\[([^\]]+)\]\([^)]+\)", r"\1", t))
    return rel, asset, news[:7]


def update_run(rel, asset):
    import hashlib
    import shutil
    import tempfile
    import urllib.request
    import zipfile
    done = []
    try:
        tmp = tempfile.mkdtemp(prefix="xp12ft_update_")
        zpath = os.path.join(tmp, asset["name"])
        UPD["step"] = "download"
        req = urllib.request.Request(asset["browser_download_url"], headers={"User-Agent": "xp12-forest-tweak"})
        h = hashlib.sha256()
        with urllib.request.urlopen(req, timeout=60) as r, open(zpath, "wb") as f:
            size, got = int(asset.get("size") or 0), 0
            while True:
                b = r.read(1 << 18)
                if not b:
                    break
                f.write(b)
                h.update(b)
                got += len(b)
                if size:
                    UPD["pct"] = int(100 * got / size)
                if UPD["cancel"]:
                    raise RuntimeError("cancelled")
        UPD["step"] = "check"
        if "sha256:" + h.hexdigest() != str(asset.get("digest", "")).lower():
            os.remove(zpath)
            raise RuntimeError("checksum")
        UPD["step"] = "install"
        x = os.path.join(tmp, "x")
        with zipfile.ZipFile(zpath) as z:
            z.extractall(x)
        sysname = "macOS" if T.IS_MAC else "Linux"
        root = next((os.path.join(x, d) for d in os.listdir(x) if re.match(rf"^XP12_ForestTweak_v[\d.]+_{sysname}$", d)), None)
        if not root or not os.path.isfile(os.path.join(root, "xp12_forest_tweak.py")):
            raise RuntimeError(f"the ZIP does not contain the {sysname} tool")
        bk = os.path.join(HERE, "_update_backup", T.VERSION)
        items = []
        for dp, _dn, fns in os.walk(root):
            for n in fns:
                src = os.path.join(dp, n)
                items.append((src, os.path.join(HERE, os.path.relpath(src, root)), os.path.join(bk, os.path.relpath(src, root))))
        lua = os.path.join(CTX["xp"] or "", "Resources", "plugins", "FlyWithLua", "Scripts", "ForestDensityToggle.lua")
        new_lua = os.path.join(root, "FlyWithLua", "ForestDensityToggle.lua")
        if CTX["xp"] and os.path.isfile(lua) and os.path.isfile(new_lua):
            items.append((new_lua, lua, os.path.join(bk, "FlyWithLua_Scripts", "ForestDensityToggle.lua")))
        for src, dst, bak in items:
            had = os.path.isfile(dst)
            if had:
                os.makedirs(os.path.dirname(bak), exist_ok=True)
                shutil.copy2(dst, bak)
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            shutil.copyfile(src, dst)
            if dst.endswith((".py", ".sh", ".command")):
                os.chmod(dst, 0o755)
            done.append((dst, bak if had else None))
        shutil.rmtree(tmp, ignore_errors=True)
        T.tlog(f"update {T.VERSION} -> {rel.get('tag_name')}: {len(done)} files replaced")
        UPD["step"] = "restart"
        UPD["done"] = True
    except Exception as ex:
        for dst, bak in reversed(done):      # put the old files back
            try:
                if bak:
                    shutil.copyfile(bak, dst)
                else:
                    os.remove(dst)
            except OSError:
                pass
        msg = str(ex)
        UPD["err"] = ("cancelled" if msg == "cancelled" else
                      "The downloaded file is not the one published on GitHub - it was deleted, nothing was changed." if msg == "checksum" else
                      f"The files could not be replaced ({msg}) - the old version is kept." if done or UPD["step"] == "install" else
                      f"The download did not work ({msg}).")
        T.tlog(f"update ERROR: {msg}")
    finally:
        UPD["running"] = False


def restart_same_address(port):
    """starts the (new) tool again in this process, on the same address and token: the open tab only reloads"""
    time.sleep(0.5)
    env = dict(os.environ, XP12FT_PORT=str(port), XP12FT_TOKEN=TOKEN, XP12FT_NOBROWSER="1")
    args = [sys.executable, os.path.join(HERE, "xp12_forest_tweak_web.py")] + ([CTX["xp"]] if CTX["xp"] else [])
    try:
        os.execve(sys.executable, args, env)
    except OSError as ex:
        T.tlog(f"update: restart failed ({ex})")
        os._exit(0)


# ---------------------------------------------------------------- X-Plane folder
def xp_candidates():
    if len(sys.argv) > 1 and not sys.argv[1].startswith("--"):
        p = os.path.expanduser(sys.argv[1].rstrip("/"))
        return [p] if T.is_xplane(p) else []
    p = HERE
    for _ in range(3):
        if T.is_xplane(p):
            return [p]
        p = os.path.dirname(p)
    out = []
    try:
        with open(T.install_txt(), encoding="utf-8", errors="replace") as f:
            for line in f:
                q = line.strip().rstrip("/")
                if T.is_xplane(q) and q not in out:
                    out.append(q)
    except OSError:
        pass
    return out


def set_xp(path):
    xp = os.path.realpath(path)
    CTX["xp"] = xp
    T.TOOL_LOG = os.path.join(T.tweak_dir(xp), "tool.log")
    T._ST_CACHE[0] = None
    T._HM_CACHE.clear()
    targets, gf = targets_of(xp)
    vs = T.xplane_version(xp)[1]
    T.tlog(f"start {T.VERSION} window ({sys.platform}, Python {sys.version.split()[0]}), X-Plane {vs or '?'} at {xp}, "
           f"folders: " + ", ".join(T.rel(xp, t) for t in targets))
    for line in T.hm_source_report(xp):
        T.tlog("simHeaven: " + line)


def targets_of(xp):
    default = os.path.join(xp, "Resources", "default scenery", "1200 forests")
    if not os.path.isdir(default):
        raise RuntimeError(f"Default forest folder not found: {default}")
    gf = T.find_gfv2(xp)
    CTX["gf"] = gf
    CTX["targets"] = [default] + (gf if CTX["use_gf"] else [])
    return CTX["targets"], gf


# ---------------------------------------------------------------- license (ZIP version: asked once)
def license_paths():
    lic = next((p for p in (os.path.join(HERE, n) for n in ("LICENSE.txt", "LICENSE", "../LICENSE.txt", "../LICENSE"))
                if os.path.isfile(p)), None)
    return lic, os.path.join(HERE, "license_accepted.txt")


def license_needed():
    lic, ok = license_paths()
    return bool(lic) and not os.path.isfile(ok)


# ---------------------------------------------------------------- state for the window
def capture(fn, *a, **k):
    lines = []
    old = T.SAY_HOOK
    T.SAY_HOOK = lambda text, color="": lines.append(str(text))
    try:
        fn(*a, **k)
    finally:
        T.SAY_HOOK = old
    return lines


def gui_state():
    xp, targets = CTX["xp"], CTX["targets"]
    off = T.switched_off(xp)
    st = T._ST_CACHE[0]
    if not st:
        st = T._ST_CACHE[0] = T.forest_state(xp, targets)
    hfiles, hstate, _hl = T.hedge_overview(xp)
    k_on = T.knick_info(xp)[0]
    det = T.hm_detect(xp)
    has_sh = bool(hfiles or det["pro"] or det["free"])
    hchoice = T.hedge_choice_state(xp, hstate) if (has_sh or T.hm_maps_present()) else "default"
    info = T.hm_info(xp)
    cur_c = info["countries"] if info else []
    pc, pro_all = [], 0
    if det["pro"]:
        pc = [{"key": k, "name": n, "tiles": c} for k, n, c in T.pro_countries(xp)]
        pro_all = len(T.hm_pro_tiles(xp))
    vs = T.xplane_version(xp)[1]
    maps = [k for k, name, _r, _a, _u in T.HM_FILES if T.hm_file(name)]
    hnew = 0
    if k_on and info and T.hm_current(info.get("version")) and info["choice"] != "default":
        try:
            pw = T.hm_plan(xp, info["choice"], info["countries"])[0]
            hnew = len((pw - set(info["tiles"])) | (T.hm_changed(xp) & pw))      # new tiles and tiles of changed map files
        except Exception:
            hnew = 0
    old = k_on and ((info and not T.hm_current(info.get("version"))) or not T.hm_current(T.knick_lib_version(xp)))
    status = capture(T.show_status, xp, targets)
    gf_t = [t for t in targets if T.rel(xp, t).startswith("Custom Scenery/")]
    fs = T.forest_source(xp, gf_t)
    cells = {}
    for c in fs["conts"]:
        d = os.path.join(xp, "Custom Scenery", f"simHeaven_X-WORLD-Pro_{c}-10-forests", "Earth nav data")
        cl = []
        if os.path.isdir(d):
            for n in os.listdir(d):
                m = re.match(r"^([+-]\d\d)([+-]\d\d\d)$", n)
                if m:
                    cl.append([int(m.group(1)), int(m.group(2))])
        cells[c] = cl
    tag = CTX["upd"].get("tag", "")
    return {"version": T.VERSION, "xp": xp, "xpVer": vs, "testedXp": ".".join(str(v) for v in T.TESTED_XP),
            "off": off, "x": st["x"], "h": st["h"], "n": st["n"], "nOrig": st["n_orig"], "nReset": st["n_reset"],
            "nOld": st["n_old"], "files": st["files"], "hasSh": has_sh, "hedges": hchoice, "hedgeFiles": len(hfiles),
            "countries": cur_c, "knicksOn": bool(k_on), "overlayOld": bool(old), "pro": det["pro"], "free": det["free"],
            "both": det["both"], "proOff": det.get("pro_off", []), "proCountries": pc, "proAll": pro_all,
            "gf": [os.path.basename(g) for g in CTX["gf"]], "useGf": CTX["use_gf"], "hint": "" if off else (T.hedge_hint(xp) or ""),
            "veg": T.vegetation_slider(xp), "status": status, "fsCur": fs["current"], "fsConts": fs["conts"], "fsCells": cells,
            "minFac": T.MIN_FAC, "minHeight": T.MIN_HEIGHT, "maps": maps, "hedgeNew": hnew, "newMaps": T.hm_new_maps(xp) if hnew else [], "running": T.xplane_running(),
            "update": tag.lstrip("vV") if tag and T.vtuple(tag) > T.vtuple(T.VERSION) else "",
            "keyNames": KEY_NAMES, "mapFileKey": MAP_FILE_KEY, "mapStates": MAP_STATES, "repo": T.REPO}


def plan(body):
    xp, targets = CTX["xp"], CTX["targets"]
    T.MUTE[0] = True
    try:
        if body.get("quick"):
            p = T.choose_settings(xp, targets, quick=True, plan_only=True)
        else:
            p = T.choose_settings(xp, targets, preset=body["preset"], plan_only=True)
    finally:
        T.MUTE[0] = False
    if p:
        b = p["bytes"]
        p["timeText"] = T.time_range(p["sec"])
        p["sizeText"] = f"{b / 2**30:.1f} GB" if b >= 2**30 else f"{max(1, round(b / 2**20))} MB"
    return p


# ---------------------------------------------------------------- jobs (Apply, Restore, ...)
def _say(text, color=""):
    JOB["log"].append(str(text))


def _ask(prompt, default=True):
    q = str(prompt).strip()
    if JOB["auto_yes"] and q.startswith("Apply now?"):
        _say(q + " yes")
        return True
    JOB["answer"] = None
    JOB["ask"] = re.sub(r"\s*\[[YyNn]/[YyNn]\]\s*$", "", q)
    while JOB["answer"] is None:
        time.sleep(0.1)
    a = JOB["answer"]
    JOB["ask"] = JOB["answer"] = None
    _say(q + (" yes" if a else " no"))
    return a


def _prog(label, i, n, pct, eta):
    JOB["prog"] = None if label is None else {"label": label, "i": i, "n": n, "pct": pct, "eta": eta}


def run_job(name, fn):
    def work():
        with LOCK:
            T.SAY_HOOK, T.ASK_HOOK, T.PROG_HOOK = _say, _ask, _prog
            try:
                fn()
                JOB["ok"] = True
            except KeyboardInterrupt:
                _say("  Stopped. Everything done so far is logged and safe.")
                JOB["ok"] = False
            except Exception as ex:
                _say(f"  ERROR: {ex}")
                T.tlog(f"ERROR: {ex!r}")
                T.tlog(traceback.format_exc().replace("\n", " | ")[-1500:])
                JOB["ok"] = False
            finally:
                T.SAY_HOOK = T.ASK_HOOK = T.PROG_HOOK = None
                T._ST_CACHE[0] = None
                JOB["prog"] = None
                JOB["done"] = True
    JOB.update({"name": name, "log": [], "prog": None, "ask": None, "answer": None, "done": False, "ok": True})
    threading.Thread(target=work, daemon=True).start()


def act(body):
    xp, targets = CTX["xp"], CTX["targets"]
    a = body.get("action")
    JOB["auto_yes"] = a in ("apply", "recommended")
    if a == "apply":
        run_job("Apply", lambda: T.choose_settings(xp, targets, preset=body["preset"]))
    elif a == "recommended":
        run_job("Recommended setup", lambda: T.choose_settings(xp, targets, quick=True))
    elif a == "restore":
        run_job("Restore original", lambda: T.restore_all(xp, targets))
    elif a == "check":
        run_job("Check & repair", lambda: T.check_repair(xp, targets))
    elif a == "switch":
        def sw():
            if T.blocked_by_xplane():
                return
            if T.switched_off(xp):
                T.switch_on(xp, targets)
                _say("  Done! You can start X-Plane now.")
            elif T.switch_off(xp, targets):
                _say("  Done! You can start X-Plane now.")
        run_job("Quick switch", sw)
    else:
        return {"error": "unknown action"}
    return {"ok": True}


# ---------------------------------------------------------------- web server
HTML_PATH = os.path.join(HERE, "xp12_forest_tweak_web.html")


class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def send(self, code, body, ctype="application/json"):
        b = body.encode("utf-8") if isinstance(body, str) else body
        self.send_response(code)
        self.send_header("Content-Type", ctype + "; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(b)))
        self.end_headers()
        self.wfile.write(b)

    def ok_token(self):
        return self.headers.get("X-Token") == TOKEN

    def do_GET(self):
        path = self.path.split("?")[0]
        if path == "/":
            if f"t={TOKEN}" not in self.path:
                return self.send(403, "Forbidden - open the address the tool printed.", "text/plain")
            with open(HTML_PATH, encoding="utf-8") as f:
                html = f.read()
            return self.send(200, html.replace("__TOKEN__", TOKEN), "text/html")
        if not self.ok_token():
            return self.send(403, "{}")
        CTX["last_ping"] = time.time()
        if path == "/api/ping":
            return self.send(200, json.dumps({"ok": True}))
        if path == "/api/boot":
            lic, _ok = license_paths()
            return self.send(200, json.dumps({"license": open(lic, encoding="utf-8", errors="replace").read() if license_needed() else "",
                                              "xp": CTX["xp"], "cands": CTX["cands"], "version": T.VERSION}))
        if path == "/api/state":
            if not CTX["xp"]:
                return self.send(200, json.dumps({"error": "no X-Plane"}))
            if not LOCK.acquire(timeout=30):
                return self.send(200, json.dumps({"busy": True}))
            try:
                return self.send(200, json.dumps(gui_state()))
            except Exception as ex:
                T.tlog(f"window state ERROR: {ex!r}")
                return self.send(200, json.dumps({"error": str(ex)}))
            finally:
                LOCK.release()
        if path == "/api/profiles":      # 1.7.1
            if not CTX["xp"]:
                return self.send(200, json.dumps({"profiles": []}))
            return self.send(200, json.dumps({"profiles": T.read_profiles(CTX["xp"])}))
        if path == "/api/update":      # 1.7.1: progress of the update in the window
            return self.send(200, json.dumps({k: UPD[k] for k in ("step", "pct", "err", "done", "running")}))
        if path == "/api/job":
            n = int((re.search(r"from=(\d+)", self.path) or [0, 0])[1])
            return self.send(200, json.dumps({"name": JOB["name"], "log": JOB["log"][n:], "next": len(JOB["log"]),
                                              "prog": JOB["prog"], "ask": JOB["ask"], "done": JOB["done"], "ok": JOB["ok"],
                                              "running": T.xplane_running()}))
        return self.send(404, "{}")

    def do_POST(self):
        if not self.ok_token():
            return self.send(403, "{}")
        CTX["last_ping"] = time.time()
        n = int(self.headers.get("Content-Length") or 0)
        try:
            body = json.loads(self.rfile.read(n) or b"{}")
        except ValueError:
            body = {}
        path = self.path.split("?")[0]
        try:
            if path == "/api/license":
                with open(license_paths()[1], "w", encoding="utf-8") as f:
                    f.write(f"accepted {time.strftime('%Y-%m-%d %H:%M:%S')} version {T.VERSION}\n")
                return self.send(200, json.dumps({"ok": True}))
            if path == "/api/xp":
                p = os.path.expanduser(str(body.get("path", "")).strip().strip("'\"").rstrip("/"))
                if not T.is_xplane(p):
                    return self.send(200, json.dumps({"error": "No X-Plane 12 folder there ('Resources/default scenery' and 'Custom Scenery' not found)."}))
                with LOCK:
                    set_xp(p)
                return self.send(200, json.dumps({"ok": True}))
            if path == "/api/usegf":
                with LOCK:
                    CTX["use_gf"] = bool(body.get("use"))
                    targets_of(CTX["xp"])
                    T._ST_CACHE[0] = None
                return self.send(200, json.dumps({"ok": True}))
            if path == "/api/plan":
                if not JOB["done"] or not LOCK.acquire(timeout=30):
                    return self.send(200, json.dumps({"busy": True}))
                try:
                    return self.send(200, json.dumps(plan(body) or {}))
                finally:
                    LOCK.release()
            if path == "/api/act":
                if not JOB["done"]:
                    return self.send(200, json.dumps({"error": "busy"}))
                return self.send(200, json.dumps(act(body)))
            if path == "/api/profiles":      # 1.7.1: save the whole list (made in the window)
                lst = [q for q in (T.profile_clean(o) for o in body.get("profiles") or [] if isinstance(o, dict)) if q]
                T.write_profiles(CTX["xp"], lst)
                return self.send(200, json.dumps({"profiles": T.read_profiles(CTX["xp"])}))
            if path == "/api/update":      # 1.7.1
                if body.get("cancel"):
                    UPD["cancel"] = True
                    return self.send(200, json.dumps({"ok": True}))
                if body.get("restart"):
                    if UPD["done"]:
                        self.send(200, json.dumps({"ok": True}))
                        threading.Thread(target=restart_same_address, args=(self.server.server_address[1],), daemon=True).start()
                    return
                rel, asset, news = update_info()
                if not rel or T.vtuple(str(rel.get("tag_name", ""))) <= T.vtuple(T.VERSION):
                    return self.send(200, json.dumps({"error": "No newer version found."}))
                info = {"version": str(rel.get("tag_name", "")).lstrip("vV"), "news": news,
                        "asset": asset.get("name", "") if asset else "", "size": int(asset.get("size") or 0) if asset else 0}
                if not asset or not str(asset.get("digest", "")).startswith("sha256:"):
                    info["error"] = "This release has no file with a checksum for in-app updates."
                    return self.send(200, json.dumps(info))
                if not JOB["done"] or UPD["running"]:
                    return self.send(200, json.dumps({"error": "busy"}))
                UPD.update(step="download", pct=0, err="", done=False, cancel=False, running=True)
                threading.Thread(target=update_run, args=(rel, asset), daemon=True).start()
                return self.send(200, json.dumps(info))
            if path == "/api/answer":
                JOB["answer"] = bool(body.get("yes"))
                return self.send(200, json.dumps({"ok": True}))
            if path == "/api/open":
                what = body.get("what")
                target = {"log": T.TOOL_LOG, "xp": CTX["xp"], "readme": next((p for p in (os.path.join(HERE, n) for n in ("README.txt", "../README.txt", "README.md", "../README.md")) if os.path.isfile(p)), None)}.get(what)
                if what == "github":
                    webbrowser.open(f"https://github.com/{T.REPO}")
                elif what == "release":
                    webbrowser.open(f"https://github.com/{T.REPO}/releases/latest")
                elif target:
                    import subprocess
                    subprocess.Popen(["open" if T.IS_MAC else "xdg-open", target])
                return self.send(200, json.dumps({"ok": True}))
            if path == "/api/quit":
                self.send(200, json.dumps({"ok": True}))
                threading.Thread(target=lambda: (time.sleep(0.3), os._exit(0)), daemon=True).start()
                return
        except Exception as ex:
            T.tlog(f"window ERROR: {ex!r}")
            return self.send(200, json.dumps({"error": str(ex)}))
        return self.send(404, "{}")


def watchdog():
    while True:
        time.sleep(30)
        if JOB["done"] and time.time() - CTX["last_ping"] > 600:
            os._exit(0)


def main():
    if "--console" in sys.argv:
        sys.argv.remove("--console")
        return T.main()
    t, CTX["upd"] = T.start_update_check()
    cands = xp_candidates()
    CTX["cands"] = cands
    if len(cands) == 1:
        set_xp(cands[0])
    port = int(os.environ.pop("XP12FT_PORT", "0") or 0)      # 1.7.1: same address after an update
    quiet = bool(os.environ.pop("XP12FT_NOBROWSER", ""))
    try:
        srv = ThreadingHTTPServer(("127.0.0.1", port), H)
    except OSError:
        srv, quiet = ThreadingHTTPServer(("127.0.0.1", 0), H), False
    url = f"http://127.0.0.1:{srv.server_address[1]}/?t={TOKEN}"
    print(f"  XP12 Forest Tweak {T.VERSION} - the window opens in your browser.")
    print(f"  If it does not: open {url}")
    print("  Keep this window open while you use the tool. It stops by itself after you close the browser tab.")
    threading.Thread(target=watchdog, daemon=True).start()
    try:
        if not quiet:
            webbrowser.open(url)
    except Exception:
        pass
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    import multiprocessing
    multiprocessing.freeze_support()
    main()
