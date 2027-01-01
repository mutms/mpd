<?php
// mpd: the hosted IdP, as in saml20-idp-hosted.php.dist, with signed logout
// messages, and subject-id and pairwise-id generated from a permanent random
// id of each user.
$metadata['https://' . getenv('MPD_HOSTNAME') . '/simplesaml/module.php/saml/idp/metadata'] = [
    'host' => '__DEFAULT__',
    'privatekey' => 'idp.pem',
    'certificate' => 'idp.crt',
    'auth' => 'example-userpass',
    'scope' => ['example.org'],
    // Upstream sends logout messages unsigned, service providers that check
    // signatures reject them.
    'redirect.sign' => true,
    'attributes.NameFormat' => 'urn:oasis:names:tc:SAML:2.0:attrname-format:uri',
    'authproc' => [
        50 => ['class' => 'saml:SubjectID', 'identifyingAttribute' => 'subjectId', 'scopeAttribute' => 'scope'],
        51 => ['class' => 'saml:PairwiseID', 'identifyingAttribute' => 'subjectId', 'scopeAttribute' => 'scope'],
        90 => [
            'class' => 'core:AttributeLimit',
            'uid', 'mail', 'givenName', 'sn', 'displayName', 'eduPersonPrincipalName',
            'urn:oasis:names:tc:SAML:attribute:subject-id', 'urn:oasis:names:tc:SAML:attribute:pairwise-id',
        ],
        100 => ['class' => 'core:AttributeMap', 'name2oid'],
    ],
];
