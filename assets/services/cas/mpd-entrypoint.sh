#!/bin/bash
# Prepares /data, the service volume, trusts the mpd CA, then runs CAS.
#
# First start: empty users file and service directory. CAS itself creates
# the SAML keys and the IdP metadata in /data/saml.
set -euo pipefail

: "${MPD_HOSTNAME:?}"

mkdir -p /data/services /data/saml
[[ -f /data/users.json ]] || echo '{"@class": "java.util.LinkedHashMap"}' > /data/users.json

# CAS fetches the metadata of mpd sites, which have mpd-signed certificates.
if [[ -f /etc/mpd-ca.crt ]]; then
    keytool -delete -noprompt -alias mpd-local -cacerts -storepass changeit >/dev/null 2>&1 || true
    keytool -importcert -noprompt -alias mpd-local -file /etc/mpd-ca.crt -cacerts -storepass changeit >/dev/null
fi

cd /opt/cas
# shellcheck disable=SC2086
exec java ${JAVA_OPTS:-} -jar cas.war
