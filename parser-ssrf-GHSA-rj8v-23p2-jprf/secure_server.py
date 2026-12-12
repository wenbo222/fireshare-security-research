# Create an HTTPS listener that simulates an internal service reachable only via SSRF.

import http.server
import ssl
import base64
import os

BASE_DIR = os.path.dirname(os.path.abspath(__file__))
server_address = ('127.0.0.1', 8000)
# Minimal valid 1x1 VP8 WebP image so Fireshare's asset handler persists and serves the response.
SIMPLE_VP8_WEBP = b"UklGRiIAAABXRUJQVlA4IBYAAAAwAQCdASoBAAEADsD+JaQAA3AAAAAA"
IMAGE_BYTES = base64.b64decode(SIMPLE_VP8_WEBP)

class SSRFResponseHandler(http.server.SimpleHTTPRequestHandler):
    def do_GET(self):
        # Log the request path as proof of SSRF.
        print(f"Received request path: {self.path}")
        self.send_response(200)
        self.send_header("Content-Type", "image/webp")
        self.send_header("Content-Length", str(len(IMAGE_BYTES)))
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(IMAGE_BYTES)

httpd = http.server.HTTPServer(server_address, SSRFResponseHandler)

context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain(
    certfile=os.path.join(BASE_DIR, "cert.pem"),
    keyfile=os.path.join(BASE_DIR, "key.pem"),
)
httpd.socket = context.wrap_socket(httpd.socket, server_side=True)

print("Secure local server running on https://127.0.0.1:8000")
httpd.serve_forever()
