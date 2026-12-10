"""Offline tests of the flight logbook index and the replay log server."""
import json
import sys
import tempfile
import threading
import unittest
from pathlib import Path
from urllib.error import HTTPError
from urllib.request import Request, urlopen

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools" / "flight-replay"))

import logbook  # noqa: E402
import serve  # noqa: E402

HEADER = ("schema,session,ut,program,body,step,vessel_status,latitude,longitude,altitude,"
          "radar_altitude,surface_speed,vertical_speed")


def write_flight(root, name, samples, events=()):
    folder = root / name
    folder.mkdir()
    rows = [HEADER] + [f"40,{name},{ut},reentry,Kerbin,landing,{status},0,-74,{alt},{radar},{speed},{vs}"
                       for ut, status, alt, radar, speed, vs in samples]
    (folder / "flight.csv").write_text("\n".join(rows) + "\n", encoding="utf-8")
    lines = ["schema,session,ut,mission_time,program,event,detail"]
    lines += [f"40,{name},1,1,reentry,{event},{detail}" for event, detail in events]
    (folder / "events.csv").write_text("\n".join(lines) + "\n", encoding="utf-8")
    return folder


class LogbookTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        write_flight(self.root, "flight_2",
                     [(1, "FLYING", 90, 20, 80, -3), (5, "FLYING", 75, 5, 75, -2),
                      (6, "LANDED", 71, 1, 70, -1), (20, "LANDED", 71, 1, 0, 0)],
                     [("runway_selected", "location=KSC|runway=09")])
        write_flight(self.root, "flight_10", [(1, "FLYING", 400, 300, 200, -50),
                                              (2, "FLYING", 120, 40, 200, -80)])
        write_flight(self.root, "flight_11", [])

    def test_outcomes_and_numeric_order(self):
        flights = logbook.refresh(self.root)
        self.assertEqual([f["id"] for f in flights], ["flight_2", "flight_10", "flight_11"])
        self.assertEqual([f["outcome"] for f in flights],
                         ["landed", "crash-suspected", "no-telemetry"])
        self.assertEqual(flights[0]["runway"], "KSC 09")
        self.assertEqual(flights[0]["touchdowns"][0]["sink"], 2.0)

    def test_cache_follows_changes_and_deletion(self):
        logbook.refresh(self.root)
        with open(self.root / "flight_11" / "flight.csv", "a", encoding="utf-8") as handle:
            handle.write("40,flight_11,1,ascent,Kerbin,launch,LANDED,0,0,70,1,0,0\n40,flight_11,2,par")
        (self.root / "flight_10" / "flight.csv").unlink()
        (self.root / "flight_10" / "events.csv").unlink()
        (self.root / "flight_10").rmdir()
        flights = logbook.refresh(self.root)
        self.assertEqual([f["id"] for f in flights], ["flight_2", "flight_11"])
        self.assertEqual(flights[1]["samples"], 1, "the half-written line is ignored")

    def test_descriptions_survive_merge_and_reach_markdown(self):
        flights = logbook.refresh(self.root)
        source = self.root / "written"
        source.mkdir()
        (source / "a.json").write_text(json.dumps({
            "flight_2": {"summary": "Landed | at KSC", "tags": ["landed"]},
            "flight_999": {"summary": "no such flight"}}), encoding="utf-8")
        logbook.merge_descriptions(self.root, flights, source)
        self.assertEqual(list(logbook.descriptions(self.root)), ["flight_2"])
        self.assertIn("Landed / at KSC", (self.root / "_logbook" / "LOGBOOK.md").read_text(encoding="utf-8"))

    def test_tail_returns_whole_lines_and_restarts_after_truncation(self):
        path = self.root / "growing.csv"
        path.write_bytes(b"a,b\n1,2\n3,")
        data, offset, size = serve.tail(path, 0)
        self.assertEqual((data, offset, size), (b"a,b\n1,2\n", 8, 10))
        with open(path, "ab") as handle:
            handle.write(b"4\n")
        self.assertEqual(serve.tail(path, offset)[0], b"3,4\n")
        path.write_bytes(b"new\n")
        self.assertEqual(serve.tail(path, 999)[0], b"new\n")

    def test_server_api_and_host_check(self):
        server = serve.make_server(0, self.root)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        base = f"http://127.0.0.1:{server.server_address[1]}"

        def get(path, **headers):
            return urlopen(Request(base + path, headers=headers), timeout=10)

        live = json.load(get("/api/live"))
        self.assertIsNotNone(live["active"], "a just-written log counts as live")
        self.assertEqual(len(json.load(get("/api/logbook"))["flights"]), 3)
        self.assertTrue(get("/api/log/flight_2/flight.csv").read().startswith(b"schema,"))
        tail = get("/api/tail/flight_2/events?offset=0")
        self.assertGreater(int(tail.headers["X-Next-Offset"]), 0)
        for path, headers, status in (("/api/log/flight_2/../../x", {}, 404),
                                      ("/api/log/flight_77/flight.csv", {}, 404),
                                      ("/api/live", {"Host": "example.com"}, 403),
                                      ("/api/speak?voice=nobody&text=hi", {}, 400),
                                      ("/api/speak?voice=ryan&text=", {}, 400),
                                      ("/api/speak?voice=ryan&text=" + "x" * 401, {}, 400),
                                      ("/api/speak?voice=ryan&text=hi&speed=3", {}, 400),
                                      ("/api/speak?voice=ryan&text=hi&speed=fast", {}, 400)):
            with self.assertRaises(HTTPError) as caught:
                get(path, **headers)
            self.assertEqual(caught.exception.code, status, path)

    def test_speech_serves_cached_audio(self):
        original = serve.SPEECH_CACHE
        serve.SPEECH_CACHE = self.root / "speech"
        self.addCleanup(setattr, serve, "SPEECH_CACHE", original)
        cached = serve.speech_cache_path("ryan", "Flight, Tower.")
        cached.parent.mkdir()
        cached.write_bytes(b"RIFF-test")
        server = serve.make_server(0, self.root)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        base = f"http://127.0.0.1:{server.server_address[1]}"
        reply = urlopen(Request(base + "/api/speak?voice=ryan&text=Flight%2C%20Tower."), timeout=10)
        self.assertEqual(reply.headers["Content-Type"], "audio/wav")
        self.assertEqual(reply.read(), b"RIFF-test")


if __name__ == "__main__":
    unittest.main()
