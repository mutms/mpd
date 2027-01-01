# shibboleth service

A Shibboleth IdP 5.3, the SAML identity provider most universities and research federations
run, for testing service providers against it.

`mpd --service-start=shibboleth`

- URL: https://shibboleth.caddy.NNN.mpd.test/
- IdP metadata: https://shibboleth.caddy.NNN.mpd.test/idp/shibboleth
- Entity ID: the same as the metadata URL, the Shibboleth default

The first start takes a minute, Tomcat builds the IdP web application.

Built from the [InCommon/Internet2 image](https://hub.docker.com/r/i2incommon/shib-idp)
with the test configuration in `assets/services/shibboleth`. Tomcat speaks plain HTTP on
8080 behind the frontdoor. There is no admin UI, and no LDAP or database: everything lives
in files on the `mpd-svc-shibboleth` volume, mounted at `/data`.

| File                 | Holds                                                               |
|----------------------|---------------------------------------------------------------------|
| `credentials/`       | signing and encryption keys, the sealer, secrets; made on first start |
| `users.htpasswd`     | passwords, `{SHA}` hashes                                           |
| `users.json`         | attributes of every user, by username                               |
| `sp/<sha1>.xml`      | metadata of a service provider, named by the SHA-1 of its entity ID |

Sites of this VM need no registration: when the entity ID is an `https://….mpd.test/` URL,
the IdP fetches the metadata from it at every login, with the mpd CA trusted. A test site
that regenerates its certificate in every scenario keeps working. `--saml-sp` is for
service providers whose entity ID is not their metadata URL.

## service-shibboleth-admin

| Command                                                                          | Does                                    |
|----------------------------------------------------------------------------------|-----------------------------------------|
| `service-shibboleth-admin --saml-sp <sp metadata url>`                           | store the metadata of a service provider |
| `service-shibboleth-admin --remove-sp <entity id>`                               | remove a service provider               |
| `service-shibboleth-admin --user <username> <password> <email> <first> <last>`   | create or reset a user                  |
| `service-shibboleth-admin --list`                                                | list users and service providers        |

A reset keeps the subject ID of the user, like a directory keeps its permanent ids.

## What the IdP sends

Every service provider gets every attribute, with the usual `urn:oid` names:

| Attribute                | SAML name                                      | Value                          |
|--------------------------|------------------------------------------------|--------------------------------|
| `samlSubjectID`          | `urn:oasis:names:tc:SAML:attribute:subject-id`  | random per user, `@example.org` |
| `samlPairwiseID`         | `urn:oasis:names:tc:SAML:attribute:pairwise-id` | computed per service provider  |
| `eduPersonPrincipalName` | `urn:oid:1.3.6.1.4.1.5923.1.1.1.6`              | `<username>@example.org`       |
| `uid`                    | `urn:oid:0.9.2342.19200300.100.1.1`             | username                       |
| `mail`                   | `urn:oid:0.9.2342.19200300.100.1.3`             |                                |
| `givenName`              | `urn:oid:2.5.4.42`                              |                                |
| `sn`                     | `urn:oid:2.5.4.4`                               |                                |
| `displayName`            | `urn:oid:2.16.840.1.113730.3.1.241`             | first and last name            |

The NameID is transient unless the service provider asks for a persistent one. Assertions
are encrypted with AES-GCM when the service provider metadata has an encryption key.

To see what a service provider would get, inside the container:

```
sudo podman exec mpd-svc-shibboleth curl -s \
  'http://localhost:8080/idp/profile/admin/resolvertest?principal=testuser1&requester=<sp entity id>&saml2'
```

## Logout

The upstream logout pages are kept, as most real installations have them:

- Logout started at the service provider ends the IdP session and shows the IdP "You have
  been logged out" page. The logout response goes back to the service provider in a hidden
  iframe, so the browser stays on the IdP.
- https://shibboleth.caddy.NNN.mpd.test/idp/profile/Logout offers "Logout Globally", which
  ends the sessions of the service providers in iframes.

## auth_musaml

**In Moodle LMS**

1. install [auth_musaml](https://github.com/mutms/moodle-auth_musaml), enable it
2. Site administration, Plugins, Authentication, SAML authentication, Service provider
3. press "Generate certificate"

**In the VM**

```
service-shibboleth-admin --user testuser1 'Test-User-Pass1!' testuser1@example.org Shibboleth Tester
```

**In Moodle LMS**

1. Identity providers, Add identity provider
2. paste https://shibboleth.caddy.NNN.mpd.test/idp/shibboleth

auth_musaml recognises Shibboleth and fills in subject-id as the user ID and the
username, email and name attributes.
