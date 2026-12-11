package Developer::Dashboard::CollectorRunner;

use strict;
use warnings;

our $VERSION = '6.55';

use Capture::Tiny qw(capture);
use Developer::Dashboard::PathIdentity qw(current_working_directory);
use File::Spec;
use File::Temp qw(tempfile);
use POSIX qw(close setsid strftime);
use Template;
use Time::HiRes qw(sleep time);

use Developer::Dashboard::InternalCLI ();
use Developer::Dashboard::FileSlurp qw(slurp_file);
use Developer::Dashboard::JSON qw(json_encode json_decode);
use Developer::Dashboard::Config;
use Developer::Dashboard::PerlEnv ();
use Developer::Dashboard::CommandRunner ();
use Developer::Dashboard::CronSchedule ();
use Developer::Dashboard::TimeUtils qw(_now_iso8601);
use Developer::Dashboard::Platform qw(command_in_path is_windows shell_command_argv);
use Developer::Dashboard::ProcessSupervision qw(
    _current_perl_command
    _perl_library_args
    _descriptor_is_inherited_pipe
    _open_file_descriptors
    _overwrite_state_file_in_place
    _pid_is_running
    _lifetime_owner_pid
    _lifetime_owner_is_gone
    _lifetime_owner_poll_seconds
    _pid_namespace_id
    _powershell_single_quote
    _process_exists
    _read_process_env_marker
    _reap_child_process
    _powershell_command
    _rename_path
    _replace_state_file
    _source_is_movable
    _unlink_path
    _helper_file_supports_internal_command
    _same_pid_namespace
    _close_inherited_fds
    _dashboard_core_helper_path
    _taskkill_command
);

our $SIGNAL_RUNNER;
our $SIGNAL_LOOP_NAME;
our $SIGNAL_LOOP_WORKERS;

# Default Linux procfs root. A test may use a private directory to exercise
# process enumeration on macOS and Windows without touching real processes.
our $PROCFS_ROOT = '/proc';

# new(%args)
# Constructs the collector execution runtime.
# Input: collectors, files, paths, and optional indicators objects.
# Output: Developer::Dashboard::CollectorRunner object.
sub new {
    my ( $class, %args ) = @_;
    my $collectors = $args{collectors} || die 'Missing collector store';
    my $files      = $args{files}      || die 'Missing file registry';
    my $paths      = $args{paths}      || die 'Missing path registry';

    return bless {
        collectors => $collectors,
        files      => $files,
        indicators => $args{indicators},
        paths      => $paths,
    }, $class;
}

# DD-881: the cwd-alias fallback below must dispatch ONLY to these no-arg
# PathRegistry directory getters - never to any other public method
# (register_named_paths/unregister_named_path mutate state, resolve_dir
# and others take required arguments), or a job-config-supplied cwd that
# merely collides with a method name becomes an arbitrary method call.
# Mirrors PathRegistry's own %RESOLVABLE_ACCESSOR (DD-870).
my %RESOLVABLE_ACCESSOR = map { $_ => 1 } qw(
  home runtime_root home_runtime_root home_runtime_path project_runtime_root
  state_root state_base_root cache_root home_cache_root logs_root
  dashboards_root bookmarks bookmarks_root cli_root skills_root
  collectors_root indicators_root sessions_root temp_root config_root
  auth_root repo_dashboard_root users_root current_project_root
  current_working_directory cwd
);

# run_once($job)
# Executes a collector job a single time with cwd/env/timeout handling; cwd
# may be a built-in accessor, configured path alias, or skill Folder.pm alias.
# Input: collector job hash reference.
# Output: result hash reference with stdout, stderr, exit_code, and timed_out.
sub run_once {
    my ( $self, $job ) = @_;
    die 'Collector job must be a hash' if ref($job) ne 'HASH';
    my $name = $job->{name} || die 'Collector job missing name';
    my ( $mode, $source ) = $self->_collector_source($job);

    my $cwd = $job->{cwd};
    $cwd = current_working_directory() if !$cwd;
    if ( !File::Spec->file_name_is_absolute($cwd) && $RESOLVABLE_ACCESSOR{$cwd} ) {
        $cwd = $self->{paths}->$cwd();
    }
    elsif ( !File::Spec->file_name_is_absolute($cwd) ) {
        $cwd = $self->_resolve_collector_cwd_alias($cwd);
    }

    die "Collector cwd '$cwd' does not exist" if !-d $cwd;

    # Item 56: a job may declare its variables in an 'environment' block
    # (the config.json shape) instead of the older 'env' field. The two
    # merge into one effective environment for the command, the block
    # winning on a clash because it is the entry's own declaration; the
    # merged hash is what is persisted and what _run_job applies, so a
    # reloaded job keeps its block and the runner's own environment is
    # never touched.
    my $effective_env;
    if ( ref( $job->{env} ) eq 'HASH' || ref( $job->{environment} ) eq 'HASH' ) {
        $effective_env = {
            %{ $job->{env}         || {} },
            %{ $job->{environment} || {} },
        };
    }

    my $started_at = _now_iso8601( tz => "local" );
    # Normalize the timeout to milliseconds once and persist it under its own
    # field. Storing a millisecond value under the seconds-keyed 'timeout' field
    # made a persisted-and-reloaded job (for example the Windows worker re-read,
    # and the watchdog stale window) re-inflate the timeout by 1000x, so keep
    # 'timeout' as seconds and record the derived 'timeout_ms' explicitly.
    my $timeout_ms = $self->_normalize_timeout_ms($job);
    $self->{collectors}->write_job(
        $name,
        {
            name       => $name,
            command    => $job->{command},
            code       => $job->{code},
            mode       => $mode,
            cwd        => $cwd,
            interval   => $job->{interval},
            cron       => $job->{cron},
            schedule   => $job->{schedule},
            timeout    => $job->{timeout},
            timeout_ms => $timeout_ms,
            indicator  => $job->{indicator},
            env        => $effective_env,
            environment => $job->{environment},
            output_format => $job->{output_format},
            updated_at => $started_at,
        }
    );
    $self->{collectors}->mark_run_started(
        $name,
        {
            enabled         => 1,
            last_started_at => $started_at,
            schedule        => $self->_schedule_mode($job),
        }
    );

    # Item 30: while the worker is on the run, the collector's indicator
    # reads 'running' (the orange page circle), so write that state before
    # the job executes. The post-run write below replaces it with ok or
    # error. The write is best-effort: an indicator bookkeeping failure
    # must never block or fake the run itself.
    if ( $self->{indicators} && ref( $job->{indicator} ) eq 'HASH' ) {
        my $existing_indicator = eval {
            $self->{indicators}->get_indicator( $job->{indicator}{name} || $job->{name} );
        } || {};
        my $running_payload = eval {
            $self->{indicators}->collector_indicator_candidate(
                $job,
                existing => $existing_indicator,
                status   => 'running',
            );
        };
        if ($running_payload) {
            eval {
                $self->{indicators}->set_indicator(
                    $running_payload->{name},
                    %{$running_payload},
                );
            };
        }
    }

    my $indicator_payload;
    my ( $stdout, $stderr, $exit_code, $timed_out ) = ( '', '', 255, 0 );
    my $ok = eval {
        ( $stdout, $stderr, $exit_code, $timed_out ) = $self->_run_job(
            mode       => $mode,
            source     => $source,
            cwd        => $cwd,
            env        => $effective_env,
            timeout_ms => $timeout_ms,
        );

        if ( $self->{indicators} && ref( $job->{indicator} ) eq 'HASH' ) {
            my $existing_indicator = eval {
                $self->{indicators}->get_indicator( $job->{indicator}{name} || $job->{name} );
            } || {};
            $indicator_payload = $self->{indicators}->collector_indicator_candidate(
                $job,
                existing => $existing_indicator,
                status => $exit_code ? 'error' : 'ok',
            );
            my $materialized = eval {
                $self->_materialize_indicator_state(
                    job       => $job,
                    indicator => $indicator_payload,
                    stdout    => $stdout,
                );
            };
            if ( !$materialized ) {
                my $error = "$@";
                $error =~ s/\s+\z//;
                $stderr = $self->_append_error_text( $stderr, $error );
                $exit_code = 255 if !$exit_code;
                $indicator_payload->{status} = 'error';
            }
            else {
                $indicator_payload = $materialized;
            }
        }
        return 1;
    };
    if ( !$ok ) {
        my $error = "$@";
        $error =~ s/\s+\z//;
        $stderr = $self->_append_error_text( $stderr, $error );
        $exit_code = 255;
    }

    $self->{collectors}->mark_run_finished(
        $name,
        exit_code => $exit_code,
        stdout    => $stdout,
        stderr    => $stderr,
        started_at => $started_at,
        output_format => $job->{output_format},
        timed_out  => $timed_out,
    );
    if ($indicator_payload) {
        $indicator_payload->{status} = $exit_code ? 'error' : 'ok';
        $self->{indicators}->set_indicator(
            $indicator_payload->{name},
            %{$indicator_payload},
        );
    }

    return {
        name      => $name,
        exit_code => $exit_code,
        stdout    => $stdout,
        stderr    => $stderr,
        timed_out => $timed_out ? 1 : 0,
    };
}

# _resolve_collector_cwd_alias($name)
# Resolves a relative collector cwd from configured aliases, then installed
# skill Folder.pm aliases, without dispatching arbitrary registry methods.
# Input: relative cwd or alias string.
# Output: resolved path string, or the original string if no alias applies.
sub _resolve_collector_cwd_alias {
    my ( $self, $name ) = @_;
    my $paths = $self->{paths};
    return $name if !defined $name || ref($name);
    return $name if !$paths->can('named_paths') || !$paths->can('resolve_dir');

    my $config = Developer::Dashboard::Config->for_paths($paths);
    $paths->register_named_paths( $config->path_aliases );
    my $configured = $paths->named_paths;
    return $paths->resolve_dir($name) if exists $configured->{$name};

    if ( $name =~ /\A[A-Za-z0-9_.-]+\.[A-Za-z0-9_.-]+\z/ ) {
        require Developer::Dashboard::CLI::Paths;
        my $target = Developer::Dashboard::CLI::Paths::_skill_folder_alias_target(
            paths => $paths,
            name  => $name,
        );
        return $target if defined $target;
    }

    return $name;
}

# _normalize_timeout_ms($job)
# Normalizes a collector job timeout to milliseconds, preferring an explicit
# millisecond value and otherwise converting the seconds-keyed timeout, so a
# persisted-and-reloaded job keeps the same effective timeout instead of being
# re-inflated by 1000x.
# Input: collector job hash reference.
# Output: timeout in milliseconds, or undef when no timeout is configured.
sub _normalize_timeout_ms {
    my ( $self, $job ) = @_;
    return undef if ref($job) ne 'HASH';
    return $job->{timeout_ms} if $job->{timeout_ms};
    return $job->{timeout} * 1000 if $job->{timeout};
    return undef;
}

# _materialize_indicator_state(%args)
# Renders TT-backed collector indicator fields into their live persisted values.
# Input: collector job hash, normalized indicator hash, and stdout text.
# Output: normalized indicator hash reference with rendered live values.
sub _materialize_indicator_state {
    my ( $self, %args ) = @_;
    my $job       = $args{job}       || die 'Missing collector job';
    my $indicator = $args{indicator} || die 'Missing indicator payload';
    my %materialized = %{$indicator};

    if ( defined $materialized{icon_template} && $materialized{icon_template} ne '' ) {
        $materialized{icon} = $self->_render_indicator_icon_template(
            collector_name => $job->{name},
            template       => $materialized{icon_template},
            stdout         => $args{stdout},
        );
    }

    return \%materialized;
}

# _render_indicator_icon_template(%args)
# Renders one collector indicator icon TT template against stdout JSON.
# Input: collector_name string, TT template string, and stdout JSON text.
# Output: rendered icon string.
sub _render_indicator_icon_template {
    my ( $self, %args ) = @_;
    my $collector_name = $args{collector_name} || die 'Missing collector name';
    my $template_text  = $args{template}       || die 'Missing indicator icon template';
    my $vars = $self->_indicator_template_vars(
        collector_name => $collector_name,
        stdout         => $args{stdout},
    );
    my $tt = Template->new();
    my $rendered = '';
    $tt->process( \$template_text, $vars, \$rendered )
      or die sprintf "Collector '%s' indicator icon template failed: %s\n", $collector_name, $tt->error();
    return $rendered;
}

# _indicator_template_vars(%args)
# Decodes collector stdout JSON into the TT variable set for indicator
# templates.
# Input: collector_name string and stdout JSON text.
# Output: hash reference of template variables.
sub _indicator_template_vars {
    my ( $self, %args ) = @_;
    my $collector_name = $args{collector_name} || die 'Missing collector name';
    my $stdout = defined $args{stdout} ? $args{stdout} : '';
    my $decoded = eval { json_decode($stdout) };
    if ($@) {
        my $error = "$@";
        $error =~ s/\s+\z//;
        die sprintf "Collector '%s' indicator icon template requires collector stdout JSON: %s\n", $collector_name, $error;
    }

    my %vars = ( data => $decoded );
    if ( ref($decoded) eq 'HASH' ) {
        %vars = ( %vars, %{$decoded} );
    }
    return \%vars;
}

