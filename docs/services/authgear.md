# authgear service

Start service in mpd:

`mpd --service-start=authgear`

- Login page: https://authgear.caddy.NNN.mpd.test/
- IdP metadata of a service provider: https://authgear.caddy.NNN.mpd.test/saml2/metadata/<client_id>

This is the open source Authgear server (Apache-2.0) with a Redis inside the same
container and its database `svc_authgear` in the shared mpd PostgreSQL. It is a minimal
test identity provider: there is no admin portal, the configuration is in files on the
`mpd-svc-authgear` volume and `service-authgear-admin` edits it. Nothing here is meant for real
accounts.

Email addresses are not verified and no mail is sent. The login page also offers sign up,
which creates an account on the spot.

## service-authgear-admin

| Command                                                  | Does                                                      |
|----------------------------------------------------------|-----------------------------------------------------------|
| `service-authgear-admin <graphql query> [variables json]`        | any Admin API query, no authentication needed             |
| `service-authgear-admin --user <email> <password> [first] [last]` | create or reset a user, the login ID is the email address |
| `service-authgear-admin --saml-sp <client_id> <sp metadata url>` | create or replace a SAML service provider                 |
| `service-authgear-admin --saml-sp <client_id> <entity id> <acs url> [slo url]` | the same from URLs, for a site with no metadata yet |

The Admin API listens on 127.0.0.1:3002 inside the container only; the helper runs `curl`
there through `podman exec`.

`--saml-sp` reads the entity ID, the HTTP-POST assertion consumer service and the single
logout service from the metadata, then rewrites the block after the
`# mpd: saml, rewritten by service-authgear-admin` marker at the end of `authgear.yaml`. Each
service provider needs an OAuth client with the same ID, so the block holds both. Authgear
reloads the file by itself; its log shows one "reload failed" for the moment the file is
empty, then the new configuration is live.

The service provider gets these attributes, the same names `service-keycloak-admin` uses:

| Attribute   | From                      |
|-------------|---------------------------|
| `sub`       | user ID, always sent      |
| `username`  | email                     |
| `email`     | email                     |
| `firstName` | given name                |
| `lastName`  | family name               |

The NameID is the user ID, format unspecified. Authgear does not check the signatures of
authentication requests here, because that needs the service provider certificate in the
secrets file.

## SAML

What differs from a service provider set up in the Authgear portal:

- The portal's SAML form has no attribute settings, they are added under Advanced, Edit
  Config. Without them a service provider sends only `sub` and the NameID, which is the
  user ID, the email address or the phone number.
- The IdP entity ID comes from `SAML_IDP_ENTITY_ID_TEMPLATE`, default
  `urn:<app id>.localhost`. The service sets it to the public origin.
- The metadata, login and logout URLs all end with the client ID:
  `/saml2/metadata/<client_id>`, `/saml2/login/<client_id>`, `/saml2/logout/<client_id>`.

Only the NameID formats unspecified and emailAddress exist, there is no persistent format.

### auth_musaml

**In Moodle LMS**

1. install [auth_musaml](https://github.com/mutms/moodle-auth_musaml), enable it
2. Site administration, Plugins, Authentication, SAML authentication, Service provider
3. press "Generate certificate"

**In the VM**

```
service-authgear-admin --saml-sp moodle https://<project>.NNN.mpd.test/auth/musaml/metadata.php
service-authgear-admin --user testuser1@example.com 'Test-User-Pass1!'
```

**In Moodle LMS**

1. Identity providers, Add identity provider
2. paste https://authgear.caddy.NNN.mpd.test/saml2/metadata/moodle
3. the provider is detected as Authgear, the usual attribute mappings are prefilled

Authgear accepts logout requests, so single logout works in both directions.

## Automated tests of auth_musaml

The tests cannot register a service provider themselves, so register the Behat site and
the test user first, the user must be called Authgear Tester:

```
b=https://behat.<project>.NNN.mpd.test/auth/musaml
service-authgear-admin --saml-sp <project>-behat $b/metadata.php $b/endpoints/acs.php $b/endpoints/sls.php
service-authgear-admin --user testuser1@example.com 'Test-User-Pass1!' Authgear Tester
```

Add four constants to `config.php`:

```php
define('TEST_AUTH_MUSAML_AUTHGEAR_URL', 'https://authgear.caddy.NNN.mpd.test');
define('TEST_AUTH_MUSAML_AUTHGEAR_CLIENTID', '<project>-behat');
define('TEST_AUTH_MUSAML_AUTHGEAR_USERNAME', 'testuser1@example.com');
define('TEST_AUTH_MUSAML_AUTHGEAR_PASSWORD', 'Test-User-Pass1!');
```

| Task    | Command                              |
|---------|--------------------------------------|
| PHPUnit | `phpunit --filter=auth_musaml`       |
| Behat   | `behat --tags=@auth_musaml_authgear` |

Without the constants these tests are skipped. The Behat feature covers account creation,
and single logout started on either side. Parallel Behat runs need one service provider
each, the feature uses the main Behat site only.
