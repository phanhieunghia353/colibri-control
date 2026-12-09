#!/usr/bin/env python3
"""colibri-agent: cho cac agent khac (Codex, Antigravity, script...) goi model colibri.

Hai cach dung, chung mot bo luu phien:
  CLI : colibri-agent.cmd ask "cau hoi" [--session ten] [--system "..."] [--max-tokens N]
        colibri-agent.cmd sessions | show TEN | reset TEN | status
  MCP : colibri-agent.cmd mcp      (stdio, JSON-RPC 2.0; cong cu colibri_ask, ...)

Lich su: moi phien (--session / session) la mot file JSON trong
  <du lieu colibri>/control/agent-sessions/<ten>.json  (hoac .colibri-data/agent-sessions
  neu colibri dung che do di dong)
Goi khong kem session thi khong luu gi (hoi mot lan).

API key va cong doc tu setup.json cua colibri (env.COLI_API_KEY, port),
nen doi key khong can sua cau hinh cua Codex/Antigravity.
Chi dung thu vien chuan cua Python 3.10+.
"""
import argparse
import json
import os
import re
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.request
from datetime import datetime
from pathlib import Path

HERE = Path(__file__).resolve().parent.parent


def _find_root():
    """the colibri folder (the one with c/coli): COLIBRI_HOME, this folder, or ./colibri"""
    for d in (os.environ.get("COLIBRI_HOME"), HERE, HERE / "colibri"):
        if d and (Path(d) / "c" / "coli").is_file():
            return Path(d).resolve()
    return HERE


ROOT = _find_root()
COLI = ROOT / "c" / "coli"
# Same places as Colibri.bat: a .colibri-data folder in colibri (portable mode) when there is one,
# otherwise where colibri keeps its own setup (COLI_SETUP_HOME or %LOCALAPPDATA%\colibri).
PORTABLE = ROOT / ".colibri-data"
if PORTABLE.is_dir():
    STATE = Path(os.environ.get("COLI_SETUP_HOME") or PORTABLE / "colibri")
    DATA = PORTABLE
else:
    _base = os.environ.get("LOCALAPPDATA") or os.path.expanduser(r"~\AppData\Local")
    STATE = Path(os.environ.get("COLI_SETUP_HOME") or Path(_base) / "colibri")
    DATA = STATE / "control"
SETUP = STATE / "setup.json"
SESS_DIR = DATA / "agent-sessions"
VERSION = "1.0.0"
NAME_RE = re.compile(r"^[A-Za-z0-9_.-]{1,64}$")
DEFAULT_MAX_TOKENS = 1024


class AgentError(Exception):
    pass


# ---------------------------------------------------------------- cau hinh & HTTP
def load_setup():
    try:
        with open(SETUP, encoding="utf-8") as f:
            return json.load(f)
    except OSError:
        raise AgentError(f"Chua cai colibri (khong thay {SETUP}). "
                         f"Chay START-HERE.bat trong {ROOT} mot lan.")


def base_url(cfg):
    return f"http://127.0.0.1:{int(cfg.get('port') or 8000)}"


def api_key(cfg):
    return os.environ.get("COLI_API_KEY") or (cfg.get("env") or {}).get("COLI_API_KEY") or ""


def http(cfg, method, path, body=None, timeout=10):
    req = urllib.request.Request(base_url(cfg) + path, method=method)
    key = api_key(cfg)
    if key:
        req.add_header("Authorization", f"Bearer {key}")
    data = None
    if body is not None:
        data = json.dumps(body, ensure_ascii=False).encode("utf-8")
        req.add_header("Content-Type", "application/json; charset=utf-8")
    try:
        with urllib.request.urlopen(req, data=data, timeout=timeout) as r:
            return json.loads(r.read().decode("utf-8") or "{}")
    except urllib.error.HTTPError as e:
        detail = e.read().decode("utf-8", "replace")[:500]
        if e.code == 401:
            raise AgentError("API key sai hoac thieu (401). Kiem tra env.COLI_API_KEY trong setup.json.")
        raise AgentError(f"colibri tra loi loi {e.code}: {detail}")


