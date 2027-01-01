#!/bin/bash
# Prepares /data, the service volume, writes deployment.toml, then runs the
# upstream entrypoint.
#
# First start: the packaged H2 databases, a new signing key in a copy of the
# primary keystore, the truststore with that key and the mpd CA. Every
# start: deployment.toml follows MPD_HOSTNAME and the admin password.
set -euo pipefail

: "${MPD_HOSTNAME:?}"
: "${MPD_WSO2_ADMIN_PASSWORD:?}"
home=/home/wso2carbon
conf="$WSO2_SERVER_HOME/repository/conf/deployment.toml"

mkdir -p /data/security
[[ -d /data/database ]] || cp -a "$home/mpd-database.dist" /data/database

if [[ ! -f /data/security/wso2carbon.p12 ]]; then
    cp "$home/wso2carbon.p12" "$home/client-truststore.p12" /data/security/
    # The shipped key is the same in every copy of WSO2, anybody could sign
    # as this identity provider with it.
    keytool -delete -alias wso2carbon -keystore /data/security/wso2carbon.p12 -storepass wso2carbon
    keytool -genkeypair -alias wso2carbon -keyalg RSA -keysize 3072 -validity 7300 \
        -dname "CN=$MPD_HOSTNAME" -ext "SAN=dns:$MPD_HOSTNAME,dns:localhost" -keystore /data/security/wso2carbon.p12 -storepass wso2carbon \
        -keypass wso2carbon -storetype PKCS12 >/dev/null 2>&1
    keytool -exportcert -alias wso2carbon -keystore /data/security/wso2carbon.p12 -storepass wso2carbon \
        -file /tmp/wso2carbon.crt >/dev/null 2>&1
    keytool -delete -alias wso2carbon -keystore /data/security/client-truststore.p12 -storepass wso2carbon >/dev/null 2>&1 || true
    keytool -importcert -noprompt -alias wso2carbon -file /tmp/wso2carbon.crt \
        -keystore /data/security/client-truststore.p12 -storepass wso2carbon >/dev/null 2>&1
    rm -f /tmp/wso2carbon.crt
fi

# WSO2 fetches the metadata of mpd sites, which have mpd-signed certificates.
if [[ -f /etc/mpd-ca.crt ]]; then
    keytool -delete -alias mpd-local -keystore /data/security/client-truststore.p12 -storepass wso2carbon >/dev/null 2>&1 || true
    keytool -importcert -noprompt -alias mpd-local -file /etc/mpd-ca.crt \
        -keystore /data/security/client-truststore.p12 -storepass wso2carbon >/dev/null 2>&1
fi

sed -e "s|^hostname = \"localhost\"|hostname = \"$MPD_HOSTNAME\"|" \
    -e "s|^base_path = .*|base_path = \"https://\$ref{server.hostname}\"|" \
    -e "/^\[super_admin\]/,/^\[/ s|^password = .*|password = \"$MPD_WSO2_ADMIN_PASSWORD\"|" \
    "$home/mpd-deployment.toml.dist" > "$conf"
cat >> "$conf" <<TOML

# mpd: plain HTTP behind the frontdoor, which terminates TLS on 443 and says
# so in X-Forwarded-Proto. Public URLs use port 443, internal calls of the
# server to itself keep using https://localhost:9443.
[transport.https.properties]
proxyPort = 443

[catalinaValves.remoteIpValve]
enable = true
internalProxies = ".*"
remoteIpHeader = "X-Forwarded-For"
protocolHeader = "X-Forwarded-Proto"
proxiesHeader = "X-Forwarded-By"
trustedProxies = ".*"
TOML

exec "$home/docker-entrypoint.sh"
