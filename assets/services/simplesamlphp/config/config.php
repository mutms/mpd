<?php
// mpd: the upstream example configuration with the test settings on top.
require __DIR__ . '/config.dist.php';

$host = getenv('MPD_HOSTNAME');
$config['baseurlpath'] = "https://$host/simplesaml/";
$config['secretsalt'] = trim(file_get_contents('/data/secretsalt'));
$config['auth.adminpassword'] = getenv('MPD_SIMPLESAMLPHP_ADMIN_PASSWORD') ?: 'Password1!';
$config['technicalcontact_name'] = 'mpd';
$config['technicalcontact_email'] = 'admin@example.org';
$config['enable.saml20-idp'] = true;
$config['module.enable']['exampleauth'] = true;
$config['certdir'] = '/data/cert/';
$config['cachedir'] = '/tmp/simplesamlphp';
$config['logging.handler'] = 'errorlog';
$config['logging.level'] = SimpleSAML\Logger::NOTICE;
$config['session.cookie.secure'] = true;

// Service providers are metadata files in /data/sp, see service-simplesamlphp-admin.
$config['metadata.sources'] = [['type' => 'flatfile']];
foreach (glob('/data/sp/*.xml') as $file) {
    $config['metadata.sources'][] = ['type' => 'xml', 'file' => $file];
}