def health(cfg):
    try:
        h = http(cfg, "GET", "/health", timeout=2)
        return h if h.get("status") == "ok" else None
    except Exception:  # noqa: BLE001
        return None


def _coli_env():
    env = dict(os.environ)
    if PORTABLE.is_dir():
        env["LOCALAPPDATA"] = str(PORTABLE)
    env["PYTHONUTF8"] = "1"
    env["PYTHONIOENCODING"] = "utf-8"
    return env


def _start_once(log):
    p = subprocess.run([sys.executable, str(COLI), "start", "--json", "--no-browser"],
                       capture_output=True, text=True, encoding="utf-8", errors="replace",
                       env=_coli_env(), timeout=900)
    try:
        return json.loads(p.stdout)
    except ValueError:
        log(f"coli start khong tra JSON: {(p.stdout or p.stderr)[-300:]}")
        return None


def _last_log(n=5):
    f = STATE / "logs" / "serve.log"
    try:
        return f.read_text(encoding="utf-8", errors="replace").splitlines()[-n:]
    except OSError:
        return []


def ensure_server(cfg, log=lambda s: None, wait=900):
    """Bat colibri neu dang tat; cho den khi san sang."""
    if health(cfg):
        return
    log("colibri dang tat, dang bat va nap model...")
    res = _start_once(log)
    if res is None and any("RAM budget cannot hold" in l for l in _last_log()):
        # che do tu dong de danh qua it RAM: thu lai voi ngan sach dat tay (giong menu)
        free_gb = _free_ram_gb()
        ram = int(min(16, free_gb - 2))
        if ram >= 9:
            log(f"thieu RAM o che do tu dong, thu lai voi ngan sach {ram} GB")
            orig = SETUP.read_text(encoding="utf-8")
            try:
                c2 = json.loads(orig)
                c2["args"] = [a for a in c2.get("args", []) if a] + ["--ram", str(ram)]
                SETUP.write_text(json.dumps(c2, indent=2, ensure_ascii=False), encoding="utf-8")
                res = _start_once(log)
            finally:
                SETUP.write_text(orig, encoding="utf-8")
    deadline = time.time() + wait
    while time.time() < deadline:
        if health(cfg):
            return
        time.sleep(1)
    tail = " | ".join(_last_log(3))
    raise AgentError(f"Khong bat duoc colibri. Log: {tail}")


def _free_ram_gb():
    if sys.platform == "win32":
        import ctypes

        class MS(ctypes.Structure):
            _fields_ = [("len", ctypes.c_ulong), ("load", ctypes.c_ulong), ("total", ctypes.c_ulonglong),
                        ("avail", ctypes.c_ulonglong), ("tp", ctypes.c_ulonglong), ("ap", ctypes.c_ulonglong),
                        ("tv", ctypes.c_ulonglong), ("av", ctypes.c_ulonglong), ("ae", ctypes.c_ulonglong)]
        m = MS()
        m.len = ctypes.sizeof(MS)
        ctypes.windll.kernel32.GlobalMemoryStatusEx(ctypes.byref(m))
        return m.avail / 2**30
    return 0.0


def model_id(cfg):
    # hoi lai moi lan: nguoi dung co the doi model trong menu khi MCP server van chay
    data = http(cfg, "GET", "/v1/models").get("data") or []
    return data[0]["id"] if data else "default"


# ---------------------------------------------------------------- phien hoi thoai
_lock = threading.Lock()


def _sess_path(name):
    if not NAME_RE.match(name or ""):
        raise AgentError("Ten session chi gom chu, so, '_', '-', '.' (toi da 64 ky tu).")
    return SESS_DIR / f"{name}.json"


def load_session(name):
    p = _sess_path(name)
    if p.exists():
        return json.loads(p.read_text(encoding="utf-8"))
    now = datetime.now().isoformat(timespec="seconds")
    return {"session": name, "created": now, "updated": now, "system": None, "messages": [],
            "turns": 0, "tokens_in": 0, "tokens_out": 0}


def save_session(s):
    SESS_DIR.mkdir(parents=True, exist_ok=True)
    p = _sess_path(s["session"])
    tmp = p.with_suffix(".tmp")
    tmp.write_text(json.dumps(s, ensure_ascii=False, indent=1), encoding="utf-8")
    os.replace(tmp, p)


