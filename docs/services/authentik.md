# authentik service

Start service in mpd:

`mpd --service-start=authentik`

Log into the admin interface:

- URL: https://authentik.caddy.NNN.mpd.test/if/admin/
- Username: akadmin
- Password: Password1! (or `MPD_AUTHENTIK_ADMIN_PASSWORD`)

The first start takes a minute or two, the health URL
https://authentik.caddy.NNN.mpd.test/-/health/ready/ answers 200 when it is done.

This is the upstream image in its `allinone` mode, the server and the worker in one
container, with its database `svc_authentik` in the shared mpd PostgreSQL and media on the
`mpd-svc-authentik` volume. The first admin and an API token are created from bootstrap
variables on the first start only, changing them later needs `--service-purge`. It is a
test identity provider, nothing here is meant for real accounts.

## service-authentik-admin

`service-authentik-admin` drives the instance from the command line through the API, with the
bootstrap token (`MPD_AUTHENTIK_API_TOKEN`, default `mpd-authentik-api-token`).

| Command                                                  | Does                                                  |
|----------------------------------------------------------|-------------------------------------------------------|
| `service-authentik-admin <method> <api path> [json body]`        | any API call, the path is after `/api/v3/`            |
| `service-authentik-admin --user <username> <password> [email] [name]` | create or reset a user                           |
| `service-authentik-admin --saml-app <slug> <sp metadata url>`    | create or replace a SAML application and its provider |

`--saml-app` imports the provider from the service provider metadata, as "Create with
provider from metadata" does in the admin interface, then changes what single logout and
Moodle need:

| Setting                          | Set to                       | Why                                              |
|----------------------------------|------------------------------|--------------------------------------------------|
| Invalidation flow                | `default-invalidation-flow`  | the default ends the application session only    |
| Logout method                    | Front-channel native         | the default iframe leaves the browser on authentik |
| Sign logout request and response | on                           | php-saml rejects unsigned logout messages        |
| Property mappings                | built-in ones plus `givenname` and `surname` | the built-in ones send the full name only |

The two name mappings are the ones the authentik documentation suggests, they split the
full name at the first and at the last space.

## SAML

- The metadata link of an application, `/application/saml/<slug>/metadata/`, redirects to
  `/api/v3/providers/saml/<provider id>/metadata/?download`. auth_musaml refuses
  redirects, give it the final URL. It changes when the provider is recreated.
- The entity ID is the application metadata link, the SSO and SLO URLs are
  `/application/saml/<slug>/`.
- The `http://schemas.goauthentik.io/2021/02/saml/uid` attribute is the user id. The
  default NameID is permanent too, a hash of the user id, but a provider setting can
  replace it with anything.
- The other attributes have URI names, for example
  `http://schemas.xmlsoap.org/ws/2005/05/identity/claims/emailaddress`.
- Assertions are encrypted, AES256-GCM, when the service provider metadata offers an
  encryption certificate; auth_musaml accepts them.

### auth_musaml

**In Moodle LMS**

1. install [auth_musaml](https://github.com/mutms/moodle-auth_musaml), enable it
2. Site administration, Plugins, Authentication, SAML authentication, Service provider
3. press "Generate certificate"

**In the VM**

```
service-authentik-admin --saml-app moodle https://<project>.NNN.mpd.test/auth/musaml/metadata.php
service-authentik-admin --user testuser1 'Test-User-Pass1!' testuser1@example.com 'Test User'
```

The first command prints the IdP metadata URL.

**In Moodle LMS**

1. Identity providers, Add identity provider
2. paste the IdP metadata URL
3. map `http://schemas.goauthentik.io/2021/02/saml/uid` as the user ID, and the username,
   email, givenname and surname attributes to the user fields

Single logout works in both directions with the settings above.
