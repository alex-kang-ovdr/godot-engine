"""Run from the unpacked RallyOn-Web folder with Python 3."""
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import os

class Handler(SimpleHTTPRequestHandler):
    extensions_map = {**SimpleHTTPRequestHandler.extensions_map, ".wasm":"application/wasm", ".pck":"application/octet-stream", ".js":"text/javascript"}

    def list_directory(self, path):
        self.send_error(404)

    def end_headers(self):
        self.send_header("Cache-Control","no-cache")
        self.send_header("X-Content-Type-Options","nosniff")
        super().end_headers()

if __name__=="__main__":
    os.chdir(Path(__file__).resolve().parent)
    with ThreadingHTTPServer(("127.0.0.1",8741), Handler) as server:
        print("RallyOn   http://127.0.0.1:8741/   Ctrl+C to stop",flush=True)
        try: server.serve_forever()
        except KeyboardInterrupt: print("Stopped")
