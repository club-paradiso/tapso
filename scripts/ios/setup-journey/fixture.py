"""Read-only loopback fixture for disposable simulator builds. No forwarding."""
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit, parse_qs

STOPS = [dict(id=f"SYN-{i}", name=name, lat=33.48 + i * .02, lng=126.52)
         for i, name in enumerate(("Alpha", "Delta", "Omega777"))]
ROUTE = dict(routeId="SYN-202", routeNo="202", start="Alpha", end="Omega777",
             topology="linear", stops=[0, 1, 2])
# Schema and label required by JejuTransitCatalog.decode. Never use this in release gates.
CATALOG = dict(schemaVersion="tapso-jeju-catalog-v1", label="OFFICIAL_DERIVED",
               catalogVersion="synthetic-setup", generatedAt="2026-12-20T00:00:00Z",
               stops=STOPS, routes=[ROUTE])


def payload(url):
    path = urlsplit(url).path
    query = parse_qs(urlsplit(url).query)
    if path == "/v1/catalog":
        return CATALOG
    if path == "/v1/routes":
        return dict(items=[dict(routeId=ROUTE["routeId"], routeNumber="202",
                                startStopName=ROUTE["start"], endStopName=ROUTE["end"])])
    if path == "/v1/stops":
        return dict(items=[dict(stopId=s["id"], name=s["name"], sequence=i + 1,
                                latitude=s["lat"], longitude=s["lng"]) for i, s in enumerate(STOPS)])
    if path == "/v1/places":
        if query.get("q") == ["000"]:
            return dict(items=[])
        places = [dict(name="Museum", address="East", lat=33.52, lng=126.52)]
        if query.get("q") == ["999"]:
            places.append(dict(name="Museum", address="West", lat=33.50, lng=126.52))
        return dict(items=places)
    if path in ("/v1/vehicles", "/v1/arrivals"):
        return dict(items=[])
    return None


def valid_setup(data):
    return (isinstance(data, dict) and data.get("routeId") == ROUTE["routeId"]
            and data.get("boardingStopSequence") == 1 and data.get("destinationStopSequence") == 3
            and data.get("riderState") == "waiting_at_stop")


class Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        # Vehicle check asks for a waiting session. Verify the choice, then
        # simulate a provider outage without storing a session or returning an ID.
        valid = False
        size = int(self.headers.get("Content-Length", "0"))
        if self.path == "/v1/sessions" and 0 < size <= 4096:
            try:
                valid = valid_setup(json.loads(self.rfile.read(size)))
            except ValueError:
                pass
        self.log_message("VALID_SETUP" if valid else "INVALID_REQUEST")
        self.send_response(503 if valid else 400)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_GET(self):
        if urlsplit(self.path).path == "/v1/places" and parse_qs(urlsplit(self.path).query).get("q") == ["666"]:
            if not getattr(self.server, "retry_requested", False):
                self.server.retry_requested = True
                self.send_error(503)
                return
        data = payload(self.path)
        body = json.dumps(data).encode()
        self.send_response(200 if data else 404)
        self.send_header("Content-Type", "application/json")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", 8796), Handler).serve_forever()