# _append_error_text($stderr, $error)
# Appends one explicit runtime error line to captured stderr text.
# Input: existing stderr text and error text string.
# Output: merged stderr text string.
sub _append_error_text {
    my ( $self, $stderr, $error ) = @_;
    $stderr = '' if !defined $stderr;
    $error  = '' if !defined $error;
    return $stderr if $error eq '';
    $stderr .= "\n" if $stderr ne '' && $stderr !~ /\n\z/;
    return $stderr . $error . "\n";
}

# _collector_source($job)
# Resolves whether a collector should execute shell command text or Perl code.
# Input: collector job hash reference.
# Output: list of execution mode string and source text string.
sub _collector_source {
    my ( $self, $job ) = @_;
    return ( 'command', $job->{command} ) if defined $job->{command} && $job->{command} ne '';
    return ( 'code', $job->{code} ) if defined $job->{code} && $job->{code} ne '';
    my $name = ref($job) eq 'HASH' ? ( $job->{name} || '(unnamed)' ) : '(unnamed)';
    die "Collector '$name' missing command or code";
}

# _run_job(%args)
# Dispatches collector execution to shell-command or Perl-code mode.
# Input: mode string, source text, cwd path, env hash, and timeout_ms.
# Output: list of stdout, stderr, exit_code, and timed_out flag.
sub _run_job {
    my ( $self, %args ) = @_;
    my $mode = $args{mode} || die 'Missing collector mode';
    return $self->_run_command(%args) if $mode eq 'command';
    return $self->_run_code(%args) if $mode eq 'code';
    die "Unknown collector mode '$mode'";
}

# start_loop($job)
# Starts a managed collector loop for interval or cron schedules.
# Input: collector job hash reference.
# Output: existing or newly spawned collector child-process PID integer.
sub start_loop {
    my ( $self, $job ) = @_;
    my $interval = $self->_effective_interval_seconds($job);
    my $configured_interval = defined $job->{interval} ? $job->{interval} : 30;
    my $name = $job->{name} || die 'Collector job missing name';
    my $schedule_mode = $self->_schedule_mode($job);
    die "Collector '$name' uses manual schedule and should be run on demand" if $schedule_mode eq 'manual';
    if ( $schedule_mode eq 'cron' ) {
        my ( undef, $cron_error ) = _parse_cron_expression( $job->{cron} );
        die "Collector '$name' has invalid cron expression: $cron_error\n" if $cron_error;
    }

    # DD-737: a collector with neither 'command' nor 'code' used to be launched
    # into a loop anyway, which then died on its very first tick inside
    # _collector_source and every tick after that, forever, without ever
    # disabling itself - observed on a real machine as hundreds of unreaped
    # zombie loop-worker processes from one permanently misconfigured
    # collector. _collector_source already performs exactly the check this
    # needs; running it here, before any pidfile or child-process launch, turns a doomed
    # loop into an immediate, visible failure instead.
    $self->_collector_source($job);

    my $pidfile = $self->_pidfile($name);
    my $title   = $self->_process_title($name);

    my $adopted_pid = $self->_adopt_existing_loop_if_running(
        pidfile       => $pidfile,
        name          => $name,
        title         => $title,
        interval      => $interval,
        schedule_mode => $schedule_mode,
    );
    return $adopted_pid if defined $adopted_pid;

    return $self->_start_windows_loop_process(
        configured_interval => $configured_interval,
        interval            => $interval,
        job                 => $job,
        name                => $name,
        schedule_mode       => $schedule_mode,
        title               => $title,
    );
}

# _adopt_existing_loop_if_running(%args)
# Checks whether a collector loop is already running for this name and, if
# so, adopts it - rewriting its recorded state (and repairing a missing
# pidfile) rather than letting start_loop spawn a duplicate process. Runs before
# any child-process launch, so it carries none of start_loop's process-start timing risk.
# Input: pidfile path, collector name, process title, effective interval,
# and schedule mode.
# Output: the adopted PID if a genuinely running loop was found and adopted;
# undef if start_loop should proceed to spawn a fresh loop process.
sub _adopt_existing_loop_if_running {
    my ( $self, %args ) = @_;
    my ( $pidfile, $name, $title, $interval, $schedule_mode )
      = @args{qw(pidfile name title interval schedule_mode)};

    # The pidfile is a RECORD of what is running, not the authority on it. Asking
    # only the file is what let 27 supervisor loops accumulate for a collector
    # declared singleton: once the file was gone - a crash before the write, a
    # cleanup, a /tmp sweep - every start launched another loop that nothing could
    # see, stop or count, and each one went on spawning work every interval.
    #
    # So if the record is missing, ask the process table before spawning, then
    # consult the parent's state record if process-title matching has not caught
    # a newly started child process yet. An existing loop is adopted and its record
    # rewritten, which is both the correct outcome and the repair of the missing
    # file.
    my $existing = -f $pidfile ? do { my $recorded = slurp_file($pidfile); chomp $recorded; $recorded } : undef;
    if (!$existing) {
        $existing = $self->_find_running_loop($name);
        if (!$existing) {
            # The launcher records the spawned process PID and its intended title before
            # returning from start_loop. A concurrent start can therefore see a
            # valid state record while the child is still adopting that title,
            # which makes process-table matching temporarily miss it. Consult
            # that launcher-written state before deciding to spawn another loop.
            # loop_state dies on a state file that stays empty or torn (a
            # write caught half way, a crash mid-write). That is no record
            # of a running loop, so it must mean "nothing to adopt" and let
            # start_loop spawn, not make the start itself die.
            my $state = eval { $self->loop_state($name) };
            my $state_pid = ref($state) eq 'HASH' ? $state->{pid} : undef;
            $existing = $state_pid
              if defined $state_pid
              && "$state_pid" =~ /\A[1-9][0-9]*\z/
              && $self->_state_confirms_managed_loop( $name, $state_pid );
        }
    }

    # Truthy rather than merely defined, and that is the guarantee the line above
    # already gives: an empty or zero pidfile leaves $existing false, and that case
    # is replaced by process-table and state discovery, each of which returns a
    # live pid or undef. So a false-but-defined $existing cannot arrive here.
    #
    # This read `defined $existing` with a further `$pid &&` inside, and that inner
    # test was the last genuinely uncovered condition in lib (DD-532): unreachable
    # by construction, while looking reachable enough that three rounds of theories
    # were spent on an unrelated line before anyone read the per-outcome counts.
    # Deleting the dead test beats annotating it - the guarantee is now stated once,
    # where it actually holds, rather than re-checked where it cannot fail.
    if ($existing) {
        my $pid = $existing;
        # Recognize an already-running managed loop by its recorded state as
        # well as by proc/ps identity, so the supervisor's start_loop does not
        # create a DUPLICATE loop when it races the fresh loop before that loop
        # has set its process title.
        if ( $self->_is_managed_loop( $pid, $name ) || $self->_state_confirms_managed_loop( $name, $pid ) ) {
            $self->_write_loop_state(
                $name,
                {
                    pid          => $pid,
                    name         => $name,
                    process_name => $title,
                    interval     => $interval,
                    schedule     => $schedule_mode,
                    status       => 'running',
                    heartbeat_at => _now_iso8601( tz => "local" ),
                }
            );

            # Repair the missing record, AFTER the state and never before:
            # running_loops keys on the pidfile and identifies the pid from the
            # recorded state, so a pidfile existing without one is exactly the
            # window DD-488 closed. Adopting a loop found in the process table and
            # leaving its pidfile absent would fix the duplicate while leaving the
            # collector invisible to stop and to status, which both key off that
            # file - one missing record causing two more symptoms.
            #
            # CORE::close, not the plain close: this file imports POSIX::close,
            # which shadows the built-in with the raw close(2) - it closes the
            # descriptor WITHOUT flushing the stdio buffer, so the pid written
            # above stayed buffered and the pidfile on disk was empty until
            # this handle went out of scope (the same hazard left loop.json
            # empty and killed t/07 test 577). The close stays unchecked, as
            # before: a failed close must not kill start_loop outright.
            if ( !-f $pidfile ) {
                open my $fh, '>', $pidfile or die "Unable to write $pidfile: $!";
                print {$fh} $pid;
                CORE::close $fh;
                $self->{paths}->secure_file_permissions($pidfile);
            }
            return $pid;
        }
        $self->_cleanup_loop_files($name);
    }

    return undef;
}


# _start_windows_loop_process(%args)
# Launches one detached collector loop helper through the native GoRoutine
# process API on every supported operating system.
# Input: collector job hash, collector name, title, effective interval,
# configured interval, and schedule mode.
# Output: detached loop pid integer.
sub _start_windows_loop_process {
    my ( $self, %args ) = @_;
    my $job                 = $args{job}                 || die 'Missing collector job';
    my $name                = $args{name}                || die 'Missing collector name';
    my $title               = $args{title};
    $title = $self->_process_title($name) if !$title;
    my $interval            = defined $args{interval} ? $args{interval} : 30;
    my $configured_interval = defined $args{configured_interval} ? $args{configured_interval} : 30;
    my $schedule_mode       = $args{schedule_mode}       || 'interval';
    my $pidfile             = $self->_pidfile($name);

    # Item 66: the stored job records only what the job itself
    # configures. The resolved interval default (30) is a runtime
    # figure - it lives in the loop state, not in the job - so a
    # cron job must not gain an interval here, and a stamped one is
    # dropped again whenever the resolved mode is cron (the mode
    # _schedule_mode resolves, where cron beats interval). An
    # interval job keeps its own configured value untouched.
    my %stored_job = %{$job};
    if ( $schedule_mode eq 'cron' ) {
        delete $stored_job{interval};
    }
    $stored_job{schedule} = $schedule_mode;
    $self->{collectors}->write_job( $name, \%stored_job );

    my @command = $self->_windows_background_loop_command($name);
    # The loop's identity marker travels in the INITIAL environ, not in a
    # post-exec $ENV assignment: the kernel environ block is fixed at exec,
    # so a variable assigned after startup is invisible to /proc readers on
    # every platform. The marker is what identifies the loop where its $0
    # title cannot be observed (Windows, and qemu user-mode emulation, where
    # the guest's $0 write never reaches the host's /proc). Workers are NOT
    # given it: _run_loop_child deletes it from %ENV before spawning any,
    # so a worker can never be mistaken for its supervisor by this test.
    # The runtime marker travels the same way: it is the environ-visible
    # runtime identity, and the finder scopes its title and marker branches
    # through it, so a loop from another runtime is never adopted.
    #
    # The markers are localized into this process's %ENV for the spawn call
    # itself, not only passed in the env option: the GoRoutine wrapper
    # honours that option on Windows (it merges the overrides into the
    # parent environ for the spawn), but on POSIX the native spawn passes
    # the parent environ verbatim and never reads the option, so the
    # markers would never reach the child's initial environ there. The
    # localization ends when this block exits, so the markers never leak
    # into this process's own environment - and the loop child deletes
    # them from its %ENV before spawning workers, while its /proc environ
    # block (the initial one) still shows them.
    my $runtime_key = $self->_runtime_state_key;
    my $pid;
    {
        local $ENV{DEVELOPER_DASHBOARD_LOOP_NAME}    = $name;
        local $ENV{DEVELOPER_DASHBOARD_LOOP_RUNTIME} = $runtime_key;
        $pid = $self->_spawn_windows_background_command( @command, { env => { DEVELOPER_DASHBOARD_LOOP_NAME => $name, DEVELOPER_DASHBOARD_LOOP_RUNTIME => $runtime_key } } );
    }
    die "Unable to launch collector '$name' on Windows\n" if !$pid;

    $self->_write_loop_state(
        $name,
        {
            pid          => $pid,
            name         => $name,
            process_name => $title,
            command      => $job->{command},
            cwd          => $job->{cwd},
            interval     => $interval,
            ( $interval != $configured_interval ? ( configured_interval => $configured_interval ) : () ),
            schedule     => $schedule_mode,
            status       => 'starting',
            started_at   => _now_iso8601( tz => "local" ),
            heartbeat_at => _now_iso8601( tz => "local" ),
        }
    );
    open my $fh, '>', $pidfile or die "Unable to write $pidfile: $!";
    print {$fh} $pid;
    # CORE::close: plain close is POSIX::close in this file (raw, no flush).
    CORE::close $fh;
    $self->{paths}->secure_file_permissions($pidfile);
    return $pid;
}

