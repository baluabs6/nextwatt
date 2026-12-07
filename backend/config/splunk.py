import json
import logging
import queue
import socket
import threading
import requests


class SplunkHECHandler(logging.Handler):
    def __init__(self, url, token, source="nextwatt-django", index="main"):
        super().__init__()
        self.url = url
        self.source = source
        self.index = index
        self.host = socket.gethostname()
        self.headers = {"Authorization": f"Splunk {token}"}
        self.session = requests.Session()
        self.events = queue.Queue(maxsize=5000)
        threading.Thread(target=self._worker, daemon=True).start()

    def emit(self, record):
        event = {
            "time": record.created,
            "host": self.host,
            "source": self.source,
            "sourcetype": "_json",
            "index": self.index,
            "event": {
                "level": record.levelname,
                "logger": record.name,
                "message": self.format(record),
            },
        }
        try:
            self.events.put_nowait(event)
        except queue.Full:
            pass

    def _worker(self):
        while True:
            batch = [self.events.get()]
            while len(batch) < 50:
                try:
                    batch.append(self.events.get_nowait())
                except queue.Empty:
                    break
            try:
                self.session.post(
                    self.url,
                    data="".join(json.dumps(e) for e in batch),
                    headers=self.headers,
                    timeout=3,
                )
            except Exception:
                pass
