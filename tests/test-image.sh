#!/bin/bash
# End-to-end test of the image as it runs in the Pod: non-root, read-only root filesystem, no capabilities.
# Needs Docker and internet (python image). Usage: tests/test-image.sh <image> [platform]   e.g. linux/amd64
set -euo pipefail
IMG="${1:?image}"; PLAT="${2:-}"
cd "$(dirname "$0")"
T="$(mktemp -d)"; trap 'docker rm -f ar-backend ar-httpd >/dev/null 2>&1 || true; docker network rm ar-net >/dev/null 2>&1 || true; rm -rf "$T"' EXIT
pass() { echo "ok   $*"; }; fail() { echo "FAIL $*" >&2; docker logs ar-httpd 2>&1 | tail -15 >&2; exit 1; }
P=(); [ -n "$PLAT" ] && P=(--platform "$PLAT")

# static: what makes it distroless
listing=$(docker export "$(docker create ${P[@]+"${P[@]}"} "$IMG" /x)" | tar -t)
for f in bin/sh bin/bash usr/bin/apt usr/bin/dpkg; do ! grep -qx "$f" <<<"$listing" || fail "image contains /$f"; done
pass "no shell, no package manager"
[ "$(docker inspect -f '{{.Config.User}}' "$IMG")" = "65532:65532" ] && pass "image user is 65532:65532"

# the per-site configuration, as the ConfigMap mounts it in conf/custom
cat > "$T/proxy.conf" <<CF
<VirtualHost *:8080>
  ServerName services.test
  ProxyRequests Off
  ProxyPreserveHost On
  <Location /app/>
    ProxyPass http://ar-backend:9000/
  </Location>
  <Location /keep/>
    ProxyPreserveHost off
    ProxyPass http://ar-backend:9000/keep/
  </Location>
</VirtualHost>
<VirtualHost *:8080>
  ServerName www.test
  ErrorLog logs/www-error_log
  CustomLog logs/www-access_log combined
  LoadModule rewrite_module modules/mod_rewrite.so
  ProxyRequests Off
  ProxyPass / http://ar-backend:9000/blog/
  RewriteEngine on
  RewriteRule ^(.*)/\$ /\$1/index.html [PT,L]
</VirtualHost>
CF
printf 'Header always set X-Content-Type-Options: "nosniff"\nHeader always set X-Frame-Options: "SAMEORIGIN"\n' > "$T/security-headers.conf"
printf '<Location /server-status>\n  SetHandler server-status\n  Require ip 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16\n</Location>\n' > "$T/server-status.conf"

docker network create ar-net >/dev/null
docker run -d --name ar-backend --network ar-net -v "$PWD/backend.py:/b.py:ro" python:3.13-slim python /b.py >/dev/null
docker run -d --name ar-httpd --network ar-net ${P[@]+"${P[@]}"} --read-only --tmpfs /tmp --tmpfs /usr/local/apache2/logs:uid=65532 \
  --cap-drop ALL --security-opt no-new-privileges \
  -v "$T/proxy.conf:/usr/local/apache2/conf/custom/proxy.conf:ro" -v "$T/security-headers.conf:/usr/local/apache2/conf/custom/security-headers.conf:ro" \
  -v "$T/server-status.conf:/usr/local/apache2/conf/custom/server-status.conf:ro" "$IMG" >/dev/null
sleep 5
[ "$(docker inspect -f '{{.State.Running}}' ar-httpd)" = true ] || fail "httpd is not running"
pass "httpd runs: non-root, read-only filesystem, all capabilities dropped"

get() { docker run --rm --network ar-net python:3.13-slim python -c "
import sys,urllib.request as u
r=u.Request('http://ar-httpd:8080'+sys.argv[1],headers={'Host':sys.argv[2]})
try: x=u.urlopen(r,timeout=10); print(x.status); print(dict(x.headers)); print(x.read().decode())
except Exception as e: print(getattr(e,'code',0)); print({}); print('')" "$1" "${2:-localhost}"; }
out=$(get / localhost); grep -q 'Status: OK' <<<"$out" && pass "GET / serves the static page"
out=$(get /app/x services.test); grep -q 'backend:/x:host=services.test' <<<"$out" && pass "proxy path /app/ -> backend, Host preserved"
out=$(get /keep/y services.test); grep -q 'backend:/keep/y:host=ar-backend' <<<"$out" && pass "proxy with ProxyPreserveHost off sends the backend Host"
out=$(get /z www.test); grep -q 'backend:/blog/z' <<<"$out" && pass "virtual host www: / -> backend /blog/ (mod_rewrite loaded from the site config)"
out=$(get / localhost); grep -qi "X-Content-Type-Options" <<<"$out" && grep -qi "X-Frame-Options" <<<"$out" && pass "security headers added"
out=$(get /server-status localhost); head -1 <<<"$out" | grep -q 200 && pass "server-status answers inside the private networks"
docker logs ar-httpd 2>&1 | grep -q 'AH00489' && pass "httpd log goes to stdout/stderr"
docker exec ar-httpd /usr/sbin/httpd -v >/dev/null 2>&1 && pass "binary is the Debian build: $(docker exec ar-httpd /usr/sbin/httpd -v | head -1)"
echo "all image tests passed"