# _run_loop_child(%args)
# Runs the managed collector child loop, including daemon setup and loop work.
# Input: collector job, name, process title, interval, schedule mode, and optional daemonize/single_tick flags.
# Output: true value for test mode or never returns in normal daemon mode.
sub _run_loop_child {
    my ( $self, %args ) = @_;
    my $job           = $args{job}           || die 'Missing collector job';
    my $name          = $args{name}          || die 'Missing collector name';
    my $title         = $args{title};
    $title = $self->_process_title($name) if !$title;
    my $interval      = defined $args{interval} ? $args{interval} : 30;
    my $schedule_mode = $args{schedule_mode} || 'interval';
    my $daemonize     = exists $args{daemonize} ? $args{daemonize} : 1;
    my $single_tick   = $args{single_tick} ? 1 : 0;

    $self->_scrub_coverage_environment;

    if ($daemonize) {
        $self->_detach_process_session;
        open STDIN, '<', File::Spec->devnull() or die $!;
        open STDOUT, '>>', $self->{files}->collector_log or die $!;
        open STDERR, '>>', $self->{files}->collector_log or die $!;
        $self->_close_inherited_fds( close_ipc => 1 );
    }

    # The identity marker is NOT assigned here any more. It arrives in the
    # child's INITIAL environ (see _start_windows_loop_process): the kernel
    # environ block is fixed at exec, so a post-exec $ENV assignment is
    # invisible to /proc readers and the marker was a dead recognition path.
    # It is deleted from %ENV instead, before any worker is spawned, so a
    # worker forked from this loop cannot inherit it and be mistaken for a
    # second supervisor by the marker test. The loop's own /proc environ
    # block still shows it - that block is the initial one, unaffected by
    # this delete. The runtime marker is deleted the same way, so a worker
    # never carries this runtime's identity either.
    delete $ENV{DEVELOPER_DASHBOARD_LOOP_NAME};
    delete $ENV{DEVELOPER_DASHBOARD_LOOP_RUNTIME};
    $ENV{DEVELOPER_DASHBOARD_LOOP_STATUS} = 'running';
    $0 = $title;
    local $SIGNAL_RUNNER    = $self;
    local $SIGNAL_LOOP_NAME = $name;
    my %active_workers;
    local $SIGNAL_LOOP_WORKERS = \%active_workers;
    local $SIG{CHLD} = sub {
        return if !$SIGNAL_RUNNER || ref($SIGNAL_LOOP_WORKERS) ne 'HASH';
        $SIGNAL_RUNNER->_reap_finished_loop_workers($SIGNAL_LOOP_WORKERS);
        return;
    };
    local $SIG{TERM} = \&_signal_stop;
    local $SIG{INT}  = \&_signal_stop;
    local $SIG{HUP}  = \&_signal_stop;
    my ( $execution_mode, $max_parallel ) = $self->_collector_execution_policy($job);

    # The process this loop's lifetime is tied to, when the starter opted
    # in through DEVELOPER_DASHBOARD_LIFETIME_PID, how many polls in a
    # row it has been seen dead, and how long the loop has slept since
    # the last poll. Undef pid when the starter did not opt in, which is
    # every ordinary user: the sleep below then never polls anything.
    my $lifetime_owner = { pid => $self->_lifetime_owner_pid, dead_polls => 0, slept => 0 };

    # Item 66 part 2: the loop seeds its own started_at. The spawning
    # parent's seed is written once by another process, and the loop's
    # later state writes only carry it forward through the
    # _write_loop_state merge, so a state file lost or torn while the
    # loop lives came back without it and the collector list Uptime
    # fell back to '-' for a running loop. The loop therefore keeps
    # the moment it began and restores that moment on any tick whose
    # recorded state has lost it; a recorded started_at (the parent's
    # seed, or a value a later writer set) is preserved exactly as
    # read, never overwritten by the loop's own. The choice is
    # settled again at write time: a tick whose started_at came
    # from the recorded state passes the loop's seed with its
    # write as the fallback, so a state file lost or torn between
    # the tick's read and its write is recreated holding the seed
    # (the loop's real age), while a record still standing keeps
    # its recorded value exactly.
    my $loop_started_at = _now_iso8601( tz => "local" );

    while (1) {
        $self->_reap_finished_loop_workers( \%active_workers );
        my $recorded_state = eval { $self->loop_state($name) };
        $recorded_state = {} if ref($recorded_state) ne 'HASH';
        my $started_at = $recorded_state->{started_at} || $loop_started_at;
        my $started_at_fallback = $recorded_state->{started_at}
          ? $loop_started_at
          : undef;
        $self->_write_loop_state(
            $name,
            {
                pid          => $$,
                name         => $name,
                process_name => $title,
                command      => $job->{command},
                cwd          => $job->{cwd},
                interval     => $interval,
                ( $interval != ( defined $job->{interval} ? $job->{interval} : 30 ) ? ( configured_interval => ( defined $job->{interval} ? $job->{interval} : 30 ) ) : () ),
                schedule     => $schedule_mode,
                status       => 'running',
                mode         => $execution_mode,
                multiple     => $max_parallel,
                active_runs  => scalar keys %active_workers,
                active_worker_pids => [ $self->_active_worker_pids( \%active_workers ) ],
                started_at   => $started_at,
                ( defined $started_at_fallback ? ( _started_at_fallback => $started_at_fallback ) : () ),
                heartbeat_at => _now_iso8601( tz => "local" ),
            }
        );
        my $due = $self->_job_is_due( $job, $name );
        if ( $due && scalar( keys %active_workers ) < $max_parallel ) {
            my $worker_pid = eval { $self->_start_loop_worker( $job, $name, $title ) };
            if ($@) {
                my $error = "$@";
                my $message = sprintf "[%s][%s] %s\n", _now_iso8601( tz => "local" ), $name, $error;
                $self->{files}->append( 'collector_log', $message );
                $self->{collectors}->append_log_entry(
                    $name,
                    happened_at => _now_iso8601( tz => "local" ),
                    error       => $error,
                    source      => 'loop error',
                );
                $self->_write_loop_state(
                    $name,
                    {
                        pid          => $$,
                        name         => $name,
                        process_name => $title,
                        command      => $job->{command},
                        cwd          => $job->{cwd},
                        interval     => $interval,
                        ( $interval != ( defined $job->{interval} ? $job->{interval} : 30 ) ? ( configured_interval => ( defined $job->{interval} ? $job->{interval} : 30 ) ) : () ),
                        schedule     => $schedule_mode,
                        status       => 'error',
                        mode         => $execution_mode,
                        multiple     => $max_parallel,
                        active_runs  => scalar keys %active_workers,
                        active_worker_pids => [ $self->_active_worker_pids( \%active_workers ) ],
                        started_at   => $started_at,
                        ( defined $started_at_fallback ? ( _started_at_fallback => $started_at_fallback ) : () ),
                        heartbeat_at => _now_iso8601( tz => "local" ),
                        error        => $error,
                    }
                );
            }
            elsif ($worker_pid) {
                $active_workers{$worker_pid} = 1;
                $self->_write_loop_state(
                    $name,
                    {
                        active_runs        => scalar keys %active_workers,
                        active_worker_pids => [ $self->_active_worker_pids( \%active_workers ) ],
                    }
                );
            }
        }
        $self->_sleep_until_next_tick(
            interval       => $schedule_mode eq 'cron' ? 1 : $interval,
            active_workers => \%active_workers,
            name           => $name,
            lifetime_owner => $lifetime_owner,
        );
        if ($single_tick) {
            $self->_settle_single_tick_workers( \%active_workers );
            return 1;
        }
    }
}

# _collector_execution_policy($job)
# Normalizes one collector loop execution policy from config, defaulting to
# singleton mode and a bounded multiple-run limit when requested.
# Input: collector job hash reference.
# Output: execution mode string and maximum parallel run count integer.
sub _collector_execution_policy {
    my ( $self, $job ) = @_;
    $job ||= {};
    my $mode = defined $job->{mode} && $job->{mode} ne '' ? $job->{mode} : 'singleton';
    die "Collector '$job->{name}' has unsupported mode '$mode'" if $mode ne 'singleton' && $mode ne 'multiple';
    return ( 'singleton', 1 ) if $mode eq 'singleton';
    my $max_parallel = defined $job->{multiple} ? $job->{multiple} : 2;
    die "Collector '$job->{name}' multiple value must be a positive integer"
      if $max_parallel !~ /^\d+$/ || $max_parallel < 1;
    return ( 'multiple', $max_parallel + 0 );
}

# _effective_interval_seconds($job)
# Normalizes one collector loop interval and applies a safety floor for
# dashboard-recursive shell collectors unless fast polling is explicitly
# allowed.
# Input: collector job hash reference.
# Output: positive numeric interval in seconds.
sub _effective_interval_seconds {
    my ( $self, $job ) = @_;
    $job ||= {};
    my $interval = defined $job->{interval} && $job->{interval} =~ /^(?:\d+|\d*\.\d+)$/ && $job->{interval} > 0
      ? $job->{interval} + 0
      : 30;
    return $interval if $job->{allow_fast_poll} || $job->{allow_fast_dashboard_poll};

    my $minimum = $self->_minimum_dashboard_command_interval_seconds;
    return $interval if $minimum < 1;
    return $interval if !$self->_is_dashboard_subcommand_collector($job);
    return $minimum if $interval < $minimum;
    return $interval;
}

# _minimum_dashboard_command_interval_seconds()
# Returns the safety floor for dashboard-recursive collector commands.
# Input: none.
# Output: non-negative numeric interval floor in seconds.
sub _minimum_dashboard_command_interval_seconds {
    my ($self) = @_;
    my $value = $ENV{DEVELOPER_DASHBOARD_MIN_DASHBOARD_COMMAND_INTERVAL_SECONDS};
    return 30 if !defined $value || $value eq '';
    return 30 if $value !~ /^(?:\d+|\d*\.\d+)$/;
    return $value + 0;
}

# _is_dashboard_subcommand_collector($job)
# Detects shell-command collectors that re-enter dashboard itself, which are
# significantly heavier than direct shell probes and should not hot-loop by
# default.
# Input: collector job hash reference.
# Output: boolean true when the collector command dispatches dashboard.
sub _is_dashboard_subcommand_collector {
    my ( $self, $job ) = @_;
    return 0 if ref($job) ne 'HASH';
    my $command = $job->{command};
    return 0 if !defined $command || $command eq '';
    return 1 if $command =~ /\A\s*(?:dashboard|d2)(?:\s|$)/;
    return 1 if $command =~ /\A\s*(?:"[^"]*\/(?:dashboard|d2)"|'[^']*\/(?:dashboard|d2)'|[^\s]+\/(?:dashboard|d2))(?:\s|$)/;
    return 0;
}

# _start_loop_worker($job, $name)
# Starts one collector execution worker from the scheduling loop so long
# collector runs do not block future interval ticks.
# Input: collector job hash reference and collector name string.
# Output: worker pid integer in the parent or never returns in the child.
sub _start_loop_worker {
    my ( $self, $job, $name, $title ) = @_;
    my @command = $self->_windows_background_worker_command( $name, $$ );
    return $self->_spawn_windows_background_command(@command);
}

# _run_loop_worker($job, $name, $title, $loop_pid)
# Executes one scheduled collector run in a worker child process.
# Input: collector job hash reference, collector name string, loop process
# title string, and owning loop pid integer.
# Output: never returns in normal operation.
sub _run_loop_worker {
    my ( $self, $job, $name, $title, $loop_pid ) = @_;
    $0 = "d2 collector worker: $name";
    setsid() if !is_windows();
    # The worker inherits its standard handles from the native spawn layer, and
    # on Windows those handles have no Perl file descriptor behind them, so
    # Capture::Tiny's >&STDOUT duplication inside a job fails with
    # 'Inappropriate I/O control operation' and its <&STDIN duplication fails
    # with 'Bad file descriptor', and the job dies before its command runs.
    # Re-open the handles to the same log files the spawn layer already
    # targets (STDIN from devnull, matching the stdin the spawn layer already
    # passes; collector commands never read stdin), so the worker has real
    # descriptors before it runs. Windows only: on POSIX the worker is forked
    # from the daemonized loop child, which already has both handles on the
    # collector log, so there is nothing to repair — and re-opening STDERR
    # here would send worker stderr to '<log>.stderr', a different file
    # from the loop's own stderr.
    if ( is_windows() ) {
        open STDIN,  '<', File::Spec->devnull() or die $!;
        open STDOUT, '>>', $self->{files}->collector_log or die $!;
        open STDERR, '>>', $self->{files}->collector_log . '.stderr' or die $!;
    }
    local $SIG{TERM} = 'DEFAULT';
    local $SIG{INT}  = 'DEFAULT';
    local $SIG{HUP}  = 'DEFAULT';
    my $ok = eval { $self->run_once($job); 1 };
    if ( !$ok ) {
        my $error = "$@";
        my $message = sprintf "[%s][%s] %s\n", _now_iso8601( tz => "local" ), $name, $error;
        $self->{files}->append( 'collector_log', $message );
        $self->{collectors}->append_log_entry(
            $name,
            happened_at => _now_iso8601( tz => "local" ),
            error       => $error,
            source      => 'loop error',
        );
        my $state_pid      = $loop_pid;
        $state_pid = $$ if !$state_pid;
        my $state_title    = $title;
        $state_title = $self->_process_title($name) if !$state_title;
            my $state_schedule = $self->_schedule_mode($job);
        $self->_write_loop_state(
            $name,
            {
                pid          => $state_pid,
                name         => $name,
                process_name => $state_title,
                command      => $job->{command},
                cwd          => $job->{cwd},
                interval     => $job->{interval},
                schedule     => $state_schedule,
                status       => 'error',
                error        => $error,
                heartbeat_at => _now_iso8601( tz => "local" ),
            }
        );
        exit 255;
    }
    exit 0;
}

