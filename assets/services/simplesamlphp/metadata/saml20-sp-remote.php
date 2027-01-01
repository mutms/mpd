<?php
// mpd: service providers registered with service-simplesamlphp-admin, in /data/sp:
// <sha1>.xml is a metadata document, <sha1>.url the URL of one, fetched at every
// request, so a test site with a new certificate needs no new registration. A
// site that does not answer is left out, the others keep working.
$context = stream_context_create(['http' => ['timeout' => 5]]);
$documents = array_map('file_get_contents', glob('/data/sp/*.xml'));
foreach (glob('/data/sp/*.url') as $file) {
    $xml = @file_get_contents(trim(file_get_contents($file)), false, $context);
    if ($xml !== false) {
        $documents[] = $xml;
    }
}
foreach ($documents as $xml) {
    try {
        foreach (\SimpleSAML\Metadata\SAMLParser::parseDescriptorsString($xml) as $entity) {
            $sp = $entity->getMetadata20SP();
            if ($sp !== null) {
                $metadata[$sp['entityid']] = $sp;
            }
        }
    } catch (\Throwable $e) {
        \SimpleSAML\Logger::warning('mpd: unusable service provider metadata: ' . $e->getMessage());
    }
}
