#!/usr/bin/env python3
"""Stands in for the paid Plan AI services while running on the emulators (env/emulator.json).

    python3 tool/fake_ai.py

Draws a simple picture for every request. Nothing leaves this computer. Add "fail" to a room request
or a plan change to see the failure screens.
"""
import json
import random
import struct
import time
import zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from itertools import count

PORT, DELAY = 8090, 4
pictures, number = {}, count(1)


def png(width, height, rects):
    rows = [bytearray(b"\xff\xff\xff" * width) for _ in range(height)]
    for x, y, w, h, color in rects:
        for row in rows[max(y, 0):min(y + h, height)]:
            row[x * 3:(x + w) * 3] = bytes(color) * w
    raw = b"".join(b"\0" + bytes(r) for r in rows)
    chunk = lambda kind, data: struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))


def floor_plan():
    x, y, wall = random.randrange(420, 760, 40), random.randrange(320, 560, 40), (30, 41, 59)
    floors = [(60, 60, x - 60, y - 60, (244, 226, 200)), (x, 60, 1140 - x, y - 60, (222, 236, 240)),
              (60, y, x - 60, 840 - y, (226, 238, 220)), (x, y, 1140 - x, 840 - y, (240, 224, 232))]
    walls = [(60, 60, 1080, 12, wall), (60, 828, 1080, 12, wall), (60, 60, 12, 780, wall), (1128, 60, 12, 780, wall),
             (x, 60, 12, 260, wall), (x, y + 90, 12, 840 - y - 90, wall), (60, y, x - 200, 12, wall), (x + 120, y, 1020 - x, 12, wall)]
    return png(1200, 900, floors + walls)


def room():
    tone = lambda: tuple(random.randrange(110, 235) for _ in range(3))
    return png(1200, 900, [(0, 0, 1200, 600, tone()), (0, 600, 1200, 300, tone()), (800, 120, 260, 300, (214, 234, 248)),
                           (180, 470, 520, 210, tone()), (220, 420, 440, 90, tone()), (820, 620, 200, 90, tone())])


class Handler(BaseHTTPRequestHandler):
    def answer(self, status, body, kind="application/json"):
        data = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        picture = pictures.get(self.path)
        self.answer(200 if picture else 404, picture or b"", "image/png")

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if not self.headers.get("Authorization", "").startswith("Bearer ey"):
            return self.answer(401, {"error": "Sign in"})
        if self.path.startswith("/relevant"):
            return self.answer(200, {"status": False, "docs": []})
        time.sleep(DELAY)
        if self.path in ("/describe", "/compare"):
            return self.answer(200, {"response": json.dumps({
                "detailedcontent": {"builtupArea": "1500 sqft", "totalCarpetArea": "1210 sqft", "bedrooms": 3, "attachedBathrooms": 2,
                                    "kitchenSize": "Medium", "livingRoomSize": "Large", "pujaRoom": "Yes", "parkingSpaces": 1, "remarks": ""},
                "description": {"bedrooms": 3}, "aiChanges": "The kitchen is wider and the hall opens onto it.",
                "suggestedPrompt": "Add a covered balcony to the main bedroom."})})
        prompt = body.get("prompt", "")
        if '"fail"' in prompt.lower() or "general request: fail" in prompt.lower():
            return self.answer(500, {"error": "internal"})
        path = f"/picture{next(number)}-{int(time.time())}.png"
        pictures[path] = room() if self.path == "/room" else floor_plan()
        url = f"http://{self.headers['Host']}{path}"
        self.answer(200, {"imageUrl": url} if self.path == "/room" else {"imageurl": url})


print(f"Plan AI stand-in on http://localhost:{PORT}")
ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
