<?php
// mpd: the admin login and test users from /data/users.json, which
// service-simplesamlphp-admin writes: username => {password, attributes}.
$config = [
    'admin' => ['core:AdminPassword'],
    'example-userpass' => ['exampleauth:UserPass', 'users' => []],
];
foreach (json_decode(file_get_contents('/data/users.json'), true) as $username => $user) {
    $config['example-userpass']['users']["$username:{$user['password']}"] = $user['attributes'];
}