# _reap_finished_loop_workers($active_workers)
# Reaps exited scheduled worker children and removes them from the active set
# so bounded parallel collector modes do not leak zombies.
# Input: hash reference keyed by active worker pid.
# Output: count of reaped worker processes.
sub _reap_finished_loop_workers {
    my ( $self, $active_workers ) = @_;

    # A REAP MUST LEAVE THE EXIT STATUS AND ERRNO AS IT FOUND THEM. The loop
    # runs this from its CHLD handler, and a handler can be delivered
    # straight after a system() the loop made itself, between the system()
    # and the statement that reads its exit status. Each wait below writes
    # the exit status: -1 while a worker is still running or is not a child
    # (with errno ECHILD), the worker's own status when it is reaped. A
    # "system ...; return $? >> 8" in the loop would then read a status the
    # command never set. Both values are restored when this sub returns,
    # whichever caller it has. The guard is here and not in
    # _waitpid_nonblocking because this sub is that wrapper's only caller
    # and no caller of this sub reads a worker's exit status.
    local $?;
    local $!;
    $active_workers ||= {};
    my $reaped = 0;
    for my $pid ( keys %{$active_workers} ) {
        my $waited = $self->_waitpid_nonblocking($pid);
        next if $waited != $pid;
        delete $active_workers->{$pid};
        $reaped++;
    }
    return $reaped;
}

# _waitpid_nonblocking($pid)
# Wraps non-blocking waitpid so loop-reap behaviour can be tested without
# relying on process timing races.
# Input: worker pid integer.
# Output: waitpid return value.
sub _waitpid_nonblocking {
    my ( $self, $pid ) = @_;
    if ( is_windows() ) {
        # A GoRoutine child is reaped through the native process API, which
        # the spawn registry keeps alive until it is collected. Any other
        # pid falls through to waitpid, which keeps its existing behaviour
        # for it.
        require Developer::Dashboard::GoRoutine;
        return $pid if Developer::Dashboard::GoRoutine::reap_child($pid);
    }
    return waitpid( $pid, 1 );
}

# _terminate_loop_workers($active_workers[, $identity])
# Stops and reaps all active scheduled collector workers during loop shutdown.
# Input: hash reference keyed by active worker pid, plus an optional identity
# hash reference (name, loop_pid, recorded_at) describing the loop the pids
# were recorded for. The identity drives the bystander gate below on every
# platform; the per-platform evidence differs (see _worker_pid_is_verified).
# Output: true value.
sub _terminate_loop_workers {
    my ( $self, $active_workers, $identity ) = @_;
    $active_workers ||= {};
    if ( $identity && $identity->{loop_pid} ) {
        # Bystander gate (item 60, Finding 1): the persisted worker set is
        # read at stop time, and a pid in it can have been reused by an
        # unrelated process spawned after the set was written - the sweep's
        # tree kill would then destroy a bystander. A running pid is killed
        # only when its identity verifies as a worker of this loop (see
        # _worker_pid_is_verified). A pid that fails is not killed and not
        # reaped: the recorded worker is gone by definition of the reuse,
        # so the sweep's purpose for that pid is already met, and the skip
        # is logged so the leftover stays visible.
        for my $pid ( keys %{$active_workers} ) {
            if ( !$self->_pid_is_running($pid) ) {
                # The recorded worker is gone: nothing to kill, and
                # the running check has already attempted its reap.
                # Remove it here all the same, so its number can
                # never reach the kill and reap loops below
                # unverified - if the number is reused in the
                # interim, the unconditional group kill and reap in
                # the last loop would land on the reuser, against
                # the contract stated above.
                delete $active_workers->{$pid};
                next;
            }
            next if $self->_worker_pid_is_verified( $pid, $identity );
            $self->_log_worker_sweep_skip( $pid, $identity );
            delete $active_workers->{$pid};
        }
    }
    for my $pid ( keys %{$active_workers} ) {
        next if !$self->_pid_is_running($pid);
        kill 15, -$pid if !is_windows();
        if ( is_windows() ) {
            # Tree-kill FIRST, while the worker is still alive. taskkill /T
            # roots the kill at the worker pid, and a worker already dead
            # from TERM answers "process not found", so its
            # powershell/command descendants survive orphaned: probe643
            # proved stop_loop left the singleton worker's powershell and
            # long-running perl command running (t/07 643), because the
            # TERM below killed the worker at once and the tree kill in
            # the escalation loop below was then skipped as "not running".
            # A tree kill on the live worker takes the whole subtree down
            # (probe643 part C). Perl kill TERM never reaches a
            # CreateProcess child (it has no console to deliver the event
            # to); terminate through the native process API instead, for
            # any worker the tree kill leaves behind. taskkill is resolved
            # through _taskkill_command, the same helper RuntimeManager's
            # _send_signal uses, so both kill paths find the same program
            # (a bare name handed to system() only ever finds a .exe).
            my @taskkill = ( _taskkill_command(), '/PID', $pid, '/T', '/F' );
            capture { system @taskkill };
            if ( $self->_pid_is_running($pid) ) {
                require Developer::Dashboard::GoRoutine;
                Developer::Dashboard::GoRoutine::terminate_process( $pid, 'TERM' );
            }
        }
        else {
            kill 15, $pid;
        }
    }
    for my $pid ( keys %{$active_workers} ) {
        for ( 1 .. 20 ) {
            last if !$self->_pid_is_running($pid);
            sleep 0.1;
        }
        # Send the group SIGKILL unconditionally: a command child that ignores
        # SIGTERM can still be alive in the worker's process group even after
        # the worker (group leader) has exited, and a running leader is only
        # signalled directly when it is still alive. kill on an empty group is a
        # harmless no-op.
        kill 9, -$pid if !is_windows();
        if ( is_windows() ) {
            if ( $self->_pid_is_running($pid) ) {
                # The POSIX group SIGKILL has no Windows equivalent, because
                # the native spawn layer creates no process groups. taskkill
                # in tree mode is the equivalent: it kills the worker and
                # every descendant it spawned, so a TERM-ignoring command
                # child left in a dead worker's subtree does not survive.
                # Terminate the worker itself directly if the tree kill
                # leaves it behind.
                my @taskkill = ( _taskkill_command(), '/PID', $pid, '/T', '/F' );
                capture { system @taskkill };
                if ( $self->_pid_is_running($pid) ) {
                    require Developer::Dashboard::GoRoutine;
                    Developer::Dashboard::GoRoutine::terminate_process( $pid, 'KILL' );
                }
            }
        }
        elsif ( $self->_pid_is_running($pid) ) {
            kill 9, $pid;
        }
        # Wait, bounded, for the kill to take effect and the child to be
        # reapable before the single reap below: signal delivery and
        # process death lag under slow scheduling (qemu user-mode
        # emulation), so a lone non-blocking reap here can miss a child
        # that dies a moment later and leave it an unreaped zombie even
        # though this function promises to stop AND reap every worker.
        # _pid_is_running attempts a reap on each check, so this loop both
        # waits and reaps; it exits at once when the child is gone.
        for ( 1 .. 20 ) {
            last if !$self->_pid_is_running($pid);
            sleep 0.1;
        }
        $self->_reap_child_process($pid);
        delete $active_workers->{$pid};
    }
    return 1;
}

