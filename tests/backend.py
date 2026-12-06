"""Test backend for the proxy: answers every path with 'backend:<path>:host=<Host header>'."""
import http.server
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        b=('backend:%s:host=%s' % (self.path, self.headers.get('Host'))).encode()
        self.send_response(200); self.send_header('Content-Length', str(len(b))); self.end_headers(); self.wfile.write(b)
    def log_message(self,*a): pass
http.server.ThreadingHTTPServer(('0.0.0.0',9000),H).serve_forever()
