#!/bin/bash
# Keeps the service provider metadata current: every registered
# /data/sp/<key>.url is fetched, and a changed document replaces the one in
# the configuration. Test sites regenerate their certificate in every
# scenario, the portal reloads the configuration within a second.
#
# mpd-refresh-sp.sh [<key>]   refresh one or all providers once
# mpd-refresh-sp.sh --loop    refresh all every second, forever
set -uo pipefail

cli=/usr/share/lemonldap-ng/bin/lemonldap-ng-cli

normalise() {
    perl -0777 -pe 's{<ds:Signature\b.*?</ds:Signature>}{}s; s{\sID="[^"]*"}{}'
}

refresh() {
    local key=$1 url xml
    url=$(cat "/data/sp/$key.url") || return
    xml=$(curl -sf --max-time 5 "$url") || return
    # Signed metadata gets a new ID and signature at every request, only a
    # change of the rest counts.
    if [[ -f "/data/sp/$key.xml" ]] && [[ "$(printf '%s' "$xml" | normalise)" == "$(normalise < "/data/sp/$key.xml")" ]]; then
        return
    fi
    printf '%s' "$xml" > "/data/sp/$key.xml"
    # The metadata and what the portal sends, with urn:oid names like the
    # shibboleth service, written together: the configuration drops
    # attributes of a provider without metadata. Everything else keeps the
    # defaults of a new provider.
    perl -MJSON -e '
        my ($key, $file) = @ARGV;
        local $/; open my $f, "<", $file or die; my $xml = <$f>;
        my $uri = "urn:oasis:names:tc:SAML:2.0:attrname-format:uri";
        my %names = (
            mail => "urn:oid:0.9.2342.19200300.100.1.3",
            givenName => "urn:oid:2.5.4.42",
            sn => "urn:oid:2.5.4.4",
            cn => "urn:oid:2.5.4.3",
            eppn => "urn:oid:1.3.6.1.4.1.5923.1.1.1.6",
            subjectId => "urn:oasis:names:tc:SAML:attribute:subject-id",
        );
        print encode_json({
            samlSPMetaDataXML => { $key => { samlSPMetaDataXML => $xml } },
            samlSPMetaDataExportedAttributes => {
                $key => { map { $_ => "0;$names{$_};$uri;$_" } keys %names },
            },
        });
    ' "$key" "/data/sp/$key.xml" > "/tmp/mpd-sp-$key.json"
    $cli -yes 1 -log "mpd metadata $key" merge "/tmp/mpd-sp-$key.json" >/dev/null 2>&1
    rm -f "/tmp/mpd-sp-$key.json"
    # Every save is a new configuration version, Behat makes one per
    # scenario; keep the newest 20.
    ls -1v /data/conf/lmConf-*.json | head -n -20 | xargs -r rm -f
    chown -R www-data:www-data /data/conf /data/sp
}

all() {
    local f
    for f in /data/sp/*.url; do
        [[ -e "$f" ]] && refresh "$(basename "$f" .url)"
    done
}

case "${1:-}" in
    --loop) while sleep 1; do all; done ;;
    "") all ;;
    *) refresh "$1" ;;
esac
