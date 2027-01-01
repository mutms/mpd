#!/bin/bash
# Prepares /data, the service volume, applies the test configuration, then
# runs the portal (FastCGI server), nginx and the metadata refresher.
#
# First start: the packaged configuration, the SAML signing key and an empty
# user database. Every start: the host names, the user database settings and
# the SAML keys are set again, they follow MPD_HOSTNAME.
set -euo pipefail

: "${MPD_HOSTNAME:?}"
cli=/usr/share/lemonldap-ng/bin/lemonldap-ng-cli

mkdir -p /data/conf /data/saml /data/sp
if ! ls /data/conf/lmConf-*.json >/dev/null 2>&1; then
    cp /usr/share/lemonldap-ng/mpd-lmConf-1.json.dist /data/conf/lmConf-1.json
    # No protected applications, the portal is only an identity provider.
    $cli -yes 1 -log 'mpd first start' del locationRules exportedHeaders vhostOptions >/dev/null 2>&1
fi
if [[ ! -f /data/saml/idp.key ]]; then
    openssl req -x509 -newkey rsa:3072 -nodes -days 7300 -subj "/CN=$MPD_HOSTNAME" \
        -keyout /data/saml/idp.key -out /data/saml/idp.crt 2>/dev/null
fi
if [[ ! -f /data/users.db ]]; then
    sqlite3 /data/users.db 'CREATE TABLE users (uid TEXT PRIMARY KEY, password TEXT NOT NULL,
        mail TEXT, givenName TEXT, sn TEXT, cn TEXT, eppn TEXT, subjectId TEXT)'
fi
chown -R www-data:www-data /data

# LemonLDAP::NG fetches the metadata of mpd sites, which have mpd-signed
# certificates.
if [[ -f /etc/mpd-ca.crt ]]; then
    cp /etc/mpd-ca.crt /usr/local/share/ca-certificates/mpd-local.crt
    update-ca-certificates >/dev/null 2>&1
fi

perl -MJSON -e '
    my ($host) = @ARGV;
    local $/;
    open my $k, "<", "/data/saml/idp.key" or die; my $key = <$k>;
    open my $c, "<", "/data/saml/idp.crt" or die; my $crt = <$c>;
    my $dbi = "dbi:SQLite:dbname=/data/users.db";
    print JSON->new->canonical->encode({
        portal => "https://$host/",
        domain => $host,
        securedCookie => 1,
        authentication => "DBI",
        userDB => "Same",
        passwordDB => "DBI",
        dbiAuthChain => $dbi, dbiAuthUser => "", dbiAuthPassword => "",
        dbiAuthTable => "users", dbiAuthLoginCol => "uid", dbiAuthPasswordCol => "password",
        dbiUserChain => $dbi, dbiUserUser => "", dbiUserPassword => "", dbiUserTable => "users",
        dbiExportedVars => { map { $_ => $_ } qw(uid mail givenName sn cn eppn subjectId) },
        issuerDBSAMLActivation => 1,
        samlServicePrivateKeySig => $key,
        samlServicePublicKeySig => $crt,
        samlOrganizationName => "mpd",
        samlOrganizationDisplayName => "mpd LemonLDAP::NG",
        samlOrganizationURL => "https://$host/",
        # The packaged configuration turns on captchas for the register
        # and password mail forms, which need ImageMagick. Neither form is
        # used here.
        captcha_register_enabled => 0,
        captcha_mail_enabled => 0,
    });
' "$MPD_HOSTNAME" > /tmp/mpd-conf.json
$cli -yes 1 -log 'mpd start' merge /tmp/mpd-conf.json >/dev/null 2>&1
rm -f /tmp/mpd-conf.json
chown -R www-data:www-data /data/conf

mkdir -p /run/llng-fastcgi-server
chown www-data:www-data /run/llng-fastcgi-server
export LLNG_DEFAULTLOGGER=Lemonldap::NG::Common::Logger::Std
/usr/sbin/llng-fastcgi-server --foreground -u www-data -g www-data -n 4 \
    -s /run/llng-fastcgi-server/llng-fastcgi.sock -p /run/llng-fastcgi-server/llng-fastcgi.pid &

/usr/local/bin/mpd-refresh-sp.sh --loop &

exec nginx -g 'daemon off;'
