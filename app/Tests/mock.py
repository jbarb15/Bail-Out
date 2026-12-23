"""Answers like Anthropic, slowly, and checks what it is sent."""
import json, sys, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

# Conversations the server keeps, by the answer to go on from.
kept = {}

class Mock(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def plain(self, status, kind):
        body = json.dumps({"type": "error", "error": {"type": kind, "message": "no"}} if status != 200 else {"id": "m"}).encode()
        self.send_response(status); self.send_header("content-length", str(len(body))); self.end_headers(); self.wfile.write(body)
    def refused(self):
        if self.headers.get("anthropic-version") != "2026-10-21": self.plain(400, "invalid_request_error"); return True
        if self.headers.get("x-api-key") != "sk-test": self.plain(401, "authentication_error"); return True
    def do_GET(self):
        if self.refused(): return
        self.plain(200, "") if self.path == "/v1/models/claude-haiku-5-5" else self.plain(404, "not_found_error")
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["content-length"])))
        if self.refused(): return
        try:
            assert self.path == "/v1/messages" and body["stream"] and body["max_tokens"] == 8192
            betas, thread = self.headers.get("anthropic-beta", ""), body.get("thread")
            messages = body["messages"]
            if thread: assert "message-threads-2026-08-12" in betas, betas
            if thread and thread["type"] == "continue":
                assert "system" not in body and "tools" not in body
                before = kept.pop(thread["previous_message_id"], None)
                assert before, "nothing kept under this name"
                assert before[0] == (body["model"], body["output_config"], betas), "not as before"
                messages = before[1] + messages
            else: assert body["system"] and body["tools"]
            asked = messages
            # A change of effort, which is no message.
            for m in messages:
                if m["role"] == "system": assert not m["content"] and m["output_config"]["effort"] and "mid-conversation-output-config" in betas
            messages = [m for m in messages if m["role"] != "system"]
            open_ids = set()
            for m in messages:
                ids = {b["tool_use_id"] for b in m["content"] if b["type"] == "tool_result"}
                assert ids == open_ids, (ids, open_ids)
                open_ids = {b["id"] for b in m["content"] if b["type"] == "tool_use"}
                assert all(b.get("text") for b in m["content"] if b["type"] == "text")
            assert not open_ids and messages[-1]["role"] == "user"
        except AssertionError as e:
            print("mock:", repr(e), flush=True); return self.plain(400, "invalid_request_error")
        self.send_response(200); self.send_header("content-type", "text/event-stream"); self.send_header("connection", "close"); self.end_headers()
        name_ = f"msg_{len(asked)}_{time.time_ns()}"
        def say(o): self.wfile.write(f"event: {o['type']}\ndata: {json.dumps(o)}\n\n".encode()); self.wfile.flush()
        try:
            say({"type": "message_start", "message": {"id": name_, "model": body["model"], "usage": {"input_tokens": 5, "output_tokens": 1}}})
            for i, (id, name, given) in enumerate([("t1", "tap", {"target": "a", "x": 1, "y": 1, "commits": False}), ("t2", "done", {"say": "Done."})]):
                if i: time.sleep(0.8)
                say({"type": "content_block_start", "index": i, "content_block": {"type": "tool_use", "id": id, "name": name, "input": {}}})
                text = json.dumps(given)
                for part in (text[:9], text[9:]): say({"type": "content_block_delta", "index": i, "delta": {"type": "input_json_delta", "partial_json": part}})
                say({"type": "content_block_stop", "index": i})
            say({"type": "message_delta", "delta": {"stop_reason": "tool_use"}, "usage": {"output_tokens": 9}})
            if thread:
                steps = [{"type": "tool_use", "id": i, "name": n, "input": g} for i, n, g in (("t1", "tap", {}), ("t2", "done", {}))]
                kept[name_] = ((body["model"], body["output_config"], betas), asked + [{"role": "assistant", "content": steps}])
                print("mock: went on" if thread["type"] == "continue" else "mock: began", file=sys.stderr, flush=True)
            say({"type": "message_stop"})
        except OSError: pass

ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Mock).serve_forever()
