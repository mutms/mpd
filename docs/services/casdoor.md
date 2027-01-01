# casdoor service

Casdoor 4.39 acting as a SAML2 identity provider, the open source identity server of the
Casbin project, for testing service providers against it.

`mpd --service-start=casdoor`

- URL: https://casdoor.caddy.NNN.mpd.test/
- Web UI: https://casdoor.caddy.NNN.mpd.test/, user `admin`, password
  `MPD_CASDOOR_ADMIN_PASSWORD` (default `Password1!`), set on the first start only
- IdP metadata: https://casdoor.caddy.NNN.mpd.test/api/saml/metadata?application=admin/<application>
- Entity ID: `https://casdoor.caddy.NNN.mpd.test`, the same for every application

The official `casbin/casdoor` image runs as it is, configured by environment variables:
SQLite instead of MySQL, the public origin, the admin password, and no LDAP or RADIUS
server. Casdoor speaks plain HTTP on port 8000 behind the frontdoor. The mpd CA is mounted
into the system certificates, Casdoor posts logout requests to mpd sites. Everything that
changes lives on the `mpd-svc-casdoor` volume, mounted at `/data`:

| File         | Holds                                                                |
|--------------|----------------------------------------------------------------------|
| `casdoor.db` | the SQLite database: organizations, users, applications, certificates |

## service-casdoor-admin

| Command                                                                     | Does                                   |
|-----------------------------------------------------------------------------|----------------------------------------|
| `service-casdoor-admin --saml-sp <sp metadata url>`                         | register or re-register a service provider from its metadata |
| `service-casdoor-admin --remove-sp <sp metadata url>`                       | remove a service provider              |
| `service-casdoor-admin --user <username> <password> <email> <first> <last>` | create or reset a user                 |
| `service-casdoor-admin --list`                                              | list users and service providers       |

The helper drives the API as `built-in/admin`. A service provider becomes an application
named `mpd-<hash of the URL>`, with the entity ID, the assertion consumer URL and the
single logout URL read once from the metadata; the IdP metadata URL names it. Users and
applications belong to the organization `mpd`, users of the built-in organization would be
Casdoor administrators. A reset keeps the user ID. The web UI shows and changes the same
applications and users.

## What the IdP sends

The NameID is the permanent user ID, a UUID, and the attributes are Casdoor's own: `Name`
(the username), `Email`, `DisplayName` and `Roles`. There are no first and last name
attributes, auth_musaml splits the display name.

Every application made by the helper signs the response and the assertion with SHA-256
and exclusive C14N 1.0; the Casdoor defaults, C14N 1.1 and no assertion signature, fail
in php-saml. Logout requests are not checked against a certificate: Casdoor then ends only
the session of the browser the request comes with.

Logout started at Casdoor, `https://casdoor.caddy.NNN.mpd.test/api/logout`, sends the
logout requests from the server, so it cannot end a browser session of a service provider.

## auth_musaml

**In Moodle LMS**

1. install [auth_musaml](https://github.com/mutms/moodle-auth_musaml), enable it
2. Site administration, Plugins, Authentication, SAML authentication, Service provider
3. press "Generate certificate"

**In the VM**

```
service-casdoor-admin --saml-sp https://<project>.NNN.mpd.test/auth/musaml/metadata.php
service-casdoor-admin --user cdtester 'Test-User-Pass1!' cdtester@example.com Casdoor Tester
```

**In Moodle LMS**

1. Identity providers, Add identity provider
2. paste the IdP metadata URL printed by `--saml-sp`

auth_musaml recognises Casdoor and fills in the user ID, username, email and name
attributes. Single logout works when started in Moodle.

The auth_musaml tests make their own applications and test user over the API, they need
only the URL and the admin password.
