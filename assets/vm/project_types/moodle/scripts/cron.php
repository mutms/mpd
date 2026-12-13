<?php
// Due work check for mdl-cron. Boots the Moodle site once, then runs each
// step that has due work in a subprocess, in order: scheduled tasks,
// ad-hoc tasks (scheduled tasks often queue them), and the tool_mulib
// advanced task dequeuer. Prints nothing when there is nothing to do.
//
// Arguments: <project dir> <force 0|1>

[, $projectdir, $force] = $argv;
$force = (bool)(int)$force;

if (!file_exists("$projectdir/config.php")) {
    exit(0);
}

define('CLI_SCRIPT', true);
require("$projectdir/config.php");

function mpd_cron_log(string $message): void {
    echo '[' . date('Y-m-d H:i:s') . "] $message\n";
}

if (during_initial_install() || moodle_needs_upgrading()) {
    mpd_cron_log('skipped: Moodle install or upgrade is pending, run mdl-upgrade');
    exit(0);
}
if (file_exists("$CFG->dataroot/climaintenance.html")) {
    mpd_cron_log('skipped: CLI maintenance mode is on');
    exit(0);
}
if (!get_config('core', 'cron_enabled')) {
    mpd_cron_log('skipped: cron is disabled in Moodle');
    exit(0);
}

// Moodle 5.x keeps admin/cli in the project root and plugins under public/.
function mpd_cron_script(string $projectdir, string $dirroot, string $rel): ?string {
    foreach (["$projectdir/$rel", "$dirroot/$rel"] as $path) {
        if (file_exists($path)) {
            return $path;
        }
    }
    return null;
}

$steps = [
    'scheduled tasks' => [
        'script' => mpd_cron_script($projectdir, $CFG->dirroot, 'admin/cli/scheduled_task.php'),
        'args' => ['--execute'],
        'due' => function (int $now): bool {
            global $DB;
            // Moodle skips tasks of disabled plugins, these stay due forever.
            $records = $DB->get_records_select('task_scheduled', 'disabled = 0 AND nextruntime <= ?', [$now]);
            foreach ($records as $record) {
                $task = \core\task\manager::scheduled_task_from_record($record);
                if ($task && !$task->get_disabled()
                        && ($task->is_component_enabled() || $task->get_run_if_component_disabled())) {
                    return true;
                }
            }
            return false;
        },
    ],
    'ad-hoc tasks' => [
        'script' => mpd_cron_script($projectdir, $CFG->dirroot, 'admin/cli/adhoc_task.php'),
        'args' => ['--execute'],
        'due' => function (int $now): bool {
            global $DB;
            return $DB->record_exists_select('task_adhoc', 'nextruntime <= ?', [$now]);
        },
    ],
    'advanced tasks' => [
        'script' => mpd_cron_script($projectdir, $CFG->dirroot, 'admin/tool/mulib/cli/mutask_dequeue.php'),
        'args' => [],
        'due' => function (int $now): bool {
            global $DB;
            if (!$DB->get_manager()->table_exists('tool_mulib_mutask_queue')) {
                return false;
            }
            $sql = "SELECT 'x'
                      FROM {tool_mulib_mutask_queue}
                     WHERE timedequeued IS NULL AND claim IS NULL AND timeeffective <= :now1
                           AND (timetoignore IS NULL OR timetoignore > :now2)";
            if ($DB->record_exists_sql($sql, ['now1' => $now, 'now2' => $now])) {
                return true;
            }
            // Expired claims of crashed runs are taken over by the dequeuer.
            return $DB->record_exists_select('tool_mulib_mutask', 'claim IS NOT NULL AND timeclaimexpires < ?', [$now]);
        },
    ],
];

foreach ($steps as $name => $step) {
    if ($step['script'] === null) {
        continue;
    }
    if (!$force && !$step['due'](time())) {
        continue;
    }
    mpd_cron_log("running $name");
    $command = array_merge([PHP_BINARY, $step['script']], $step['args']);
    $process = proc_open($command, [STDIN, STDOUT, STDERR], $pipes, dirname($step['script']));
    $code = is_resource($process) ? proc_close($process) : -1;
    if ($code !== 0) {
        mpd_cron_log("$name exited with code $code");
    }
}