def list_sessions():
    out = []
    if SESS_DIR.exists():
        for p in sorted(SESS_DIR.glob("*.json"), key=lambda q: q.stat().st_mtime, reverse=True):
            try:
                s = json.loads(p.read_text(encoding="utf-8"))
            except ValueError:
                continue
            last = next((m["content"] for m in reversed(s.get("messages", [])) if m["role"] == "user"), "")
            out.append({"session": s["session"], "turns": s.get("turns", 0), "updated": s.get("updated"),
                        "messages": len(s.get("messages", [])), "last_question": last[:80],
                        "file": str(p)})
    return out


def reset_session(name):
    p = _sess_path(name)
    if p.exists():
        p.unlink()
        return True
    return False


def _est_tokens(text):
    return len(text) // 3 + 4  # uoc luong tho, du an toan cho tieng Viet


def _trim(messages, budget):
    """Bo bot cac luot cu nhat (giu system) cho vua ngu canh."""
    sys_msgs = [m for m in messages if m["role"] == "system"]
    rest = [m for m in messages if m["role"] != "system"]
    dropped = 0
    while len(rest) > 1 and sum(_est_tokens(m["content"]) for m in sys_msgs + rest) > budget:
        rest.pop(0)
        dropped += 1
        while rest and rest[0]["role"] != "user":  # bat dau lai tu mot cau hoi
            rest.pop(0)
            dropped += 1
    return sys_msgs + rest, dropped


_THINK_RE = re.compile(r"<think>.*?</think>\s*", re.S)


def ask(prompt, session=None, system=None, max_tokens=DEFAULT_MAX_TOKENS, think=False,
        temperature=None, log=lambda s: None):
    if not prompt or not prompt.strip():
        raise AgentError("prompt rong.")
    cfg = load_setup()
    ensure_server(cfg, log)
    h = health(cfg) or {}
    ctx = int(h.get("context_tokens") or 32768)
    with _lock:
        s = load_session(session) if session else None
    if s is not None and system:
        s["system"] = system
    sys_text = system or (s or {}).get("system")
    history = list(s["messages"]) if s else []
    msgs = ([{"role": "system", "content": sys_text}] if sys_text else []) + history + \
           [{"role": "user", "content": prompt}]
    msgs, dropped = _trim(msgs, ctx - int(max_tokens) - 512)
    body = {"model": model_id(cfg), "messages": msgs, "max_tokens": int(max_tokens), "stream": False,
            "enable_thinking": bool(think)}
    if temperature is not None:
        body["temperature"] = float(temperature)
    t0 = time.time()
    try:
        r = http(cfg, "POST", "/v1/chat/completions", body, timeout=3600)
    except (AgentError, OSError) as e:
        # server bi tat giua chung (dong menu, khoi dong lai...): bat lai va thu them mot lan
        if "401" in str(e) or (health(cfg) and "shutting down" not in str(e)):
            raise
        log(f"colibri dung giua chung ({str(e)[:80]}), bat lai va thu lai...")
        time.sleep(3)
        ensure_server(cfg, log)
        t0 = time.time()
        r = http(cfg, "POST", "/v1/chat/completions", body, timeout=3600)
    secs = time.time() - t0
    choice = (r.get("choices") or [{}])[0]
    msg = choice.get("message") or {}
    answer = _THINK_RE.sub("", msg.get("content") or "").strip()
    usage = r.get("usage") or {}
    out_tok = usage.get("completion_tokens") or 0
    if s is not None:
        with _lock:
            s2 = load_session(session)  # doc lai: co the co luot khac vua ghi
            if system:
                s2["system"] = system
            s2["messages"] += [{"role": "user", "content": prompt}, {"role": "assistant", "content": answer}]
            s2["turns"] = s2.get("turns", 0) + 1
            s2["tokens_in"] = s2.get("tokens_in", 0) + (usage.get("prompt_tokens") or 0)
            s2["tokens_out"] = s2.get("tokens_out", 0) + out_tok
            s2["updated"] = datetime.now().isoformat(timespec="seconds")
            save_session(s2)
            s = s2
    return {"answer": answer, "session": session, "turn": (s or {}).get("turns"),
            "finish_reason": choice.get("finish_reason"), "seconds": round(secs, 1),
            "tokens_per_second": round(out_tok / secs, 2) if secs > 0 and out_tok else None,
            "usage": usage, "history_dropped_messages": dropped,
            "reasoning": msg.get("reasoning_content") if think else None}


