# cas service

An Apereo CAS 8.0 server acting as a SAML2 identity provider, the SSO server many
universities started with for the CAS protocol, for testing service providers against it.

`mpd --service-start=cas`

- URL: https://cas.caddy.NNN.mpd.test/cas/
- IdP metadata: https://cas.caddy.NNN.mpd.test/cas/idp/metadata
- Entity ID: https://cas.caddy.NNN.mpd.test/cas/idp

The official `apereo/cas` image has no SAML IdP module, so `assets/services/cas` builds the
war from the CAS overlay template (a pinned commit of the 8.0 branch) with three extra
modules: `saml-idp`, `json-service-registry` and `generic` (users in a JSON file). The first
start downloads Gradle and the CAS libraries and takes several minutes. The server speaks
plain HTTP on port 8080 behind the frontdoor, configured in `cas.properties`. There is no
admin UI. Everything that changes lives on the `mpd-svc-cas` volume, mounted at `/data`:

| File                    | Holds                                                           |
|-------------------------|-----------------------------------------------------------------|
| `saml/`                 | the IdP signing and encryption keys and the metadata, made on first start |
| `users.json`            | users, their passwords (plain text) and attributes              |
| `services/mpd-<id>.json`| a service provider: its metadata URL and what CAS sends to it   |

CAS reads `users.json` at every login and picks up changes in `services/` within five
seconds, no restart needed. `--saml-sp` registers the metadata URL, CAS fetches it again
once its copy is a second old, so a test site that regenerates its certificate in every
scenario keeps working. The service matches every entity ID under the URL, with or without
a query string. Register each Behat site of a project once, such as
`https://behat.<project>.NNN.mpd.test/`.

Tickets are kept in memory, so a restart signs everybody out. Cookie and webflow
encryption are off, CAS warns about it at start.

## service-cas-admin

| Command                                                                   | Does                                   |
|---------------------------------------------------------------------------|----------------------------------------|
| `service-cas-admin --saml-sp <sp metadata url>`                           | register the metadata URL of a service provider |
| `service-cas-admin --remove-sp <sp metadata url>`                         | remove a service provider              |
| `service-cas-admin --user <username> <password> <email> <first> <last>`   | create or reset a user                 |
| `service-cas-admin --list`                                                | list users and service providers       |

A reset keeps the subject ID of the user. Every user gets the scope `example.org`, the same
as in the shibboleth and simplesamlphp services, so use different usernames when one Moodle
site uses several of them.

## What the IdP sends

CAS sends attributes under the names of its attribute repository unless the service
definition renames them. The helper renames them to the `urn:oid` names the shibboleth
service uses: `subject-id`, `eduPersonPrincipalName`, `mail`, `givenName`, `sn` and
`displayName`. The NameID is transient.

The service definitions change these CAS defaults:

| Setting                                  | Value           | Why                                                        |
|------------------------------------------|-----------------|------------------------------------------------------------|
| `signAssertions`                         | `true`          | CAS signs only the response, auth_musaml wants signed assertions |
| `signLogoutRequest`, `signLogoutResponse`| `true`          | logout messages are unsigned by default, auth_musaml rejects them |
| `logoutType`                             | `FRONT_CHANNEL` | the default back-channel logout never reaches the browser session |

Logout started in Moodle ends both sessions; CAS then shows its logout page with a
**Logout** button back to Moodle. Logout started at CAS does not end the Moodle session:
CAS sends the front-channel request as plain XML over JSONP, not in the SAML redirect
binding, so auth_musaml cannot verify it.

## auth_musaml

**In Moodle LMS**

1. install [auth_musaml](https://github.com/mutms/moodle-auth_musaml), enable it
2. Site administration, Plugins, Authentication, SAML authentication, Service provider
3. press "Generate certificate"

**In the VM**

```
service-cas-admin --saml-sp https://<project>.NNN.mpd.test/auth/musaml/metadata.php
service-cas-admin --user castester 'Test-User-Pass1!' castester@example.org CAS Tester
```

**In Moodle LMS**

1. Identity providers, Add identity provider
2. paste https://cas.caddy.NNN.mpd.test/cas/idp/metadata

auth_musaml recognises CAS and fills in subject-id as the user ID and the username, email
and name attributes.