# _worker_pid_is_verified($pid, $identity)
# Decides whether the process now at one recorded worker pid is a worker of
# the loop the pid was recorded for. Two checks, both of which must
# positively pass; anything unknown fails closed, because a leftover worker
# is visible and sweepable while a wrongly killed bystander is gone. The
# evidence differs by platform: on Windows the launch command line and the
# CIM creation stamp; on POSIX the worker title the child sets on itself
# (its launch argv is overwritten by that title) and the kernel start time.
# Input: worker pid integer and the identity hash reference (name, loop_pid,
# recorded_at) the pid was recorded under.
# Output: boolean.
sub _worker_pid_is_verified {
    my ( $self, $pid, $identity ) = @_;
    return $self->_worker_pid_is_verified_posix( $pid, $identity ) if !is_windows();
    my ( $cmdline, $created ) = $self->_worker_process_identity($pid);
    return 0 if !defined $cmdline || $cmdline eq '';
    # Command identity: the process must carry this loop's own worker shape,
    # spawned as collector-worker-foreground --name <name> --loop-pid <pid>
    # (see _windows_background_worker_command). A bystander holding a reused
    # pid fails this outright.
    return 0 if $cmdline !~ /collector-worker-foreground\b/;
    my $loop_pid = $identity->{loop_pid};
    return 0 if $cmdline !~ /--loop-pid\s+\Q$loop_pid\E(?:\s|$|")/;
    my $name = $identity->{name};
    if ( defined $name && $name ne '' ) {
        return 0 if $cmdline !~ /--name\s+\Q$name\E(?:\s|$|")/;
    }
    # Creation bound: the recorded worker was alive at the state write that
    # recorded its pid, so a process created after that write cannot be the
    # recorded process, whatever its command line says. The two-second
    # tolerance absorbs timestamp granularity in the state file's mtime and
    # in the CIM creation stamp. A creation time that cannot be read fails
    # closed, like every other unknown here.
    if ( defined $identity->{recorded_at} ) {
        return 0 if !defined $created;
        return 0 if $created > $identity->{recorded_at} + 2;
    }
    return 1;
}

# _worker_process_identity($pid)
# Reads one process's command line and creation time on Windows via CIM, the
# same process-table source _read_process_title uses, in a single filtered
# query (each full enumeration costs seconds on Windows).
# Input: process id integer.
# Output: list of (command line string or undef, creation epoch seconds or
# undef).
sub _worker_process_identity {
    my ( $self, $pid ) = @_;
    local $?;
    return ( undef, undef ) if !defined $pid || $pid !~ /^\d+$/;
    my $powershell = _powershell_command;
    return ( undef, undef ) if !length $powershell;
    my $script = sprintf(
        q{$ErrorActionPreference = 'Stop'; Get-CimInstance Win32_Process | Where-Object { $_.ProcessId -eq %d } | ForEach-Object { $cmd = $_.CommandLine; if ($null -eq $cmd) { $cmd = '' }; $cmd = $cmd -replace '\s+', ' '; $t = ''; if ($null -ne $_.CreationDate) { $t = $_.CreationDate.ToUniversalTime().Ticks.ToString() }; [Console]::Out.WriteLine($cmd + [char]9 + $t) }},
        $pid,
    );
    my ( $line, undef, $exit_code ) = capture {
        system( $powershell, '-NoLogo', '-NoProfile', '-Command', $script );
        return $? >> 8;
    };
    return ( undef, undef ) if defined $exit_code && $exit_code != 0;
    return ( undef, undef ) if !defined $line;
    $line =~ s/\s+$//;
    return ( undef, undef ) if $line eq '';
    my ( $cmdline, $ticks ) = split /\t/, $line, 2;
    my $created;
    if ( defined $ticks && $ticks =~ /^\d+$/ ) {
        # CIM ticks are 100ns intervals since 0001-01-01 UTC; the Unix epoch
        # starts 621355968000000000 ticks in.
        $created = ( $ticks - 621355968000000000 ) / 10000000;
    }
    return ( $cmdline, $created );
}

# _worker_pid_is_verified_posix($pid, $identity)
# The POSIX half of the bystander gate. A worker child sets its own title to
# "d2 collector worker: <name>" (see _run_loop_worker), overwriting its
# launch argv, so the title is the command identity here; the creation bound
# is the same recorded-at rule as on Windows, read from the kernel start
# time instead of CIM.
# Input: worker pid integer and the identity hash reference.
# Output: boolean.
sub _worker_pid_is_verified_posix {
    my ( $self, $pid, $identity ) = @_;
    my $name = $identity->{name};
    return 0 if !defined $name || $name eq '';
    my $title = $self->_read_process_title($pid);
    return 0 if !defined $title || $title eq '';
    return 0 if $title !~ /\Ad2 collector worker: \Q$name\E(?:\s|$)/;
    if ( defined $identity->{recorded_at} ) {
        my $created = $self->_process_creation_epoch_posix($pid);
        return 0 if !defined $created;
        return 0 if $created > $identity->{recorded_at} + 2;
    }
    return 1;
}

# _process_creation_epoch_posix($pid)
# Returns one process's creation time as epoch seconds on POSIX: the boot
# time from $PROCFS_ROOT/stat plus the process start time from
# $PROCFS_ROOT/<pid>/stat, under the same procfs root every other procfs
# read in this file uses. Where procfs is absent (macOS), falls back to
# the start time ps reports.
# Input: process id integer.
# Output: epoch seconds or undef when the time cannot be established.
sub _process_creation_epoch_posix {
    my ( $self, $pid ) = @_;
    local $?;
    return if !defined $pid || $pid !~ /^\d+$/;
    my $stat = $self->_read_proc_file("$PROCFS_ROOT/$pid/stat");
    if ( defined $stat && $stat =~ /^.*\)\s+(.*)$/s ) {
        # Fields after the parenthesised comm: state is field 3 overall, so
        # starttime (field 22) sits at index 19 of the remainder.
        my @fields = split /\s+/, $1;
        my $start_ticks = $fields[19];
        my $boot = $self->_read_proc_file("$PROCFS_ROOT/stat");
        my $btime = defined $boot && $boot =~ /^btime (\d+)/m ? $1 : undef;
        if ( defined $start_ticks && $start_ticks =~ /^\d+$/ && defined $btime ) {
            my $hz = eval { POSIX::sysconf( POSIX::_SC_CLK_TCK() ) };
            $hz = 100 if !$hz || $hz !~ /^\d+$/;
            return $btime + $start_ticks / $hz;
        }
    }
    my ( $lstart, undef, $exit_code ) = capture {
        system 'ps', '-o', 'lstart=', '-p', $pid;
        return $? >> 8;
    };
    return if defined $exit_code && $exit_code != 0;
    return if !defined $lstart;
    $lstart =~ s/\s+/ /g;
    $lstart =~ s/^\s+|\s+$//g;
    return if $lstart eq '';
    my $piece = eval {
        require Time::Piece;
        Time::Piece->strptime( $lstart, '%a %b %d %H:%M:%S %Y' );
    };
    return if !$piece;
    return $piece->epoch;
}

# _state_recorded_at($name)
# Returns the moment the loop's persisted state was last written, as epoch
# seconds: the recorded-at bound the bystander gate checks worker creation
# times against.
# Input: collector name string.
# Output: epoch seconds or undef when no state file exists.
sub _state_recorded_at {
    my ( $self, $name ) = @_;
    my $file = $self->_statefile($name);
    my @stat = stat $file;
    return @stat ? $stat[9] : undef;
}

# _log_worker_sweep_skip($pid, $identity)
# Records one bystander-gate skip in the collector log, so a worker pid the
# sweep refused to kill stays visible instead of vanishing silently.
# Input: skipped pid integer and the identity hash reference.
# Output: true value.
sub _log_worker_sweep_skip {
    my ( $self, $pid, $identity ) = @_;
    my $name = $identity->{name};
    return 1 if !defined $name || $name eq '' || !$self->{collectors};
    eval {
        $self->{collectors}->append_log_entry(
            $name,
            happened_at => _now_iso8601( tz => "local" ),
            source      => 'loop worker sweep',
            error       => "Skipped recorded worker pid $pid: process identity not verified as a worker of loop pid $identity->{loop_pid}",
        );
    };
    return 1;
}

# _active_worker_pids($active_workers)
# Normalizes one active-worker tracking hash into a stable numeric pid list for
# persisted loop state and lifecycle diagnostics.
# Input: hash reference keyed by worker pid.
# Output: sorted list of numeric worker pids.
sub _active_worker_pids {
    my ( $self, $active_workers ) = @_;
    $active_workers ||= {};
    my @pids;
    for my $pid ( keys %{$active_workers} ) {
        next if $pid !~ /^\d+$/;
        next if $pid <= 0;
        push @pids, $pid;
    }
    return sort { $a <=> $b } @pids;
}

# _settle_single_tick_workers($active_workers)
# Gives single-tick test loops a bounded chance to observe immediate worker
# completion before returning control to the caller.
# Input: hash reference keyed by active worker pid.
# Output: true value after the bounded settle window.
sub _settle_single_tick_workers {
    my ( $self, $active_workers ) = @_;
    $active_workers ||= {};
    for ( 1 .. 50 ) {
        last if !keys %{$active_workers};
        $self->_reap_finished_loop_workers($active_workers);
        last if !keys %{$active_workers};
        sleep 0.01;
    }
    return 1;
}

# _sleep_until_next_tick(%args)
# Sleeps until the next collector loop tick while periodically reaping any
# finished worker children so zombies do not sit around for an entire interval
# when a CHLD wakeup is missed. When the starter opted in to a lifetime
# owner, the same slices also poll that owner, so a loop with an hour-long
# interval still notices its owner dying within seconds.
# Input: interval seconds and active_workers hash reference, plus the
# optional collector name and lifetime-owner state hash reference.
# Output: true value after the bounded sleep window completes.
sub _sleep_until_next_tick {
    my ( $self, %args ) = @_;
    my $remaining = defined $args{interval} ? $args{interval} : 0;
    $remaining = 0 if $remaining < 0;
    my $active_workers = $args{active_workers} || {};
    my $owner = $args{lifetime_owner};
    $owner = undef if ref($owner) ne 'HASH' || !defined $owner->{pid};
    my $slice = $remaining > 0.1 ? 0.1 : $remaining;
    while ( $remaining > 0 ) {
        $slice = $remaining if $remaining < $slice;
        sleep $slice;
        $remaining -= $slice;
        $self->_reap_finished_loop_workers($active_workers);
        next if !$owner;
        $owner->{slept} += $slice;
        next if $owner->{slept} < $self->_lifetime_owner_poll_seconds;
        $owner->{slept} = 0;
        $self->_check_loop_lifetime_owner( $args{name}, $owner, $active_workers );
    }
    return 1;
}

# _check_loop_lifetime_owner($name, $owner, $active_workers)
# Ends this collector loop once the opted-in lifetime owner is confirmed
# dead: records why in the collector log, then shuts down through the
# same path a stop signal takes, which ends the loop's workers, writes
# the final state and removes the loop's pid and state files. A loop
# started with no supervisor has nothing else that would ever end it
# when its starter is killed without running a stop. The log entry is
# not allowed to keep the loop alive when it fails.
# Input: collector name string, the owner-state hash reference the loop
# keeps across polls (pid, dead_polls), and the active worker hash
# reference.
# Output: never returns once the owner has been confirmed dead;
# otherwise undef.
sub _check_loop_lifetime_owner {
    my ( $self, $name, $owner, $active_workers ) = @_;
    return if !$self->_lifetime_owner_is_gone($owner);
    eval {
        $self->{collectors}->append_log_entry(
            $name,
            happened_at => _now_iso8601( tz => "local" ),
            source      => 'loop stopped: lifetime owner gone',
            error       => "lifetime owner pid $owner->{pid} is gone; loop pid $$ is stopping",
        );
        1;
    };
    $self->_shutdown_loop( $name, 'lifetime-owner-gone', $active_workers );
}

# stop_loop($name)
# Stops a managed collector loop by collector name.
# Input: collector name string.
# Output: stopped pid integer or undef when missing.
sub stop_loop {
    my ( $self, $name ) = @_;
    my $pidfile = $self->_pidfile($name);

    # A missing pidfile does not mean nothing is running. Returning here - which
    # this did - is how a stop reported success while supervisor loops kept
    # firing every interval, and it is the same wrong assumption start_loop made.
    my $pid;
    if ( -f $pidfile ) {
        $pid = slurp_file($pidfile);
        chomp $pid;
    }
    else {
        $pid = $self->_find_running_loop($name);
        if ( !defined $pid ) {
            # The process-table scan is procfs-only: on Windows opendir
            # '/proc' fails, so it always returns undef and a loop whose
            # pidfile is gone could never be stopped there - it survived
            # stop_loop, held its log open, and (through the inherited
            # handles GoRoutine spawn passes) held prove's stdout pipe
            # open until the failsafe taskkilled the tree. Two live
            # survivors on win-ts proved it: stop-finds-probe-7896 (pid
            # 1396) and stop-finds-probe-10528 (pid 9276), both left by
            # direct runs of t/153 whose stop_loop returned without
            # signalling. Fall back to the launcher-written state, the
            # same channel _adopt_existing_loop_if_running already
            # trusts, validated the same way. The eval keeps a torn
            # state file from turning a "nothing found" into a die,
            # which is stop_loop's contract for an absent collector.
            my $state = eval { $self->loop_state($name) };
            my $state_pid = ref($state) eq 'HASH' ? $state->{pid} : undef;
            $pid = $state_pid
              if defined $state_pid
              && "$state_pid" =~ /\A[1-9][0-9]*\z/
              && $self->_state_confirms_managed_loop( $name, $state_pid );
        }
        return if !defined $pid;
    }
    my @state_worker_pids = $self->_state_active_worker_pids($name);
    my $already_reaped = $pid ? $self->_reap_child_process($pid) : 0;
    my $same_namespace = $pid ? $self->_same_pid_namespace($pid) : 0;
    if (
        $pid
        && !$already_reaped
        && $same_namespace
        && ( $self->_is_managed_loop( $pid, $name ) || $self->_state_confirms_managed_loop( $name, $pid ) )
      )
    {
        # Kill the loop FIRST so it stops spawning new workers and its own
        # SIGTERM handler can terminate its accurate in-memory worker set. Scale
        # the grace to the recorded worker count so the loop is not KILL-9'd
        # mid-cleanup (its handler may spend up to ~2s per stubborn worker).
        if ( is_windows() ) {
            # Perl kill TERM never reaches a CreateProcess child (it has no
            # console to deliver the event to); terminate through the native
            # process API instead, which maps TERM onto native termination.
            require Developer::Dashboard::GoRoutine;
            Developer::Dashboard::GoRoutine::terminate_process( $pid, 'TERM' );
        }
        else {
            kill 15, $pid;
        }
        my $grace = 20 + 20 * scalar(@state_worker_pids);
        for ( 1 .. $grace ) {
            last if !$self->_pid_is_running($pid);
            sleep 0.1;
        }
        # On Windows the loop's SIGTERM handler can never run (Perl kill TERM
        # terminates the process without delivering the signal), so the record
        # that distinguishes 'told to stop' from 'crashed' would never be
        # written. The stopper records it here, in the same words the handler
        # uses on Unix, so the collector log keeps the same meaning.
        if ( is_windows() ) {
            eval {
                $self->{collectors}->append_log_entry(
                    $name,
                    happened_at => _now_iso8601( tz => "local" ),
                    source      => 'loop stopped by signal',
                    error       => "SIGTERM received by pid $pid",
                );
            };
        }
        kill 9, -$pid if !is_windows();
        if ( is_windows() ) {
            if ( $self->_pid_is_running($pid) ) {
                require Developer::Dashboard::GoRoutine;
                Developer::Dashboard::GoRoutine::terminate_process( $pid, 'KILL' );
            }
        }
        elsif ( $self->_pid_is_running($pid) ) {
            kill 9, $pid;
        }
        for ( 1 .. 20 ) {
            last if !$self->_pid_is_running($pid);
            sleep 0.1;
        }
        # Backstop after the loop is gone: sweep any worker the loop did not
        # reap (the KILL escalation path skips its handler). Fix A keeps the
        # persisted set complete, and the sweep kills each worker's process
        # group so command subtrees are reaped too.
        $self->_terminate_loop_workers(
            { map { $_ => 1 } $self->_state_active_worker_pids($name) },
            { name => $name, loop_pid => $pid, recorded_at => $self->_state_recorded_at($name) },
        );
        $self->_reap_child_process($pid);
        die "Collector '$name' did not stop after TERM and KILL\n" if $self->_pid_is_running($pid);
    }
    else {
        # The loop is not signalable here (already dead/crashed, foreign
        # namespace, or unrecognized): still sweep any workers recorded in state
        # so a crashed loop does not leave orphaned worker subtrees behind.
        $self->_terminate_loop_workers(
            { map { $_ => 1 } @state_worker_pids },
            { name => $name, loop_pid => $pid, recorded_at => $self->_state_recorded_at($name) },
        ) if @state_worker_pids;
    }
    $self->{collectors}->mark_stopped($name);
    if ( $pid && !$same_namespace ) {
        $self->_cleanup_loop_files($name);
        return $pid;
    }
    $self->_cleanup_loop_files($name);
    return $pid;
}

# running_loops()
# Lists managed collector loops that are still running.
# Input: none.
# Output: sorted list of loop hash references.
sub running_loops {
    my ($self) = @_;
    my $root = $self->{paths}->collectors_root;
    opendir my $dh, $root or return;

    my @running;
    while ( my $entry = readdir $dh ) {
        next if $entry eq '.' || $entry eq '..';
        next if $entry !~ /^(.*)\.pid$/;
        my $name = $1;
        my $pid  = eval { slurp_file( File::Spec->catfile( $root, $entry ) ) };
        next if !$pid;
        chomp $pid;
        if ( $pid && $self->_reap_child_process($pid) ) {
            $self->_cleanup_loop_files($name);
            next;
        }
        my $same_namespace = $pid ? $self->_same_pid_namespace($pid) : 0;
        if ( $pid && $same_namespace && ( $self->_is_managed_loop( $pid, $name ) || $self->_state_confirms_managed_loop( $name, $pid ) ) ) {
            push @running, { name => $name, pid => $pid, state => scalar $self->loop_state($name) };
            next;
        }
        next if $pid && !$same_namespace;
        $self->_cleanup_loop_files($name);
    }
    closedir $dh;

    my @sorted = @running;
    @sorted = sort _sort_loop_names @sorted;
    return @sorted;
}

# _state_active_worker_pids($name)
# Reads the persisted loop metadata for one collector and extracts any active
# worker pid list recorded by the loop process itself.
# Input: collector name string.
# Output: sorted list of numeric active worker pids.
sub _state_active_worker_pids {
    my ( $self, $name ) = @_;
    return () if !defined $name || $name eq '';
    my $state = eval { $self->loop_state($name) };
    return () if ref($state) ne 'HASH';
    my $active = $state->{active_worker_pids};
    return () if ref($active) ne 'ARRAY';
    my %seen;
    return sort { $a <=> $b } grep { defined && /^\d+$/ && $_ > 0 && !$seen{$_}++ } @{$active};
}

# _sort_loop_names()
# Sort callback for managed loop metadata rows by collector name.
# Input: package globals $a and $b containing loop hash references.
# Output: string comparison integer suitable for Perl sort.
sub _sort_loop_names {
    return $a->{name} cmp $b->{name};
}

# loop_state($name)
# Loads persisted loop state metadata for a collector.
# Input: collector name string.
# Output: state hash reference or undef.
sub loop_state {
    my ( $self, $name ) = @_;
    my $file = $self->_statefile($name);
    return if !-f $file;
    my $last_error = '';
    for ( 1 .. 3 ) {
        open my $fh, '<', $file or die "Unable to read $file: $!";
        local $/;
        my $payload = scalar <$fh>;
        close $fh;
        if ( $payload ne '' ) {
            my $decoded = eval { json_decode($payload) };
            return $decoded if $decoded;
            $last_error = $@ || 'Unable to decode loop state JSON';
        }
        else {
            $last_error = "Loop state file $file was empty";
        }
        sleep 0.01 if $_ < 3;
    }
    die $last_error;
}

# _pidfile($name)
# Returns the pidfile path for a collector loop.
# Input: collector name string.
# Output: file path string.
sub _pidfile {
    my ( $self, $name ) = @_;
    return File::Spec->catfile( $self->{paths}->collectors_root, "$name.pid" );
}

# _statefile($name)
# Returns the loop state file path for a collector loop.
# Input: collector name string.
# Output: file path string.
sub _statefile {
    my ( $self, $name ) = @_;
    return File::Spec->catfile( $self->{paths}->collector_dir($name), 'loop.json' );
}

# _runtime_state_key()
# Returns this runner's runtime identity key (the 32-hex state-root key).
# Input: none.
# Output: 32-hex-character string.
sub _runtime_state_key {
    my ($self) = @_;
    return $self->{paths}->state_root_key;
}

# _loop_runtime_matches($pid, $name)
# Checks whether a process belongs to this runner's runtime, through any
# of three channels. The initial-environ marker is the channel where the
# title cannot be observed, and the --runtime command-line token is the
# channel where the environ cannot be read (Windows CIM, and qemu
# user-mode emulation, where the spawn argv is still visible). Neither
# survives on Linux for a RUNNING loop: the loop's $0 assignment
# overwrites its own /proc environ with spaces and its cmdline with the
# title, so both are unreadable there once the loop has started (verified
# with a local fork probe, and by solo #247's diag, which showed a
# one-entry environ of spaces). The third channel covers exactly that:
# the loop's own persisted state still names it, so our loop.json (pid,
# name, title, status) confirms a pid is our loop even when neither
# process-table channel can. A loop with none of the three - started by
# hand, or by an older version - never matches: adoption fails closed,
# so a foreign runtime's loop is never adopted in place of a fresh one.
# Input: process id integer and collector name string.
# Output: boolean match flag.
sub _loop_runtime_matches {
    my ( $self, $pid, $name ) = @_;
    return 0 if !$pid || !kill 0, $pid;
    my $key = $self->_runtime_state_key;
    my $marker = $self->_read_process_env_marker( $pid, 'DEVELOPER_DASHBOARD_LOOP_RUNTIME' );
    return 1 if defined $marker && $marker eq $key;
    my $title = $self->_read_process_title($pid);
    return 1 if defined $title && $title =~ /--runtime\s+\Q$key\E\b/;
    return 1 if $self->_state_confirms_managed_loop( $name, $pid );
    return 0;
}

# _process_title($name)
# Builds the managed process title string for a collector loop.
# Input: collector name string.
# Output: process title string.
sub _process_title {
    my ( $self, $name ) = @_;
    return "d2 collector: $name";
}

# _is_managed_loop($pid, $name)
# Checks whether a pid belongs to a managed collector loop.
# Input: process id integer and collector name string.
# Output: boolean managed flag.
sub _is_managed_loop {
    my ( $self, $pid, $name ) = @_;
    return 0 if !$pid || !kill 0, $pid;
    return 0 if !$self->_same_pid_namespace($pid);
    my $marker = $self->_read_process_env_marker( $pid, 'DEVELOPER_DASHBOARD_LOOP_NAME' );
    return 1 if defined $marker && $marker eq $name;
    my $title = $self->_read_process_title($pid);
    return 1 if defined $title && $title ne '' && $title eq $self->_process_title($name);
    # A non-matching title NO LONGER ends the check. On Windows /proc and ps
    # are both unavailable, so a loop's title is never observable - and under
    # qemu user-mode emulation the title IS observable but wrong, because the
    # guest's $0 write never reaches the host's /proc and the cmdline still
    # shows the emulator-prefixed spawn argv. Both are the same situation:
    # the title cannot confirm the loop, so fall through to the persisted
    # loop state, which requires pid+name+process_name to match and still
    # answers 0 for a foreign pid.
    return 1 if $self->_state_confirms_managed_loop( $name, $pid );
    # Windows-only fallback: the env marker and the process title are both
    # unobservable there (no /proc, no ps), and loop.json lands slowly
    # through the atomic replace, so a live loop can have a pidfile but no
    # confirming state yet - or a torn read mid-replace. A live pid that
    # matches the pidfile we wrote for this name is a loop we started;
    # refusing to recognise it makes running_loops delete the pidfile and
    # the state, orphaning the live loop permanently (no /proc scan on
    # Windows can ever recover it), and stop_loop then never signals it.
    # The pid-reuse risk (a stale pidfile pid reassigned to a foreign
    # process) is negligible next to that certain orphaning, and the stop
    # fallback already targets from the pidfile alone.
    #
    # A title or marker that POSITIVELY disagrees vetoes this fallback
    # (t/07 645): a live foreign process whose command line says something
    # else is not our loop, even when a pidfile names its pid - without
    # the veto, stop_loop('foreign') signalled the test process itself.
    # Only an unavailable title/marker (undef or empty - the process
    # table has no entry for the pid), a title showing our own
    # loop-helper argv (collector-loop-foreground --name <name> --runtime
    # <key>, the shape a real Windows loop child's CIM command line
    # always has, since $0 never rewrites it), or a title carrying our
    # own loop title as a token (a manual child spawned with $0 set to
    # 'd2 collector: <name>', t/07 635, whose -e code carries the title
    # inside the launch command line) leaves the fallback in place for
    # the slow / torn loop.json replace it was added for. The shape
    # alone is not enough: a loop from another runtime has the same
    # helper shape with a different --runtime token, and confirming it
    # here would let stop_loop signal another runtime's loop.
    if ( $^O eq 'MSWin32' ) {
        my $runtime_key = $self->_runtime_state_key;
        # The loop title is hoisted out of the match: a method call inside
        # a regex never runs (Perl interpolates only the $self variable,
        # stringified, and treats ->_process_title(...) as literal text),
        # so matching against it inline can never agree with any title.
        my $loop_title = $self->_process_title($name);
        my $title_disagrees = defined $title && $title ne ''
          && !( $title =~ /\bcollector-loop-foreground\b/
            && $title =~ /--name\s+\Q$name\E(?:\s|\z)/
            && $title =~ /--runtime\s+\Q$runtime_key\E\b/ )
          && !( $title =~ /\b\Q$loop_title\E\b/ );
        my $marker_disagrees = defined $marker && $marker ne $name;
        if ( !$title_disagrees && !$marker_disagrees ) {
            my $recorded = eval { slurp_file( $self->_pidfile($name) ) };
            if ( !$@ && defined $recorded ) {
                chomp $recorded;
                return 1 if $recorded =~ /^\d+$/ && $recorded == $pid;
            }
        }
    }
    return 0;
}

# _find_running_loop($name)
# Finds a supervisor loop already running for one collector by asking the
# process table, for use when no pidfile records it.
# Input: collector name string.
# Output: process id of a live managed loop, or undef when none is running.
#
# This exists because the pidfile is a record and not the authority. A record can
# be lost while the thing it describes keeps running, and when that happened here
# every subsequent start launched another supervisor process: 27 were alive at once for a
# singleton collector, each firing every 900 seconds, while stop knew about one
# and status reported none.
#
# /proc is read directly rather than shelling out to ps, because a process search
# spawned from here would match itself - a trap this project has already been
# caught by twice, once killing its own command and once reading a finished job
# as still running for four hours.
sub _find_running_loop {
    my ( $self, $name ) = @_;
    return if !defined $name || $name eq '';

    opendir my $dh, $PROCFS_ROOT or return;
    my @candidates = sort { $a <=> $b } grep { /\A[0-9]+\z/ } readdir $dh;
    closedir $dh;

    # Identity by TITLE, not by the environment marker. _is_managed_loop accepts
    # either, which is right when confirming a pid you already have - but the
    # marker is set into %ENV and every spawned child process INHERITS it, so a collector's
    # own worker is indistinguishable from its supervisor by that test. Searching
    # on it found two "supervisors" four pids apart: the loop and the command it
    # had just spawned. A supervisor sets its own title; a worker does not carry
    # its parent's.
    #
    # That inheritance hazard is gone now: the loop carries the marker in its
    # INITIAL environ (see _start_windows_loop_process) and _run_loop_child
    # deletes it from %ENV before spawning any worker, so no worker ever
    # carries it. The marker is therefore a safe second identity below, and
    # it is the one that works where the title cannot be observed at all -
    # under qemu user-mode emulation the guest's $0 write never reaches the
    # host's /proc, so the title check can never match there. A third
    # identity covers a loop started without the marker (by hand, or by an
    # older version): its helper command shape, collector-loop-foreground
    # --name <name>, is still visible in the spawn argv under qemu, and a
    # worker's command (collector-worker-foreground) never matches it.
    my $title = $self->_process_title($name);
    for my $pid (@candidates) {
        next if $pid == $$;

        # DD-1054: skip a candidate whose /proc/$pid/cmdline is READABLE but
        # EMPTY before ever calling _read_process_title - that is the ordinary,
        # permanent shape of a kernel thread (kworker, ksoftirqd, ...), never a
        # race, and _read_process_title falls back to spawning a `ps` SUBPROCESS
        # per pid when cmdline is empty. On a host with hundreds of kernel
        # threads that made every collector start/check scan cost one subprocess
        # spawn per thread - reproduced live: 943 empty-cmdline /proc entries on
        # one host made `d2 serve --foreground` hang 90+ seconds with zero
        # output whenever any skill declared a collector. An empty cmdline can
        # never equal $title (a non-empty string), so skipping it here costs
        # nothing correct and removes the pathological cost entirely. Only a
        # genuinely UNREADABLE cmdline (undef - the process vanished between
        # readdir and this read) still falls through to the ps fallback below,
        # which is the race _read_process_title's own fallback exists for.
        my $cmdline = $self->_read_proc_file("$PROCFS_ROOT/$pid/cmdline");
        next if defined $cmdline && $cmdline eq '';

        my $running = $self->_read_process_title($pid);
        next if !defined $running || $running eq '';
        # A process carrying this collector's exact title while living in a
        # DIFFERENT pid namespace cannot be constructed from a test without a
        # container runtime.
        #
        # Every branch below is also scoped to this runtime
        # (_loop_runtime_matches): the process table is global, and a loop
        # from a dead run carries the same title, the same helper shape and
        # the same name marker as one from this run. Without the scope, a
        # fresh runtime adopted the dead run's loop and rewrote its pidfile
        # and state into the fresh root, so the orphan was never replaced
        # and never died across runs. A loop with no runtime identity at
        # all never matches: adoption fails closed. The scope's state
        # channel is what makes this work on Linux, where the loop's $0
        # assignment has already overwritten its own /proc environ with
        # spaces and its cmdline with the title, so neither the marker nor
        # the token is readable for a running loop there.
        return $pid if $running eq $title && $self->_same_pid_namespace($pid) && $self->_loop_runtime_matches( $pid, $name );
        # The loop's helper command shape, visible in the spawn argv even
        # where the $0 title is not (qemu user-mode emulation).
        return $pid
          if $running =~ /collector-loop-foreground\s+--name\s+\Q$name\E(?:\s|\z)/
          && $self->_same_pid_namespace($pid)
          && $self->_loop_runtime_matches( $pid, $name );
        # The pre-exec identity marker, safe here because the loop deletes
        # it from %ENV before spawning workers, so no worker carries it.
        my $marker = $self->_read_process_env_marker( $pid, 'DEVELOPER_DASHBOARD_LOOP_NAME' );
        return $pid if defined $marker && $marker eq $name && $self->_same_pid_namespace($pid) && $self->_loop_runtime_matches( $pid, $name );
    }
    return;
}

# _state_confirms_managed_loop($name, $pid)
# Confirms a managed collector loop from persisted loop-state metadata when the
# process marker or title is not observable yet.
# Input: collector name string and process id integer.
# Output: boolean managed flag.
sub _state_confirms_managed_loop {
    my ( $self, $name, $pid ) = @_;
    return 0 if !defined $name || $name eq '';
    return 0 if !$pid || !kill 0, $pid;
    my $state = eval { $self->loop_state($name) };
    return 0 if !$state || ref($state) ne 'HASH';
    return 0 if ( $state->{pid} || 0 ) != $pid;
    return 0 if ( $state->{name} || '' ) ne $name;
    return 0 if ( $state->{process_name} || '' ) ne $self->_process_title($name);
    # The recorded pid+name+process-title identity is strong evidence we own
    # this loop even when /proc and ps are unavailable (Windows), so recognize
    # any live recorded loop except one that has already marked itself stopped.
    return 0 if ( $state->{status} || '' ) eq 'stopped';
    return 1;
}


# _read_process_title($pid)
# Reads the command line title for a process.
# Input: process id integer.
# Output: process title string or undef.
sub _read_process_title {
    my ( $self, $pid ) = @_;
    # A QUERY MUST NOT DECIDE ITS CALLER'S EXIT STATUS (DD-585). The ps fallback
    # below runs whenever /proc is unreadable for this pid, which is the ordinary
    # case for a process that vanished between readdir and the read. ps then exits
    # 1 and leaves $? at 256 - and Perl's exit status is whatever $? holds at exit.
    # A caller doing this inside an END block therefore inherits a false failure:
    # t/153 walked /proc in its END, one vanished pid poisoned $?, and Test::Builder
    # (whose END runs after, since END blocks are last-in-first-out) turned it into
    # "exited with 256" and failed the file at 255 with all 15 subtests passing.
    # CI run 32011417394 died exactly that way. Containing $? here fixes it for
    # every caller rather than for the one test that noticed.
    local $?;
    return if !defined $pid;
    my $proc = "/proc/$pid/cmdline";
    my $cmdline = $self->_read_proc_file($proc);
    if ( defined $cmdline && $cmdline ne '' ) {
        $cmdline =~ s/\0/ /g;
        $cmdline =~ s/\s+$//;
        return $cmdline;
    }

    if ( is_windows() ) {
        # ps does not exist on Windows, so read the command line from
        # the Windows process table via CIM, the same source
        # RuntimeManager::_ps_processes uses: a $0 assignment never
        # rewrites the Windows launch command line, but a child spawned
        # with the assignment in its arguments still carries it there.
        # The command line is the FULL launch command, not just the
        # title: the title rides inside it as a quoted argument, so a
        # token at its end is followed by a closing quote. Token
        # matches must therefore accept any non-word terminator (a word
        # boundary), not just whitespace or end of string.
        # The Where-Object filter keeps this to the one
        # pid instead of scanning the whole table, and the command line
        # is flattened to one line first, mirroring _ps_processes, so a
        # child spawned with a multi-line -e script cannot split the
        # output. A pid the table no longer lists is simply unknown.
        # Callers already treat undef as unknown; spawning cmd.exe for
        # a ps that can never exist would only waste a process and
        # surface its "not recognized" text through the capture.
        return if !defined $pid || $pid !~ /^\d+$/;
        my $powershell = _powershell_command;
        return if !length $powershell;
        # The pid is interpolated with %d, never as a bare string: the
        # q{} literal below holds balanced braces throughout, so a
        # concatenation inside it would silently become part of the
        # script text instead of Perl code.
        my $script = sprintf(
            q{$ErrorActionPreference = 'Stop'; Get-CimInstance Win32_Process | Where-Object { $_.ProcessId -eq %d } | ForEach-Object { $cmd = $_.CommandLine; if ($null -eq $cmd) { $cmd = '' }; $cmd = $cmd -replace '\s+', ' '; [Console]::Out.WriteLine($cmd) }},
            $pid,
        );
        my ( $title, undef, $exit_code ) = capture {
            system( $powershell, '-NoLogo', '-NoProfile', '-Command', $script );
            return $? >> 8;
        };
        return if defined $exit_code && $exit_code != 0;
        return if !defined $title;
        $title =~ s/\s+$//;
        return if $title eq '';
        return $title;
    }

    my ( $title, undef, $exit_code ) = capture {
        system 'ps', '-o', 'args=', '-p', $pid;
        return $? >> 8;
    };
    return if defined $exit_code && $exit_code != 0;
    $title =~ s/\s+$// if defined $title;
    return $title;
}

# _read_process_state($pid)
# Reads one process state code so lifecycle checks can distinguish live
# processes from unreapable zombie entries.
# Input: process id integer.
# Output: one-letter process state string or undef.
sub _read_process_state {
    my ( $self, $pid ) = @_;
    # A QUERY MUST NOT DECIDE ITS CALLER'S EXIT STATUS (DD-585). The ps fallback
    # below runs whenever /proc is unreadable for this pid, which is the ordinary
    # case for a process that vanished between readdir and the read. ps then exits
    # 1 and leaves $? at 256 - and Perl's exit status is whatever $? holds at exit.
    # A caller doing this inside an END block therefore inherits a false failure:
    # t/153 walked /proc in its END, one vanished pid poisoned $?, and Test::Builder
    # (whose END runs after, since END blocks are last-in-first-out) turned it into
    # "exited with 256" and failed the file at 255 with all 15 subtests passing.
    # CI run 32011417394 died exactly that way. Containing $? here fixes it for
    # every caller rather than for the one test that noticed.
    local $?;
    my $proc = "/proc/$pid/stat";
    my $stat = $self->_read_proc_file($proc);
    if ( defined $stat && $stat ne '' && $stat =~ /^\d+\s+\(.*\)\s+(\S)/s ) {
        return $1;
    }

    if ( is_windows() ) {
        # As _read_process_title above: ps does not exist on Windows, so
        # a state that procfs did not supply is simply unavailable and
        # the callers treat undef as unknown.
        return;
    }

    my ( $state, undef, $exit_code ) = capture {
        system 'ps', '-o', 'stat=', '-p', $pid;
        return $? >> 8;
    };
    return if defined $exit_code && $exit_code != 0;
    $state =~ s/^\s+|\s+$//g if defined $state;
    return if !defined $state || $state eq '';
    return substr( $state, 0, 1 );
}

# _read_proc_file($file)
# Reads a procfs file when it is available.
# Input: file path string.
# Output: file content string or undef.
sub _read_proc_file {
    my ( $self, $file ) = @_;
    return if !-r $file;
    open my $fh, '<', $file or return;
    local $/;
    return scalar <$fh>;
}



# _pending_loop_state_file($file)
# Builds the per-writer staging path _write_loop_state writes to before the
# atomic rename into $file. Its own sub (matching the pattern in
# Auth.pm/Collector.pm/SessionStore.pm/Zipper.pm) exists so a coverage test
# can exercise the real path-generation logic directly. DD-850: pid+wall-
# clock-second alone is NOT collision-safe (see DD-848) - the per-process
# monotonic counter below guarantees no two calls from one process ever
# collide, whatever the timing; cross-process collision remains prevented
# by pid uniqueness among live processes.
# Input: final destination file path string.
# Output: staging file path string.
my $_loop_state_seq = 0;

sub _pending_loop_state_file {
    my ( $self, $file ) = @_;
    return sprintf '%s.%s.%s.%s.pending', $file, $$, time, ++$_loop_state_seq;
}

# _write_loop_state($name, $data)
# Atomically writes loop lifecycle metadata for a collector.
# Input: collector name string and partial state hash reference.
# The data may carry one directive key, _started_at_fallback, which
# is consumed here and never written: a caller whose data started_at
# was read from the recorded state passes its own seed under that
# key, and when the state on disk at this write has no started_at
# of its own (the file was lost or torn since the caller's read),
# the written state takes the fallback instead of the recorded value
# carried across the loss. While the record stands, the fallback
# never fires.
# Output: merged state hash reference.
sub _write_loop_state {
    my ( $self, $name, $data ) = @_;
    my $file = $self->_statefile($name);
    my $existing = eval { $self->loop_state($name) } || {};
    my %data = %{ $data || {} };
    my $started_at_fallback = delete $data{_started_at_fallback};
    my %state = (
        %$existing,
        %data,
        name => $name,
    );
    if (   defined $started_at_fallback
        && !defined $existing->{started_at}
        && defined $state{started_at} )
    {
        $state{started_at} = $started_at_fallback;
    }
    my $tmp = $self->_pending_loop_state_file($file);
    open my $fh, '>', $tmp or die "Unable to write $tmp: $!";
    print {$fh} json_encode( \%state );
    # CORE::close, not the plain close: this file imports POSIX::close, which
    # shadows the built-in with the raw close(2) - it closes the descriptor
    # WITHOUT flushing the stdio buffer, so the state JSON stayed buffered and
    # the staging file on disk was empty (and held open) when _replace_state_file
    # read it, leaving loop.json empty and killing t/07 test 577.
    CORE::close $fh;
    if ( is_windows() ) {
        sleep 0.05;
    }
    else {
        $self->{paths}->secure_file_permissions($tmp);
    }
    $self->_replace_state_file( $tmp, $file );
    $self->{paths}->secure_file_permissions($file);
    return \%state;
}




# _replace_path_via_powershell($source, $target)
# Uses the native Windows Move-Item path as a last-resort file replacement
# fallback when Perl's in-process rename fails inside a collector child-process
# flow.
# Input: source file path and destination file path.
# Output: boolean success flag and optional failure text string.
sub _replace_path_via_powershell {
    my ( $self, $source, $target ) = @_;

    # DD-597: system() below mutates the caller's global $? as a side effect;
    # without this guard that stays set in the caller's process after this
    # sub returns.
    local $?;
    return ( 0, '' ) if !is_windows();
    my $powershell = _powershell_command;
    return ( 0, 'Unable to resolve a PowerShell executable for Windows state-file replacement' )
      if !defined $powershell || $powershell eq '';
    my @script = (
        q{$ErrorActionPreference = 'Stop'},
        'Move-Item -LiteralPath '
          . _powershell_single_quote($source)
          . ' -Destination '
          . _powershell_single_quote($target)
          . ' -Force',
    );
    my ( $stdout, $stderr, $exit_code ) = capture {
        system $powershell, '-NoLogo', '-NoProfile', '-Command', join '; ', @script;
        return $? >> 8;
    };
    return ( 1, '' ) if $exit_code == 0;
    return ( 0, join '', grep { $_ ne '' } $stderr, $stdout );
}


# _windows_background_loop_command($name)
# Builds the detached helper command used to host one collector loop on
# Windows without entering the pseudo-fork code path.
# Input: collector name string.
# Output: command list suitable for Start-Process.
sub _windows_background_loop_command {
    my ( $self, $name ) = @_;
    my $core = $self->_dashboard_core_helper_path('collector-loop-foreground');
    my $perl = $self->_current_perl_command;
    # The --runtime token is the argv-visible runtime identity: it is the
    # one channel readable on every platform (CIM CommandLine on Windows,
    # host /proc cmdline under qemu), and the finder scopes its helper-shape
    # branch through it. The token is identity for observers, not an input
    # the loop acts on - the helper accepts and ignores it.
    return (
        $perl,
        $self->_perl_library_args,
        $core,
        'collector-loop-foreground',
        '--name',
        $name,
        '--runtime',
        $self->_runtime_state_key,
    );
}

# _windows_background_worker_command($name, $loop_pid)
# Builds the detached helper command used to host one collector worker on
# Windows when the loop schedule allows overlapping runs.
# Input: collector name string and owning loop pid integer.
# Output: command list suitable for Start-Process.
sub _windows_background_worker_command {
    my ( $self, $name, $loop_pid ) = @_;
    my $core = $self->_dashboard_core_helper_path('collector-worker-foreground');
    my $perl = $self->_current_perl_command;
    return (
        $perl,
        $self->_perl_library_args,
        $core,
        'collector-worker-foreground',
        '--name',
        $name,
        '--loop-pid',
        $loop_pid,
    );
}


# _spawn_windows_background_command(@command[, \%options])
# Launches one detached background Windows helper command and returns the
# spawned pid.
# Input: command list, plus an optional trailing options hashref. The only
# option read today is `env`, extra environment variables for the child.
# On Windows the GoRoutine wrapper merges them into the parent environ for
# the duration of the spawn, so the child inherits them in its initial
# environ at creation; on POSIX the native spawn passes the parent environ
# verbatim and never reads the option, so a caller that needs a marker in
# the child's initial environ localizes it into its own %ENV for the spawn
# call instead (see _start_windows_loop_process). A post-exec $ENV
# assignment is never a substitute: the kernel environ block is fixed at
# exec, so it is invisible to /proc readers on every platform.
# Output: spawned pid integer.
sub _spawn_windows_background_command {
    my ( $self, @command ) = @_;
    require Developer::Dashboard::GoRoutine;
    my $stdout_log = $self->{files}->collector_log;
    my $options = {};
    if ( @command && ref( $command[-1] ) eq 'HASH' ) {
        $options = pop @command;
    }
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        \@command,
        {
            stdin  => File::Spec->devnull(),
            stdout => $stdout_log,
            stderr => $stdout_log . '.stderr',
            ( defined $options->{env} ? ( env => $options->{env} ) : () ),
        },
    );
    die "Unable to launch detached collector process\n" if !$pid;
    return $pid;
}



