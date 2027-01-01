# wso2 service

WSO2 Identity Server 7.3 acting as a SAML2 identity provider, the open source identity
server used by many enterprises and governments, for testing service providers against it.

`mpd --service-start=wso2`

- URL: https://wso2.caddy.NNN.mpd.test/
- Console: https://wso2.caddy.NNN.mpd.test/console, user `admin`, password
  `MPD_WSO2_ADMIN_PASSWORD` (default `Password1!`)
- IdP metadata: https://wso2.caddy.NNN.mpd.test/identity/metadata/saml2
- Entity ID: `wso2.caddy.NNN.mpd.test`

`assets/services/wso2` builds on the official `wso2/wso2is` image. Tomcat speaks plain
HTTP on port 9763 behind the frontdoor, which forwards the client address and scheme, and
every URL WSO2 builds uses the public host name on port 443. WSO2 needs about 1 GB of
memory. Everything that changes lives on the `mpd-svc-wso2` volume, mounted at `/data`:

| File        | Holds                                                                     |
|-------------|---------------------------------------------------------------------------|
| `database/` | the H2 databases: users, applications and every console setting           |
| `security/` | the keystore with the IdP signing key, made on first start, and the truststore |

The signing certificate names the public host name. The mpd CA is imported into the
truststore at every start, so WSO2 can fetch metadata from mpd sites.

## service-wso2-admin

| Command                                                                  | Does                                   |
|--------------------------------------------------------------------------|----------------------------------------|
| `service-wso2-admin --saml-sp <sp metadata url>`                         | register or re-register a service provider from its metadata |
| `service-wso2-admin --remove-sp <sp metadata url>`                       | remove a service provider              |
| `service-wso2-admin --user <username> <password> <email> <first> <last>` | create or reset a user                 |
| `service-wso2-admin --list`                                              | list users and service providers       |

The helper drives the REST API as admin. A service provider becomes an application named
`mpd-<hash of the URL>`, made from the metadata fetched once; re-register it after the
service provider gets a new certificate. The console shows and changes the same
applications and users.

## What the IdP sends

Every application made by the helper has the attribute profile on, with the attributes
always included, and sends the `http://wso2.org/claims/` username, emailaddress,
givenname and lastname. The subject is the permanent user ID, a UUID. Requests must be
signed, assertions are signed and not encrypted. Single logout uses the front channel
redirect method and can be started on either side; the login and logout consent pages
are skipped.

IdP-initiated logout is
`https://wso2.caddy.NNN.mpd.test/samlsso?slo=true&spEntityID=<sp entity id>`.

## auth_musaml

**In Moodle LMS**

1. install [auth_musaml](https://github.com/mutms/moodle-auth_musaml), enable it
2. Site administration, Plugins, Authentication, SAML authentication, Service provider
3. press "Generate certificate"

**In the VM**

```
service-wso2-admin --saml-sp https://<project>.NNN.mpd.test/auth/musaml/metadata.php
service-wso2-admin --user wso2tester 'Test-User-Pass1!' wso2tester@example.net WSO2 Tester
```

**In Moodle LMS**

1. Identity providers, Add identity provider
2. paste https://wso2.caddy.NNN.mpd.test/identity/metadata/saml2

auth_musaml recognises WSO2 Identity Server and fills in the user ID, username, email and
name attributes. Single logout works in both directions.

The auth_musaml tests make their own applications and test user over the REST API, they
need only the URL and the admin password.