def status():
    cfg = load_setup()
    h = health(cfg)
    return {"state": "ready" if h else "stopped", "base_url": base_url(cfg) + "/v1",
            "model": model_id(cfg) if h else None, "context_tokens": (h or {}).get("context_tokens"),
            "api_key_set": bool(api_key(cfg)), "sessions_dir": str(SESS_DIR),
            "queue": (h or {}).get("scheduler")}


# ---------------------------------------------------------------- MCP (stdio)
TOOLS = [
    {"name": "colibri_ask",
     "description": ("Ask the local colibri model (running on this PC) and get its answer. "
                     "It is private and free but can be SLOW: its speed depends on this PC (on a CPU, often a "
                     "few to ~10 tokens/second, and long prompts take a while to read); keep prompts focused "
                     "and max_tokens modest. The `colibri_status` tool shows the model in use. Pass `session` to keep a "
                     "multi-turn conversation: the history is stored on disk under that name and sent back "
                     "to the model on every call. Without `session` the call is one-off and nothing is stored. "
                     "The server is started automatically if it is off (loading takes ~10-60 s)."),
     "inputSchema": {"type": "object", "properties": {
         "prompt": {"type": "string", "description": "The question or task for the model."},
         "session": {"type": "string", "description": "Optional conversation name (letters, digits, _ - .) to remember context across calls."},
         "system": {"type": "string", "description": "Optional system instruction; stored with the session."},
         "max_tokens": {"type": "integer", "description": f"Answer length limit (default {DEFAULT_MAX_TOKENS})."},
         "think": {"type": "boolean", "description": "Let the model reason before answering (slower). Default false."}},
         "required": ["prompt"]}},
    {"name": "colibri_sessions",
     "description": "List the stored colibri conversations (name, number of turns, last question, file).",
     "inputSchema": {"type": "object", "properties": {}}},
    {"name": "colibri_reset",
     "description": "Delete a stored colibri conversation so the next call with that name starts fresh.",
     "inputSchema": {"type": "object", "properties": {"session": {"type": "string"}}, "required": ["session"]}},
    {"name": "colibri_status",
     "description": "Whether the colibri server is running, its model, context size and queue.",
     "inputSchema": {"type": "object", "properties": {}}},
]


def _call_tool(name, args):
    if name == "colibri_ask":
        return ask(args.get("prompt", ""), args.get("session") or None, args.get("system") or None,
                   int(args.get("max_tokens") or DEFAULT_MAX_TOKENS), bool(args.get("think", False)),
                   log=lambda m: print(f"[colibri-agent] {m}", file=sys.stderr, flush=True))
    if name == "colibri_sessions":
        return {"sessions": list_sessions(), "sessions_dir": str(SESS_DIR)}
    if name == "colibri_reset":
        return {"session": args.get("session"), "deleted": reset_session(args.get("session", ""))}
    if name == "colibri_status":
        return status()
    raise KeyError(name)


