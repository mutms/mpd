<?php
// Report of camp-check for one plugin: the CAMP check chips, then the
// problems found. Called by bin/camp-check, which runs the tools.
//
// Arguments: <plugin dir> <summary 0|1> <phpcs path> <file list>
//            <phplint output> <phpcs json report> <phpcs stderr>
// Exit code is 1 if phplint failed or phpcs found errors.

[, $plugin, $summary, $phpcs, $listfile, $lintfile, $jsonfile, $errfile] = $argv;
$summary = (bool)(int)$summary;
$tty = function_exists('posix_isatty') && posix_isatty(STDOUT);

function paint(string $text, string $colour): string {
    global $tty;
    $codes = ['ok' => '32', 'bad' => '31', 'warn' => '33', 'dim' => '2', 'bold' => '1'];
    return $tty ? "\033[{$codes[$colour]}m{$text}\033[0m" : $text;
}

function rel(string $path, string $plugin): string {
    return str_starts_with($path, "$plugin/") ? substr($path, strlen($plugin) + 1) : $path;
}

// Header: component, release and the checker versions.
$component = basename($plugin);
$release = '';
$version = @file_get_contents("$plugin/version.php");
if ($version !== false) {
    if (preg_match('~\$plugin->component\s*=\s*[\'"]([a-z0-9_]+)[\'"]~', $version, $m)) {
        $component = $m[1];
    }
    if (preg_match('~\$plugin->release\s*=\s*[\'"]([^\'"]+)[\'"]~', $version, $m)) {
        $release = $m[1];
    }
}
$tools = [];
$installed = json_decode((string)@file_get_contents(dirname($phpcs, 2) . '/composer/installed.json'), true);
foreach ($installed['packages'] ?? [] as $package) {
    $names = ['moodlehq/moodle-cs' => 'moodle-cs', 'squizlabs/php_codesniffer' => 'PHP_CodeSniffer'];
    if (isset($names[$package['name']])) {
        $tools[] = $names[$package['name']] . ' ' . $package['version'];
    }
}
echo paint($component, 'bold') . ($release !== '' ? " $release" : '') . '  ' . paint($plugin, 'dim') . "\n";
if ($tools) {
    echo paint(implode(', ', $tools), 'dim') . "\n";
}

$files = array_filter(explode("\n", (string)file_get_contents($listfile)), 'strlen');
if (!$files) {
    echo "No PHP files to check.\n";
    exit(0);
}

// phplint.
$lint = trim((string)file_get_contents($lintfile));
$lintok = $lint === '';

// phpcs.
$report = json_decode((string)file_get_contents($jsonfile), true);
if (!is_array($report) || !isset($report['totals'])) {
    echo 'phplint ' . ($lintok ? paint('✓', 'ok') : paint('✗', 'bad')) . "\n";
    fwrite(STDERR, "Error: phpcs produced no report\n");
    $err = trim((string)@file_get_contents($errfile) . "\n" . (string)file_get_contents($jsonfile));
    if ($err !== '') {
        fwrite(STDERR, $err . "\n");
    }
    exit(1);
}
$errors = (int)$report['totals']['errors'];
$warnings = (int)$report['totals']['warnings'];
$fixable = (int)($report['totals']['fixable'] ?? 0);
$hit = [];
$groups = [];
foreach ($report['files'] as $path => $file) {
    if (empty($file['messages'])) {
        continue;
    }
    $hit[rel($path, $plugin)] = $file['messages'];
    foreach ($file['messages'] as $message) {
        // Sniff family, as the CAMP release page groups them.
        $parts = explode('.', $message['source'] ?? 'unknown');
        $key = count($parts) >= 2 ? $parts[count($parts) - 2] : $parts[0];
        $groups[$key] = ($groups[$key] ?? 0) + 1;
    }
}
ksort($hit);
arsort($groups);

// The chips of the CAMP release page.
$chips = [];
$chips[] = 'phplint ' . ($lintok ? paint('✓', 'ok') : paint('✗', 'bad'));
$chips[] = 'phpcs ' . paint("$errors | $warnings", $errors ? 'bad' : ($warnings ? 'warn' : 'ok'));
if ($hit) {
    $chips[] = 'files ' . count($hit);
}
foreach ($groups as $name => $count) {
    $chips[] = "$name ×$count";
}
echo implode('   ', $chips) . "\n";

if (!$summary) {
    if (!$lintok) {
        echo "\n" . paint('phplint', 'bold') . "\n";
        foreach (explode("\n", $lint) as $line) {
            echo '  ' . str_replace("$plugin/", '', $line) . "\n";
        }
    }
    foreach ($hit as $path => $messages) {
        echo "\n" . paint($path, 'bold') . "\n";
        foreach ($messages as $m) {
            $type = $m['type'] === 'ERROR' ? paint('ERROR  ', 'bad') : paint('WARNING', 'warn');
            $fix = !empty($m['fixable']) ? '[x]' : '[ ]';
            printf("  %5d | %s | %s %s %s\n", $m['line'], $type, $fix, $m['message'],
                paint("({$m['source']})", 'dim'));
        }
    }
    if ($fixable) {
        echo "\n$fixable marked [x] can be fixed with:\n";
        echo '  php ' . dirname($phpcs) . "/phpcbf --standard=moodle --extensions=php <file>...\n";
    }
}

exit(!$lintok || $errors ? 1 : 0);