# _cleanup_loop_files($name)
# Removes persisted loop pid and state files for a collector.
# Input: collector name string.
# Output: true value.
sub _cleanup_loop_files {
    my ( $self, $name ) = @_;
    unlink $self->_pidfile($name) if -f $self->_pidfile($name);
    unlink $self->_statefile($name) if -f $self->_statefile($name);
    return 1;
}







# _detach_process_session()
# Detaches the current collector loop from the parent session when the active
# platform supports POSIX setsid.
# Input: none.
# Output: true value after detaching or after explicitly skipping setsid on
# platforms that do not implement it.
sub _detach_process_session {
    my ($self) = @_;
    return 1 if is_windows();
    setsid();
    return 1;
}

# _scrub_coverage_environment()
# Removes Devel::Cover-specific environment variables from managed collector
# children so daemonized loop processes do not inherit repository test
# instrumentation.
# Input: none.
# Output: none.
sub _scrub_coverage_environment {
    my ($self) = @_;
    return if !$self->_coverage_instrumentation_active;
    delete @ENV{qw(PERL5OPT HARNESS_PERL_SWITCHES)};
    return;
}

# _coverage_instrumentation_active()
# Detects whether the current process environment requests Devel::Cover
# instrumentation.
# Input: none.
# Output: boolean true when PERL5OPT or HARNESS_PERL_SWITCHES mentions
# Devel::Cover.
sub _coverage_instrumentation_active {
    my ($self) = @_;
    my $perl5opt = join ' ', grep { defined && $_ ne '' } @ENV{qw(PERL5OPT HARNESS_PERL_SWITCHES)};
    return $perl5opt =~ /Devel::Cover/ ? 1 : 0;
}

