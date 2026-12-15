"""Keep the recorder separate from the foreground and emergency stop loop."""
import json
from .quests import REY_EVENTS


class TraceWriter:
    def __init__(self, stream, started, command, version):
        self.stream = stream
        self.started = self.flush_at = started
        self.version = version
        self.operation = command["operation"]
        self.pilot = command.get("quest") in REY_EVENTS
        self.detailed = self.operation in ("shadow", "drill") or (self.operation == "hunt" and self.pilot)
        self.buffered = command["config"].get("lean", False)
        self.previous = self.phase = self.detail = None
        self.last_at = started - 1

    def observe(self, status, now, foreground):
        phase, detail = status.get("phase"), status.get("detail")
        b = status.get("obs") or {}
        pose = tuple(b.get(k) for k in ("action_name", "hunter_action_name", "hit_count", "body_attack_set"))
        near = phase == "travel" and self.pilot and b.get("mounted") and (b.get("distance") or 1e6) <= 85
        engaged = (phase in ("hunt", "shadow") or near) and b.get("target_found")
        if not (engaged and (self.detailed or pose != self.previous)
                or self.version is not None or phase != self.phase or detail != self.detail
                or status.get("intent") or status.get("xinput_receipts") or status.get("trial_stop")
                or status.get("item_request") or status.get("perf") or b.get("sharpening")
                or b.get("offset_response") or now - self.last_at >= 1):
            return
        record = dict(status, elapsed=round(now-self.started,3),foreground=foreground,operation=self.operation)
        if self.version is not None:
            record["runtime_version"] = self.version
            self.version = None
        if phase in ("hunt", "travel"):
            record.pop("supply",None)
        self.stream.write(json.dumps(record,ensure_ascii=False,separators=(",",":"))+"\n")
        if self.buffered and (now>=self.flush_at or phase!=self.phase):
            self.stream.flush()
            self.flush_at = now+.36
        self.previous,self.phase,self.detail,self.last_at = pose,phase,detail,now
