#!/usr/bin/env python3
"""Claude Code hook: records what each session is doing, for the watch app. Prints nothing, never blocks."""
import json, os, sys, time

BASE = os.path.expanduser("~/Library/Application Support/ClaudeSaat/state")


def records(path, start, size):
    with open(path, "rb") as f:
        f.seek(0, 2)
        end = f.tell()
        f.seek(0 if start else max(0, end - size))
        for line in f.read(size).splitlines():
            try:
                yield json.loads(line)
            except ValueError:
                pass


def main():
    if os.environ.get("CLAUDE_SAAT_JOB"):
        return  # the Mac helper tracks the jobs it starts itself
    d = json.load(sys.stdin)
    sid, cwd, tr = d.get("session_id", ""), d.get("cwd", ""), d.get("transcript_path", "")
    if not sid or not all(c.isalnum() or c == "-" for c in sid):
        return
    if "/.claude-mem" in cwd or cwd.startswith(("/private/tmp", "/tmp")):
        return  # helper sessions, not the user's own work
    event = d.get("hook_event_name")
    if event == "Notification" and d.get("notification_type") not in ("permission_prompt", "elicitation_dialog"):
        return
    state = {"UserPromptSubmit": "running", "Stop": "done", "Notification": "waiting"}.get(event)
    if not state:
        return
    os.makedirs(BASE, mode=0o700, exist_ok=True)
    path = os.path.join(BASE, sid + ".json")
    try:
        with open(path) as f:
            old = json.load(f)
    except (OSError, ValueError):
        old = {}
    title, start = old.get("title", ""), old.get("start_cwd", "")
    if tr and os.path.exists(tr):
        if not start:
            start = next((r["cwd"] for r in records(tr, True, 400_000) if r.get("cwd")), "")
        for r in records(tr, False, 400_000):
            title = r.get("customTitle") or r.get("aiTitle") or title
    text = old.get("text", "")
    if state == "done":
        text = d.get("last_assistant_message") or text
    elif state == "waiting":
        text = d.get("message") or text
    else:
        text = ""
    new = {"id": sid, "state": state, "title": title or os.path.basename(start or cwd),
           "start_cwd": start or cwd, "transcript": tr, "text": text[-6000:], "at": time.time()}
    tmp = f"{path}.{os.getpid()}"
    with os.fdopen(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as f:
        json.dump(new, f, ensure_ascii=False)
    os.replace(tmp, path)
    for name in os.listdir(BASE):  # own state files only
        p = os.path.join(BASE, name)
        if time.time() - os.path.getmtime(p) > 3 * 86400:
            os.remove(p)


try:
    main()
except Exception:
    pass
