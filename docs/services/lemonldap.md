# lemonldap service

A LemonLDAP::NG 2.24 portal acting as a SAML2 identity provider, the web single sign-on
common in French universities and public administration, for testing service providers
against it.

`mpd --service-start=lemonldap`

- URL: https://lemonldap.caddy.NNN.mpd.test/
- IdP metadata: https://lemonldap.caddy.NNN.mpd.test/saml/metadata
- Entity ID: the same as the metadata URL

The official image is amd64 only, so `assets/services/lemonldap` installs the upstream
Debian packages, architecture independent Perl pinned by checksum, on Debian with nginx
and Lasso. nginx speaks plain HTTP on port 80 behind the frontdoor and serves the portal
only, there is no Manager. The configuration is set at every start with
`lemonldap-ng-cli`. Everything that changes lives on the `mpd-svc-lemonldap` volume,
mounted at `/data`:

| File              | Holds                                                               |
|-------------------|---------------------------------------------------------------------|
| `conf/`           | the LemonLDAP::NG configuration, one file per saved version         |
| `saml/`           | the IdP signing key and certificate, made on first start            |
| `users.db`        | users (SQLite): password in plain text and attributes               |
| `sp/<key>.url`    | metadata URL of a service provider                                  |
| `sp/<key>.xml`    | the last metadata fetched from that URL                             |

Users are read at every login. The portal keeps service providers in its configuration:
`mpd-refresh-sp.sh` in the container fetches every registered URL each second and saves
a changed document, together with the attributes below, and the portal reloads the
configuration soon after. Signed metadata gets a new ID and signature at every request,
only a change of the rest counts. A Behat site makes a new certificate at the start of
every scenario, the auth_musaml step waits until the portal accepts it. A site that does
not answer keeps its last metadata. Register each Behat
site of a project once, such as `https://behat.<project>.NNN.mpd.test/`.

## service-lemonldap-admin

| Command                                                                         | Does                                   |
|---------------------------------------------------------------------------------|----------------------------------------|
| `service-lemonldap-admin --saml-sp <sp metadata url>`                           | register the metadata URL of a service provider |
| `service-lemonldap-admin --remove-sp <sp metadata url>`                         | remove a service provider              |
| `service-lemonldap-admin --user <username> <password> <email> <first> <last>`   | create or reset a user                 |
| `service-lemonldap-admin --list`                                                | list users and service providers       |

A reset keeps the subject ID of the user. Every user gets the scope `example.org`, the same
as in the shibboleth, simplesamlphp and cas services, so use different usernames when one
Moodle site uses several of them.

## What the IdP sends

Each service provider gets these exported attributes with `urn:oid` names, the same as from
the shibboleth service: `subject-id`, `eduPersonPrincipalName`, `mail`, `givenName`, `sn`
and `cn`. Every other option keeps the default of a new service provider: signed requests
are checked, responses and logout messages are signed, assertions are not encrypted. The
NameID is transient.

The packaged configuration turns on captchas for the register and password mail forms,
which need ImageMagick; neither form is used, so they are turned off.

## auth_musaml

**In Moodle LMS**

1. install [auth_musaml](https://github.com/mutms/moodle-auth_musaml), enable it
2. Site administration, Plugins, Authentication, SAML authentication, Service provider
3. press "Generate certificate"

**In the VM**

```
service-lemonldap-admin --saml-sp https://<project>.NNN.mpd.test/auth/musaml/metadata.php
service-lemonldap-admin --user llngtester 'Test-User-Pass1!' llngtester@example.org LemonLDAP Tester
```

**In Moodle LMS**

1. Identity providers, Add identity provider
2. paste https://lemonldap.caddy.NNN.mpd.test/saml/metadata

auth_musaml recognises LemonLDAP::NG and fills in subject-id as the user ID and the
username, email and name attributes. Single logout works in both directions.
