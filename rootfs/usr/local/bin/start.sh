#!/bin/sh
set -e
PORT="${PORT:-8080}"
mkdir -p /tmp/lists /etc/app/feed /tmp/app
for f in /etc/app/seeds/*.yaml; do
  b=$(basename "$f")
  [ -f "/tmp/lists/$b" ] || cp "$f" "/tmp/lists/$b"
done
sed "s/__UUID__/${APP_UUID}/g" /etc/app/core.yaml > /tmp/app/core.yaml
sed "s/__FEED_TOKEN__/${FEED_TOKEN}/g; s/__PORT__/${PORT}/g" /etc/app/edge.conf > /tmp/app/edge.conf
# generate subscription feed
DOMAIN="${APP_DOMAIN:-localhost}"
python3 - "$DOMAIN" "$APP_UUID" <<'PY'
import base64, sys, urllib.parse
domain, uuid = sys.argv[1], sys.argv[2]
countries = [l.strip() for l in open('/etc/app/seeds/countries.txt') if l.strip()]
links = []
for cc in countries:
    q = urllib.parse.urlencode(dict(encryption="none", security="tls", sni=domain, fp="chrome",
                                    type="ws", host=domain, path=f"/ch/{cc.lower()}"))
    links.append(f"vless://{uuid}@{domain}:443?{q}#{cc}-Home")
open('/etc/app/feed/list.txt','w').write(base64.b64encode(("\n".join(links)+"\n").encode()).decode())
PY
/usr/local/bin/core -d /tmp -f /tmp/app/core.yaml &
/usr/local/bin/refresh &
exec /usr/local/bin/edge run --config /tmp/app/edge.conf --adapter caddyfile