# _schedule_mode($job)
# Resolves the schedule mode of one collector job: an explicit schedule wins,
# otherwise a cron expression, then an interval, and finally manual.
# Input: collector job hash reference.
# Output: schedule mode string (cron, interval, manual, or the explicit value).
sub _schedule_mode {
    my ( $self, $job ) = @_;
    return $job->{schedule} if $job->{schedule};
    return 'cron'           if $job->{cron};
    return 'interval'       if $job->{interval};
    return 'manual';
}

# _job_is_due($job, $name)
# Decides whether the current loop tick should execute the collector job.
# Input: collector job hash reference and collector name string.
# Output: boolean due flag.
sub _job_is_due {
    my ( $self, $job, $name ) = @_;
    my $mode = $self->_schedule_mode($job);
    return 0 if $mode eq 'manual';
    return 1 if $mode eq 'interval';
    return $self->_cron_due( $job->{cron}, $name );
}

# _cron_due($expr, $name)
# Checks cron timing and de-duplicates within a single cron slot.
# Input: cron expression string and collector name string.
# Output: boolean due flag.
sub _cron_due {
    my ( $self, $expr, $name ) = @_;
    # A missing or malformed cron expression must not become an every-second
    # schedule. A fully-wildcard "* * * * *" still reaches the per-minute
    # last_cron_slot de-duplication below.
    my ( $fields, $error ) = _parse_cron_expression($expr);
    return 0 if $error;
    return 0 if !Developer::Dashboard::CronSchedule::cron_fields_match_now($fields);
    my @now = localtime();

    my $state = $self->loop_state($name) || {};
    my $stamp = strftime( '%Y-%m-%dT%H:%M%z', @now );
    return 0 if ( $state->{last_cron_slot} || '' ) eq $stamp;
    $self->_write_loop_state( $name, { last_cron_slot => $stamp } );
    return 1;
}

