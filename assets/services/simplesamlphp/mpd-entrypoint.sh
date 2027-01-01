#!/bin/bash
# First start: the IdP key and certificate, the secret salt and an empty
# user list in /data, the service volume. Then Apache in the foreground.
set -euo pipefail

: "${MPD_HOSTNAME:?}"
mkdir -p /data/cert /data/sp /tmp/simplesamlphp

if [[ ! -f /data/cert/idp.crt ]]; then
    openssl req -x509 -newkey rsa:3072 -nodes -days 7300 -subj "/CN=$MPD_HOSTNAME" \
        -keyout /data/cert/idp.pem -out /data/cert/idp.crt 2>/dev/null
fi
[[ -f /data/secretsalt ]] || head -c 32 /dev/urandom | base64 > /data/secretsalt
[[ -f /data/users.json ]] || echo '{}' > /data/users.json
chown -R www-data /data /tmp/simplesamlphp

# PHP trusts the mpd CA, for the metadata of mpd sites.
cp /etc/mpd-ca.crt /usr/local/share/ca-certificates/mpd-ca.crt
update-ca-certificates >/dev/null 2>&1

exec apache2-foreground
