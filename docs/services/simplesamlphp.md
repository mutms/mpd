# simplesamlphp service

A SimpleSAMLphp 2.5 identity provider, the PHP one many schools and smaller federations
run, for testing service providers against it.

`mpd --service-start=simplesamlphp`

- URL: https://simplesamlphp.caddy.NNN.mpd.test/simplesaml/
- Admin pages: https://simplesamlphp.caddy.NNN.mpd.test/simplesaml/admin/, password
  Password1! (or `MPD_SIMPLESAMLPHP_ADMIN_PASSWORD`)
- IdP metadata: https://simplesamlphp.caddy.NNN.mpd.test/simplesaml/module.php/saml/idp/metadata
- Entity ID: the same as the metadata URL

Built from the release tarball on the official `php:8.4-apache` image, with the test
configuration in `assets/services/simplesamlphp`: the upstream `config.php.dist` with the
test settings on top, and an IdP configured like `saml20-idp-hosted.php.dist`. Apache
speaks plain HTTP on port 80 behind the frontdoor. Everything that changes lives on the
`mpd-svc-simplesamlphp` volume, mounted at `/data`:

| File              | Holds                                                               |
|-------------------|---------------------------------------------------------------------|
| `cert/`           | the IdP signing key and certificate, made on first start            |
| `secretsalt`      | the secret salt, made on first start                                |
| `users.json`      | users of the `exampleauth:UserPass` source, password and attributes |
| `sp/<sha1>.url`   | metadata URL of a service provider, fetched at every request        |
| `sp/<sha1>.xml`   | metadata of a service provider, named by the SHA-1 of its entity ID |

`users.json` and `sp/` are read at every request, changes need no restart. `--saml-sp`
registers the metadata URL, not the document, so a test site that regenerates its
certificate in every scenario keeps working; a site that does not answer is left out.
Register each Behat site of a project once, such as `https://behat.<project>.NNN.mpd.test/`.

## service-simplesamlphp-admin

| Command                                                                             | Does                                   |
|-------------------------------------------------------------------------------------|----------------------------------------|
| `service-simplesamlphp-admin --saml-sp <sp metadata url>`                           | register the metadata URL of a service provider |
| `service-simplesamlphp-admin --remove-sp <entity id>`                               | remove a service provider              |
| `service-simplesamlphp-admin --user <username> <password> <email> <first> <last>`   | create or reset a user                 |
| `service-simplesamlphp-admin --list`                                                | list users and service providers       |

A reset keeps the subject ID of the user. Every user gets the scope `example.org`, the same
as in the shibboleth service, so use different usernames in the two when one Moodle site
uses both.

## What the IdP sends

The attributes are mapped with `name2oid`, as in the upstream example, so the names are the
same as from the shibboleth service: `subject-id` and `pairwise-id` from the
`saml:SubjectID` and `saml:PairwiseID` filters, `eduPersonPrincipalName`, `uid`, `mail`,
`givenName`, `sn` and `displayName` with `urn:oid` names. The NameID is transient.

Two settings differ from the upstream defaults or need attention:

| Setting                | Value   | Why                                                                |
|------------------------|---------|--------------------------------------------------------------------|
| `redirect.sign`        | `true`  | upstream sends logout messages unsigned, auth_musaml rejects them  |
| `assertion.encryption` | default | assertions are not encrypted, as on most installations             |

## auth_musaml

**In Moodle LMS**

1. install [auth_musaml](https://github.com/mutms/moodle-auth_musaml), enable it
2. Site administration, Plugins, Authentication, SAML authentication, Service provider
3. press "Generate certificate"

**In the VM**

```
service-simplesamlphp-admin --saml-sp https://<project>.NNN.mpd.test/auth/musaml/metadata.php
service-simplesamlphp-admin --user ssptester 'Test-User-Pass1!' ssptester@example.org SimpleSAMLphp Tester
```

**In Moodle LMS**

1. Identity providers, Add identity provider
2. paste https://simplesamlphp.caddy.NNN.mpd.test/simplesaml/module.php/saml/idp/metadata

auth_musaml recognises SimpleSAMLphp and fills in subject-id as the user ID and the
username, email and name attributes. Single logout works in both directions.