# The cron parser cluster (_parse_cron_expression through _cron_match)
# was extracted into Developer::Dashboard::CronSchedule - it is pure
# parsing and matching with no instance state, and IndicatorStore
# needs the same matcher for the cron paused indicator. These are
# thin one-line forwarders so every existing caller keeps working
# unchanged; _cron_due above keeps only the firing de-duplication.
sub _parse_cron_expression { return Developer::Dashboard::CronSchedule::parse_cron_expression(@_); }
sub _parse_cron_field      { return Developer::Dashboard::CronSchedule::parse_cron_field(@_); }
sub _cron_value            { return Developer::Dashboard::CronSchedule::cron_value(@_); }
sub _cron_wday_normalize   { return Developer::Dashboard::CronSchedule::cron_wday_normalize(@_); }
sub _cron_match            { return Developer::Dashboard::CronSchedule::cron_match(@_); }

# DD-947: this cluster (run_command through exit_code_from_status) was
# extracted into Developer::Dashboard::CommandRunner - confirmed zero
# instance-state ($self->{...}) dependency before the move. These are
# thin one-line forwarders so every existing caller of $self->_run_command
# etc. keeps working unchanged.
sub _run_command                { my $self = shift; return Developer::Dashboard::CommandRunner::run_command(@_); }
sub _await_windows_command      { my $self = shift; return Developer::Dashboard::CommandRunner::await_windows_command(@_); }
sub _spawn_windows_command      { my $self = shift; return Developer::Dashboard::CommandRunner::spawn_windows_command(@_); }
sub _record_command_pid         { my $self = shift; return Developer::Dashboard::CommandRunner::record_command_pid(@_); }
sub _command_launcher_argv      { my $self = shift; return Developer::Dashboard::CommandRunner::command_launcher_argv(@_); }
sub _command_pid_from_file      { my $self = shift; return Developer::Dashboard::CommandRunner::command_pid_from_file(@_); }
sub _await_command_pid          { my $self = shift; return Developer::Dashboard::CommandRunner::await_command_pid(@_); }
sub _forward_command_signal     { my $self = shift; return Developer::Dashboard::CommandRunner::forward_command_signal(@_); }
sub _terminate_command_process  { my $self = shift; return Developer::Dashboard::CommandRunner::terminate_command_process(@_); }
sub _exit_code_from_status      { return Developer::Dashboard::CommandRunner::exit_code_from_status(@_); }

# _run_code(%args)
# Executes Perl collector code with captured stdout/stderr and timeout handling.
# Input: source code string, cwd path, env hash, and timeout_ms.
# Output: list of stdout, stderr, exit_code, and timed_out flag.
sub _run_code {
    my ( $self, %args ) = @_;
    my $code       = $args{source};
    my $cwd        = $args{cwd};
    my $env        = ref( $args{env} ) eq 'HASH' ? $args{env} : {};
    my $timeout_ms = $args{timeout_ms} || 30_000;

    my $old = current_working_directory();
    chdir $cwd or die "Unable to chdir to $cwd: $!";
    local @ENV{ keys %$env } = values %$env if %$env;
    my $timed_out = 0;
    my ( $stdout, $stderr, $exit_code ) = capture {
        local $SIG{ALRM} = sub { die "__COLLECTOR_TIMEOUT__\n" };
        alarm( int( ( $timeout_ms + 999 ) / 1000 ) );
        my $result = eval $code;
        if ($@) {
            if ( $@ =~ /__COLLECTOR_TIMEOUT__/ ) {
                $timed_out = 1;
                alarm(0);
                return 124;
            }
            my $error = $@;
            print STDERR $error;
            alarm(0);
            return 255;
        }
        alarm(0);
        return ( defined $result && $result =~ /\A-?\d+\z/ ) ? $result : 0;
    };
    alarm(0);
    chdir $old or die "Unable to restore cwd to $old: $!";
    return ( $stdout, $stderr, $exit_code, $timed_out );
}

# _shutdown_loop($name)
# Persists shutdown state and exits a managed collector child.
# Input: collector name string.
# Output: never returns.
sub _shutdown_loop {
    my ( $self, $name, $status, $active_workers ) = @_;
    $self->_terminate_loop_workers(
        $active_workers,
        { name => $name, loop_pid => $$, recorded_at => undef },
    ) if ref($active_workers) eq 'HASH';
    $self->_write_loop_state(
        $name,
        {
            pid          => $$,
            process_name => $self->_process_title($name),
            status       => $status || 'stopped',
            heartbeat_at => _now_iso8601( tz => "local" ),
            stopped_at   => _now_iso8601( tz => "local" ),
        }
    );
    $self->_cleanup_loop_files($name);
    exit 0;
}

# _signal_stop()
# Signal handler entrypoint for managed collector children.
# Input: none.
# Output: never returns when a managed runner is active.
sub _signal_stop {
    my ($signal) = @_;

    # Record WHICH signal stopped the loop. Perl hands the handler the signal
    # name and this threw it away, so a collector that stopped left no trace of
    # why - the state said 'stopped' and the pidfile was gone, which is
    # indistinguishable from an orderly shutdown, a watchdog, and somebody's
    # stray kill. That ambiguity cost hours on DD-532, where a supervisor was
    # being signalled during batch test runs and every investigation started
    # from "it died" rather than "it was told to stop".
    eval {
        $SIGNAL_RUNNER->{collectors}->append_log_entry(
            $SIGNAL_LOOP_NAME,
            happened_at => _now_iso8601( tz => "local" ),
            source      => 'loop stopped by signal',
            error       => 'SIG' . ( $signal // 'unknown' ) . " received by pid $$",
        );
    };

    $SIGNAL_RUNNER->_shutdown_loop( $SIGNAL_LOOP_NAME, 'stopped', $SIGNAL_LOOP_WORKERS );
}

1;

__END__

=head1 NAME

Developer::Dashboard::CollectorRunner - collector execution and loop management

=head1 SYNOPSIS

  my $runner = Developer::Dashboard::CollectorRunner->new(...);
  my $result = $runner->run_once($job);

=head1 DESCRIPTION

This module runs collector jobs on demand and as managed background loops. It
handles scheduling, timeout enforcement, process naming, persisted loop
state, shell-command collectors, Perl-code collectors, and TT-backed
collector indicator icon rendering from stdout JSON. Collector working
directories resolve built-in accessors and configured path aliases, followed
by skill-qualified aliases provided by installed C<lib/Folder.pm> modules.

=head1 CRON SCHEDULING

Managed loops infer cron mode from a non-empty C<cron> property or accept the
explicit C<schedule =E<gt> 'cron'> setting. The expression must contain exactly
five fields: minute, hour, day of month, month, and day of week. The parser
supports numeric values, comma-separated lists, ranges, range steps,
C<*/step>, and case-insensitive month and weekday names. Sunday may be 0 or 7.
When both date fields are restricted, either a day-of-month or day-of-week
match makes the date due. The loop evaluates machine-local time once per
second and persists the last matching minute to prevent duplicate runs.

Missing, empty, malformed, out-of-range, or overlong expressions are rejected
before a loop process is spawned. This keeps a bad configuration from turning
into an every-second job. See the user-facing dashboard documentation for the
C<config/config.json> example and accepted syntax.

=head1 METHODS

=head2 new, run_once, start_loop, stop_loop, running_loops, loop_state

Construct and manage collector execution.

=for comment FULL-POD-DOC START

=head1 PURPOSE

This module manages live collector execution. It turns stored collector jobs into processes, captures their output, updates collector state files, renders TT-backed collector indicator icons from stdout JSON when configured, tracks pid ownership, and exposes the start/stop/restart/run/status lifecycle used by the CLI and web-facing status features.

=head1 WHY IT EXISTS

It exists because collector process control is more than a single C<system()> call. The dashboard needs a single owner for pid validation, output capture, environment preparation, enabled/disabled state, and restart behavior so the prompt and browser status strip can trust the result.

=head1 WHEN TO USE

Use this file when changing collector process spawning, pid validation, restart semantics, background job cleanup, TT-backed indicator icon rendering, the contract between collector execution and persisted collector state, or how the collector's C<cwd> value resolves from path aliases.

=head1 HOW TO USE

Construct it with the path registry and collector store, then call the lifecycle methods for one collector name. Keep process-management behavior and TT-backed collector icon rendering here; the CLI wrappers should only parse arguments and print the returned state.

For C<run_once>, a relative C<cwd> first checks built-in directory accessors,
then configured aliases from merged d2 config, then a qualified skill
C<Folder.pm> method (for example C<collectorpaths.workspace>). If no alias
applies, an existing relative directory remains valid. Config aliases win over
skill methods with the same name; skill aliases are read-only.

A job may declare the variables for its command in an C<environment> block
(the C<config.json> entry shape) instead of prefixing the command string.
C<run_once> merges the block over the older C<env> field into one effective
environment, applies it to that command's run only, and persists both the
merged environment and the block itself, so a reloaded job keeps its
declared pairs. The runner process's own environment is never modified.

=head1 WHAT USES IT

It is used by the C<d2 collector ...> command family, by runtime restart/stop flows that manage collectors together with the web process, and by collector/runtimemanager regression tests.

=head1 EXAMPLES

Example 1:

  perl -Ilib -MDeveloper::Dashboard::CollectorRunner -e 1

Do a direct compile-and-load check against the module from a source checkout.

Example 2:

  prove -lv t/02-indicator-collector.t

Run the focused regression tests that most directly exercise this module's behavior.

Example 3:

  HARNESS_PERL_SWITCHES=-MDevel::Cover prove -lr t

Recheck the module under the repository coverage gate rather than relying on a load-only probe.

Example 4:

  prove -lr t

Put any module-level change back through the entire repository suite before release.


=for comment FULL-POD-DOC END

=cut