def mcp_main():
    out_lock = threading.Lock()

    def send(obj):
        with out_lock:
            sys.stdout.write(json.dumps(obj, ensure_ascii=False) + "\n")
            sys.stdout.flush()

    def handle_call(rid, params):
        name = params.get("name")
        args = params.get("arguments") or {}
        try:
            res = _call_tool(name, args)
            text = res["answer"] if name == "colibri_ask" else json.dumps(res, ensure_ascii=False, indent=1)
            if name == "colibri_ask":
                meta = {k: v for k, v in res.items() if k not in ("answer", "reasoning")}
                text += "\n\n---\n" + json.dumps(meta, ensure_ascii=False)
            send({"jsonrpc": "2.0", "id": rid, "result": {
                "content": [{"type": "text", "text": text}], "structuredContent": res, "isError": False}})
        except KeyError:
            send({"jsonrpc": "2.0", "id": rid, "error": {"code": -32602, "message": f"Unknown tool: {name}"}})
        except Exception as e:  # noqa: BLE001
            send({"jsonrpc": "2.0", "id": rid, "result": {
                "content": [{"type": "text", "text": f"Error: {e}"}], "isError": True}})

    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            msg = json.loads(line)
        except ValueError:
            send({"jsonrpc": "2.0", "id": None, "error": {"code": -32700, "message": "Parse error"}})
            continue
        method, rid, params = msg.get("method"), msg.get("id"), msg.get("params") or {}
        if rid is None:  # notification
            continue
        if method == "initialize":
            pv = params.get("protocolVersion") or "2025-06-18"
            send({"jsonrpc": "2.0", "id": rid, "result": {
                "protocolVersion": pv, "capabilities": {"tools": {"listChanged": False}},
                "serverInfo": {"name": "colibri-agent", "version": VERSION},
                "instructions": "colibri_ask sends a prompt to a local model on this PC. Use `session` to keep context."}})
        elif method == "ping":
            send({"jsonrpc": "2.0", "id": rid, "result": {}})
        elif method == "tools/list":
            send({"jsonrpc": "2.0", "id": rid, "result": {"tools": TOOLS}})
        elif method == "tools/call":
            threading.Thread(target=handle_call, args=(rid, params), daemon=True).start()
        else:
            send({"jsonrpc": "2.0", "id": rid, "error": {"code": -32601, "message": f"Method not found: {method}"}})


# ---------------------------------------------------------------- CLI
def main(argv=None):
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(encoding="utf-8")
        except Exception:  # noqa: BLE001
            pass
    ap = argparse.ArgumentParser(prog="colibri-agent", description="Goi model colibri tu agent/script.")
    sub = ap.add_subparsers(dest="cmd", required=True)
    a = sub.add_parser("ask", help="hoi model; in cau tra loi ra stdout")
    a.add_argument("prompt", help="cau hoi; '-' de doc tu stdin")
    a.add_argument("--session", "-s", help="ten phien de nho ngu canh giua cac lan goi")
    a.add_argument("--system", help="chi dan he thong (luu cung phien)")
    a.add_argument("--max-tokens", type=int, default=DEFAULT_MAX_TOKENS)
    a.add_argument("--think", action="store_true", help="cho model suy nghi truoc (cham hon)")
    a.add_argument("--json", action="store_true", help="in ket qua day du dang JSON")
    sub.add_parser("sessions", help="liet ke cac phien da luu")
    sh = sub.add_parser("show", help="in lich su mot phien")
    sh.add_argument("session")
    r = sub.add_parser("reset", help="xoa mot phien")
    r.add_argument("session")
    sub.add_parser("status", help="trang thai server")
    sub.add_parser("mcp", help="chay MCP server tren stdio")
    args = ap.parse_args(argv)

    try:
        if args.cmd == "mcp":
            mcp_main()
            return 0
        if args.cmd == "ask":
            prompt = sys.stdin.read() if args.prompt == "-" else args.prompt
            res = ask(prompt, args.session, args.system, args.max_tokens, args.think,
                      log=lambda m: print(f"[colibri-agent] {m}", file=sys.stderr, flush=True))
            if args.json:
                print(json.dumps(res, ensure_ascii=False, indent=1))
            else:
                print(res["answer"])
            return 0
        if args.cmd == "sessions":
            print(json.dumps(list_sessions(), ensure_ascii=False, indent=1))
            return 0
        if args.cmd == "show":
            p = _sess_path(args.session)
            if not p.exists():
                raise AgentError(f"Khong co phien '{args.session}'.")
            s = json.loads(p.read_text(encoding="utf-8"))
            if s.get("system"):
                print(f"[system] {s['system']}\n")
            for m in s["messages"]:
                print(f"[{m['role']}] {m['content']}\n")
            return 0
        if args.cmd == "reset":
            print("da xoa" if reset_session(args.session) else "khong co phien nay")
            return 0
        if args.cmd == "status":
            print(json.dumps(status(), ensure_ascii=False, indent=1))
            return 0
    except AgentError as e:
        print(f"colibri-agent: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
