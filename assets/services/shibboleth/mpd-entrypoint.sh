#!/bin/bash
# Prepares the test configuration, then runs the upstream startup script
# (supervisord with Tomcat).
#
# First start: keys, the sealer, the secrets and empty user files in /data,
# the service volume. Every start: the entity ID and scope in idp.properties
# and the IdP metadata, both follow MPD_HOSTNAME.
set -euo pipefail

: "${MPD_HOSTNAME:?}"
idp=/opt/shibboleth-idp
entityid="https://$MPD_HOSTNAME/idp/shibboleth"
scope="${MPD_SCOPE:-example.org}"

mkdir -p /data/credentials /data/sp
cd /data/credentials

if [[ ! -f secrets.properties ]]; then
    for use in signing encryption; do
        "$idp/bin/keygen.sh" --hostname "$MPD_HOSTNAME" --uriAltName "$entityid" \
            --certfile "idp-$use.crt" --keyfile "idp-$use.key" >/dev/null
    done
    pass="$(head -c 24 /dev/urandom | base64 | tr -d '/+=')"
    "$idp/bin/seckeygen.sh" --storefile sealer.jks --storepass "$pass" \
        --versionfile sealer.kver --alias secret >/dev/null
    {
        sed -e "s|^idp.sealer.storePassword.*|idp.sealer.storePassword = $pass|" \
            -e "s|^idp.sealer.keyPassword.*|idp.sealer.keyPassword = $pass|" \
            "$idp/conf/mpd-secrets.properties.dist"
        echo "idp.persistentId.salt = $(head -c 32 /dev/urandom | base64)"
    } > secrets.properties
fi
[[ -f /data/users.htpasswd ]] || : > /data/users.htpasswd
[[ -f /data/users.json ]] || echo '{}' > /data/users.json

sed -e "s|^idp.entityID=.*|idp.entityID=$entityid|" \
    -e "s|^idp.scope=.*|idp.scope=$scope|" \
    -e "s|^idp.additionalProperties=.*|idp.additionalProperties=/credentials/secrets.properties|" \
    "$idp/conf/idp.properties.dist" > "$idp/conf/idp.properties"
cat >> "$idp/conf/idp.properties" <<PROPS

# mpd
idp.persistentId.sourceAttribute = samlSubjectID
PROPS

# Java trusts the mpd CA, for the metadata of mpd sites.
keytool -delete -cacerts -storepass changeit -alias mpd-ca >/dev/null 2>&1 || true
keytool -importcert -noprompt -cacerts -storepass changeit -alias mpd-ca -file /etc/mpd-ca.crt >/dev/null

cert() { sed -e '/-----/d' "$1"; }
base="https://$MPD_HOSTNAME/idp/profile/SAML2"
cat > "$idp/metadata/idp-metadata.xml" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<EntityDescriptor xmlns="urn:oasis:names:tc:SAML:2.0:metadata"
    xmlns:ds="http://www.w3.org/2000/09/xmldsig#"
    xmlns:shibmd="urn:mace:shibboleth:metadata:1.0"
    entityID="$entityid">
  <IDPSSODescriptor protocolSupportEnumeration="urn:oasis:names:tc:SAML:2.0:protocol">
    <Extensions>
      <shibmd:Scope regexp="false">$scope</shibmd:Scope>
    </Extensions>
    <KeyDescriptor use="signing">
      <ds:KeyInfo><ds:X509Data><ds:X509Certificate>
$(cert idp-signing.crt)
      </ds:X509Certificate></ds:X509Data></ds:KeyInfo>
    </KeyDescriptor>
    <KeyDescriptor use="encryption">
      <ds:KeyInfo><ds:X509Data><ds:X509Certificate>
$(cert idp-encryption.crt)
      </ds:X509Certificate></ds:X509Data></ds:KeyInfo>
    </KeyDescriptor>
    <SingleLogoutService Binding="urn:oasis:names:tc:SAML:2.0:bindings:HTTP-Redirect" Location="$base/Redirect/SLO"/>
    <SingleLogoutService Binding="urn:oasis:names:tc:SAML:2.0:bindings:HTTP-POST" Location="$base/POST/SLO"/>
    <NameIDFormat>urn:oasis:names:tc:SAML:2.0:nameid-format:transient</NameIDFormat>
    <NameIDFormat>urn:oasis:names:tc:SAML:2.0:nameid-format:persistent</NameIDFormat>
    <SingleSignOnService Binding="urn:oasis:names:tc:SAML:2.0:bindings:HTTP-Redirect" Location="$base/Redirect/SSO"/>
    <SingleSignOnService Binding="urn:oasis:names:tc:SAML:2.0:bindings:HTTP-POST" Location="$base/POST/SSO"/>
  </IDPSSODescriptor>
</EntityDescriptor>
XML

cd /
exec /usr/bin/startup.sh
