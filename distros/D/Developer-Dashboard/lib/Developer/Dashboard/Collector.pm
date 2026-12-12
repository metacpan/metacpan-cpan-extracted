package Developer::Dashboard::Collector;

use strict;
use warnings;

our $VERSION = '6.57';

use Exporter qw(import);
our @EXPORT_OK = qw(readfile);

use Fcntl qw(:flock);
use File::Spec;
use Time::HiRes qw(time);

use Developer::Dashboard::FileSlurp qw(slurp_file);
use Developer::Dashboard::IsoTimestamp ();
use Developer::Dashboard::JSON qw(json_encode json_decode json_decode_state);
use Developer::Dashboard::PathsRegistryArg qw(require_paths_arg);
use Developer::Dashboard::TimeUtils qw(_now_iso8601);

# readfile($alias)
# Plain-function convenience wrapper around new_from_all_folders()->read_output($alias),
# for callers that want a collector's latest output without holding onto the
# object themselves.
# Input: collector name string.
# Output: list of ( stdout, stderr, last_run, collector object ).
sub readfile {
    my ($alias) = @_;
    my $collector = __PACKAGE__->new_from_all_folders;
    my ( $stdout, $stderr, $last_run ) = @{ $collector->read_output($alias) }{qw(stdout stderr last_run)};
    return ( $stdout, $stderr, $last_run, $collector );
}

# new(%args)
# Constructs the collector storage manager.
# Input: paths object.
# Output: Developer::Dashboard::Collector object.
sub new {
    my ( $class, %args ) = @_;
    my $paths = require_paths_arg(%args);
    return bless { paths => $paths }, $class;
}

# new_from_all_folders()
# Constructs a collector store from the public Folder-derived path inventory.
# Input: none.
# Output: Developer::Dashboard::Collector object.
sub new_from_all_folders {
    my ($class) = @_;
    require Developer::Dashboard::PathRegistry;
    return $class->new(
        paths => Developer::Dashboard::PathRegistry->new_from_all_folders,
    );
}

# collector_paths($name)
# Returns the runtime file layout for a named collector.
# Input: collector name string.
# Output: hash reference of file paths for that collector.
sub collector_paths {
    my ( $self, $name ) = @_;
    my $dir = $self->{paths}->collector_dir($name);
    return {
        dir       => $dir,
        log       => File::Spec->catfile( $dir, 'log' ),
        stdout    => File::Spec->catfile( $dir, 'stdout' ),
        stderr    => File::Spec->catfile( $dir, 'stderr' ),
        combined  => File::Spec->catfile( $dir, 'combined' ),
        last_run  => File::Spec->catfile( $dir, 'last_run' ),
        status    => File::Spec->catfile( $dir, 'status.json' ),
        job       => File::Spec->catfile( $dir, 'job.json' ),
    };
}

# write_job($name, $job)
# Persists the declarative job definition for a collector.
# Input: collector name string and job hash reference.
# Output: written job file path.
sub write_job {
    my ( $self, $name, $job ) = @_;
    my $paths = $self->collector_paths($name);
    return $self->_atomic_write_json( $paths->{job}, $job );
}

# read_job($name)
# Loads a stored collector job definition.
# Input: collector name string.
# Output: job hash reference or undef when missing.
sub read_job {
    my ( $self, $name ) = @_;
    for my $file ( $self->_collector_file_candidates( $name, 'job.json' ) ) {
        next if !-f $file;
        open my $fh, '<:raw', $file or die "Unable to read $file: $!";
        local $/;
        return json_decode_state(<$fh>);
    }
    return;
}

# write_result($name, %result)
# Persists collector stdout, stderr, combined output, and status metadata.
# Input: collector name and result fields such as exit_code/stdout/stderr.
# Output: written status file path.
sub write_result {
    my ( $self, $name, %result ) = @_;
    my $paths = $self->collector_paths($name);
    my $status_callback = delete $result{status_callback};
    die 'Collector status callback must be a code reference'
      if defined $status_callback && ref($status_callback) ne 'CODE';
    # DD-609: last_success/last_success_at/last_failure_at below are derived
    # from $result{exit_code} with truthy ternaries, so an undef (or
    # non-numeric) exit_code is falsy and would be silently recorded as a
    # SUCCESS for a run of unknown outcome. CollectorRunner.pm's own caller
    # always passes a defined integer, but this is the only guard write_result
    # itself has, so any future direct caller gets the contract enforced here.
    die "Collector '$name' write_result requires a defined integer exit_code, got "
      . ( defined $result{exit_code} ? "'$result{exit_code}'" : 'undef' ) . "\n"
      if !defined $result{exit_code} || $result{exit_code} !~ /\A-?\d+\z/;

    $self->_atomic_write_text( $paths->{stdout}, defined $result{stdout} ? $result{stdout} : '' );
    $self->_atomic_write_text( $paths->{stderr}, defined $result{stderr} ? $result{stderr} : '' );
    $self->_atomic_write_text( $paths->{combined}, ( defined $result{stdout} ? $result{stdout} : '' ) . ( defined $result{stderr} ? $result{stderr} : '' ) );

    my $timestamp = _now_iso8601( tz => "local" );
    $self->_atomic_write_text( $paths->{last_run}, $timestamp . "\n" );

    my $written = $self->update_status(
        $name,
        sub {
            my ($previous) = @_;
            my %extra = defined $status_callback ? %{ $status_callback->($previous) || {} } : ();
            my $active_runs = exists $result{active_runs} ? $result{active_runs} : ( exists $extra{active_runs} ? $extra{active_runs} : ( $previous->{active_runs} || 0 ) );
            return {
                %{$previous},
                %extra,
                enabled          => exists $result{enabled} ? $result{enabled} : 1,
                # R419: when the caller supplies no status callback (the
                # write-result action passes only an exit code and output),
                # the running flag derives from the merged active-run
                # counter, so the flag and the counter can no longer
                # contradict each other - a mid-run write_result through
                # that action used to zero the flag for the rest of the run
                # while the counter stayed at 1. A supplied callback owns
                # the flag: mark_run_finished returns the decremented pair,
                # and a callback that returns nothing clears the flag
                # (pinned by t/89-collector-coverage.t).
                running          => exists $result{running} ? $result{running} : ( exists $extra{running} ? $extra{running} : ( defined $status_callback ? 0 : ( $active_runs > 0 ? 1 : 0 ) ) ),
                active_runs      => $active_runs,
                last_run         => $timestamp,
                last_completed_at=> $timestamp,
                last_exit_code   => $result{exit_code},
                last_success     => $result{exit_code} ? 0 : 1,
                last_success_at  => $result{exit_code} ? ( $previous->{last_success_at} || undef ) : $timestamp,
                last_failure_at  => $result{exit_code} ? $timestamp : ( $previous->{last_failure_at} || undef ),
                last_started_at  => $result{started_at} || $previous->{last_started_at},
                output_format    => $result{output_format},
                timed_out        => $result{timed_out} ? 1 : 0,
            };
        }
    );
    $self->append_log_entry(
        $name,
        happened_at => $timestamp,
        exit_code   => $result{exit_code},
        timed_out   => $result{timed_out},
        stdout      => $result{stdout},
        stderr      => $result{stderr},
    );
    return $written;
}

# write_status($name, $status)
# Merges and persists collector status metadata without rewriting outputs.
# Input: collector name string and partial status hash reference.
# Output: written status file path.
sub write_status {
    my ( $self, $name, $status ) = @_;
    return $self->update_status(
        $name,
        sub {
            my ($existing) = @_;
            return {
                %{$existing},
                %{ $status || {} },
            };
        }
    );
}

# update_status($name, $callback)
# Updates one collector status file under an exclusive lock so concurrent
# workers can safely merge active-run counters and lifecycle fields.
# Input: collector name string and callback that receives the current status
# hash reference and returns a replacement hash reference.
# Output: written status file path.
sub update_status {
    my ( $self, $name, $callback ) = @_;
    die 'Missing collector name' if !defined $name || $name eq '';
    die 'Missing collector status callback' if ref($callback) ne 'CODE';
    my $paths = $self->collector_paths($name);
    my $lock = File::Spec->catfile( $paths->{dir}, '.status.lock' );
    open my $lock_fh, '>>', $lock or die "Unable to open $lock: $!";
    flock( $lock_fh, LOCK_EX ) or die "Unable to lock $lock: $!";
    my $existing = $self->_read_status_file( $paths->{status} ) || {};
    my $next = $callback->($existing);
    die 'Collector status callback must return a hash reference' if ref($next) ne 'HASH';
    my %merged = (
        %{$next},
        name             => $name,
        updated_at_epoch => time,
    );
    return $self->_atomic_write_json( $paths->{status}, \%merged );
}

# mark_run_started($name, $status)
# Records one collector execution start while keeping an accurate active-run
# count for singleton and bounded-multiple loop modes.
# Input: collector name string and optional partial status hash reference.
# Output: written status file path.
sub mark_run_started {
    my ( $self, $name, $status ) = @_;
    return $self->update_status(
        $name,
        sub {
            my ($existing) = @_;
            my $active_runs = ( $existing->{active_runs} || 0 ) + 1;
            return {
                %{$existing},
                %{ $status || {} },
                running         => 1,
                active_runs     => $active_runs,
                last_started_at => ( $status || {} )->{last_started_at} || $existing->{last_started_at},
            };
        }
    );
}

# mark_run_finished($name, %result)
# Records one collector execution completion while decrementing the active-run
# count under lock so overlapping runs cannot clear another live worker.
# Input: collector name string plus result fields such as exit_code/stdout/stderr.
# Output: written status file path.
sub mark_run_finished {
    my ( $self, $name, %result ) = @_;
    return $self->write_result(
        $name,
        %result,
        status_callback => sub {
            my ($previous) = @_;
            my $active_runs = $previous->{active_runs} || 0;
            $active_runs-- if $active_runs > 0;
            return {
                active_runs => $active_runs,
                running     => $active_runs > 0 ? 1 : 0,
            };
        },
    );
}

# mark_stopped($name)
# Resets one collector's consumer-facing status so a stopped loop is no longer
# reported as running. Clears the live-run counters while preserving the other
# recorded status fields, and records when the collector was stopped so prompt,
# web, and CLI status readers reflect the stop immediately. A collector with
# no status file yet is left alone - the bare method is a no-op there and
# returns undef; the command layer's stop path, which must record a user
# stop even for a never-run collector, uses record_stopped() instead.
# Input: collector name string.
# Output: written status file path, or undef when there is no status file.
sub mark_stopped {
    my ( $self, $name ) = @_;
    die 'Missing collector name' if !defined $name || $name eq '';
    my $paths = $self->collector_paths($name);
    return if !-f $paths->{status};
    return $self->record_stopped($name);
}

# record_stopped($name)
# The command layer's stop record: the same field updates as
# mark_stopped(), but a collector with no status file yet gains one
# carrying the stop, so a user stop of a never-run collector is
# recorded exactly like any other stop.
# Input: collector name string.
# Output: written status file path.
sub record_stopped {
    my ( $self, $name ) = @_;
    die 'Missing collector name' if !defined $name || $name eq '';
    return $self->update_status(
        $name,
        sub {
            my ($existing) = @_;
            return {
                %{$existing},
                running     => 0,
                active_runs => 0,
                stopped_at  => _now_iso8601( tz => "local" ),
            };
        }
    );
}

# read_status($name)
# Loads stored status metadata for a collector.
# Input: collector name string.
# Output: status hash reference or undef when missing.
sub read_status {
    my ( $self, $name ) = @_;
    for my $file ( $self->_collector_file_candidates( $name, 'status.json' ) ) {
        my $data = $self->_read_status_file($file);
        return $data if $data;
    }
    return;
}

# read_output($name)
# Loads the latest output artifacts for a collector.
# Input: collector name string.
# Output: hash reference with stdout, stderr, combined, and last_run.
sub read_output {
    my ( $self, $name ) = @_;
    my $last_run = $self->_first_existing_text_file( $name, 'last_run' );
    $last_run =~ s/\r?\n\z// if defined $last_run;
    return {
        'stdout'   => $self->_first_existing_text_file( $name, 'stdout' ),
        'stderr'   => $self->_first_existing_text_file( $name, 'stderr' ),
        'combined' => $self->_first_existing_text_file( $name, 'combined' ),
        'last_run' => $last_run,
    };
}

# collector_exists($name)
# Returns whether a collector exists in persisted state across any runtime layer.
# Input: collector name string.
# Output: boolean true when collector files or directories exist.
sub collector_exists {
    my ( $self, $name ) = @_;
    die 'Missing collector name' if !defined $name || $name eq '';
    for my $root ( $self->{paths}->collectors_roots ) {
        return 1 if -d File::Spec->catdir( $root, $name );
    }
    return 0;
}

# append_log_entry($name, %entry)
# Appends one human-readable collector log entry to the collector log file.
# Input: collector name string plus happened_at, exit_code, timed_out, stdout, stderr, and error fields.
# Output: collector log file path string.
sub append_log_entry {
    my ( $self, $name, %entry ) = @_;
    die 'Missing collector name' if !defined $name || $name eq '';
    my $paths = $self->collector_paths($name);
    my $text = $self->_format_log_entry(
        name        => $name,
        happened_at => $entry{happened_at},
        exit_code   => $entry{exit_code},
        timed_out   => $entry{timed_out},
        stdout      => $entry{stdout},
        stderr      => $entry{stderr},
        error       => $entry{error},
        source      => $entry{source},
    );
    return $self->_with_log_lock(
        $paths,
        sub {
            # The entry text is formatted with "\n" line endings and is
            # read back byte-exact (read_log slurps raw), so the append
            # must be raw too: a text-mode append turns every "\n" into
            # "\r\n" on Windows and the rendered log would carry them.
            open my $fh, '>>:raw', $paths->{log} or die "Unable to append $paths->{log}: $!";
            print {$fh} $text;
            close $fh;
            $self->{paths}->secure_file_permissions( $paths->{log} );
            return $paths->{log};
        }
    );
}

# rotate_log($name, $rotation, %args)
# Applies configured retention rules to one collector log file.
# Input: collector name string, rotation hash reference, and optional
# now_epoch and dry_run booleans - dry_run computes and reports the rotation
# without writing it (DD-613, for Housekeeper's preview mode).
# Output: hash reference describing the applied (or, under dry_run, the
# would-be) rotation, or undef when nothing changed.
sub rotate_log {
    my ( $self, $name, $rotation, %args ) = @_;
    die 'Missing collector name' if !defined $name || $name eq '';
    my $normalized = $self->_normalize_rotation( $name, $rotation );
    return if !keys %{$normalized};

    my $paths = $self->collector_paths($name);
    return if !-f $paths->{log};

    return $self->_with_log_lock(
        $paths,
        sub {
            my $original = slurp_file( $paths->{log}, raw => 1, on_missing => 'empty' );
            my $rotated = $self->_apply_log_rotation(
                $name,
                $original,
                $normalized,
                now_epoch => $args{now_epoch},
            );
            return if $rotated eq $original;

            $self->_atomic_write_text( $paths->{log}, $rotated ) if !$args{dry_run};
            return {
                kind         => 'collector-log-rotation',
                name         => $name,
                path         => $paths->{log},
                strategy     => join( ',', map { $_ . '=' . $normalized->{$_} } sort keys %{$normalized} ),
                before_bytes => length $original,
                after_bytes  => length $rotated,
                ( $args{dry_run} ? ( dry_run => 1 ) : () ),
            };
        }
    );
}

# _with_log_lock($paths, $callback)
# Serializes collector log mutation so append and read-modify-replace rotation
# cannot overwrite each other across processes.
# Input: collector path hash reference and callback run inside the critical section.
# Output: callback return value.
sub _with_log_lock {
    my ( $self, $paths, $callback ) = @_;
    my $lock = File::Spec->catfile( $paths->{dir}, '.log.lock' );
    open my $lock_fh, '>>', $lock or die "Unable to open $lock: $!";
    $self->{paths}->secure_file_permissions($lock);
    flock( $lock_fh, LOCK_EX ) or die "Unable to lock $lock: $!";
    return $callback->();
}

# read_log($name)
# Reads the collector log stream, falling back to the latest persisted output snapshot.
# Input: collector name string.
# Output: log text string or empty string when no log data exists yet.
sub read_log {
    my ( $self, $name ) = @_;
    die 'Missing collector name' if !defined $name || $name eq '';
    for my $file ( $self->_collector_file_candidates( $name, 'log' ) ) {
        return slurp_file( $file, raw => 1, on_missing => 'empty' ) if -f $file;
    }
    return $self->_render_latest_log_entry($name);
}

# inspect_collector($name)
# Returns the combined view of job definition, output, and status.
# Input: collector name string.
# Output: inspection hash reference.
sub inspect_collector {
    my ( $self, $name ) = @_;
    return {
        job    => $self->read_job($name),
        output => $self->read_output($name),
        status => $self->read_status($name),
    };
}

# list_collectors()
# Lists all collectors with valid persisted status metadata.
# Input: none.
# Output: sorted list of status hash references.
sub list_collectors {
    my ($self) = @_;
    my %items;
    for my $root ( $self->{paths}->collectors_roots ) {
        next if !-d $root;
        opendir my $dh, $root or next;
        while ( my $entry = readdir $dh ) {
            next if $entry eq '.' || $entry eq '..';
            next if $items{$entry};
            my $status = eval { $self->read_status($entry) };
            $items{$entry} = $status if $status;
        }
        closedir $dh;
    }

    return sort { $a->{name} cmp $b->{name} } values %items;
}

# _collector_file_candidates($name, $filename)
# Returns candidate collector file paths across every runtime layer in lookup
# order from deepest to home.
# Input: collector name string and collector-relative filename string.
# Output: ordered list of file path strings.
sub _collector_file_candidates {
    my ( $self, $name, $filename ) = @_;
    return map { File::Spec->catfile( $_, $name, $filename ) } $self->{paths}->collectors_roots;
}

# _first_existing_text_file($name, $filename)
# Reads the first existing collector text artifact across every runtime layer.
# Input: collector name string and collector-relative filename string.
# Output: file content string or an empty string when missing.
sub _first_existing_text_file {
    my ( $self, $name, $filename ) = @_;
    for my $file ( $self->_collector_file_candidates( $name, $filename ) ) {
        return slurp_file( $file, raw => 1, on_missing => 'empty' ) if -f $file;
    }
    return '';
}

# _render_latest_log_entry($name)
# Synthesizes one collector log entry from the latest persisted output/state.
# Input: collector name string.
# Output: formatted log text string or an empty string when no persisted log data exists.
sub _render_latest_log_entry {
    my ( $self, $name ) = @_;
    return '' if !$self->collector_exists($name);
    my $status = $self->read_status($name) || {};
    my $output = $self->read_output($name);
    return '' if !$self->_log_payload_present( $status, $output );
    return $self->_format_log_entry(
        name        => $name,
        happened_at => $output->{last_run} || $status->{last_run} || $status->{last_completed_at} || $status->{last_started_at},
        exit_code   => $status->{last_exit_code},
        timed_out   => $status->{timed_out},
        stdout      => $output->{stdout},
        stderr      => $output->{stderr},
        source      => 'latest state snapshot',
    );
}

# _log_payload_present($status, $output)
# Checks whether persisted collector state contains anything worth rendering as a log entry.
# Input: status hash reference and output hash reference.
# Output: boolean true when exit code, timestamps, or output content exist.
sub _log_payload_present {
    my ( $self, $status, $output ) = @_;
    return 1 if grep { defined && $_ ne '' } map { $output->{$_} } qw(stdout stderr combined last_run);
    return 1 if grep { defined } map { $status->{$_} } qw(last_exit_code last_run last_completed_at last_started_at timed_out);
    return 0;
}

# _format_log_entry(%args)
# Formats one collector log event into the human-readable CLI log stream.
# Input: name, happened_at, exit_code, timed_out, stdout, stderr, error, and source fields.
# Output: formatted log text string with trailing newline.
sub _format_log_entry {
    my ( $self, %args ) = @_;
    my $name = $args{name} || die 'Missing collector name';
    my $time = $args{happened_at} || 'unknown-time';
    my @header = ( "=== collector $name", "\@ $time" );
    push @header, 'exit=' . $args{exit_code} if defined $args{exit_code};
    push @header, 'timed_out=1' if $args{timed_out};
    push @header, 'source=' . $args{source} if defined $args{source} && $args{source} ne '';

    my @chunks = ( join( ' | ', @header ) . " ===\n" );
    if ( defined $args{stdout} && $args{stdout} ne '' ) {
        push @chunks, "[stdout]\n", _with_trailing_newline( _normalize_log_text( $args{stdout} ) );
    }
    if ( defined $args{stderr} && $args{stderr} ne '' ) {
        push @chunks, "[stderr]\n", _with_trailing_newline( _normalize_log_text( $args{stderr} ) );
    }
    if ( defined $args{error} && $args{error} ne '' ) {
        push @chunks, "[error]\n", _with_trailing_newline( _normalize_log_text( $args{error} ) );
    }
    push @chunks, "\n";
    return join '', @chunks;
}

# _normalize_rotation($name, $rotation)
# Validates and normalizes one collector log-rotation configuration hash.
# Input: collector name string and raw rotation hash reference.
# Output: normalized rotation hash reference keyed by canonical retention names.
sub _normalize_rotation {
    my ( $self, $name, $rotation ) = @_;
    return {} if !defined $rotation;
    die "collector rotation for $name must be a hash reference\n"
      if ref($rotation) ne 'HASH';

    my %normalized;
    my %aliases = (
        lines   => 'lines',
        minute  => 'minutes',
        minutes => 'minutes',
        hour    => 'hours',
        hours   => 'hours',
        day     => 'days',
        days    => 'days',
        week    => 'weeks',
        weeks   => 'weeks',
        month   => 'months',
        months  => 'months',
    );

    for my $key ( sort keys %{$rotation} ) {
        my $canonical = $aliases{$key}
          or die "collector rotation key $key for $name is not supported\n";
        my $value = $rotation->{$key};
        die "collector rotation $canonical for $name must be a non-negative integer\n"
          if !defined $value || $value !~ /\A\d+\z/;
        $normalized{$canonical} = $value + 0;
    }

    return \%normalized;
}

# _apply_log_rotation($name, $text, $rotation, %args)
# Applies time-based and line-based retention rules to one collector log blob.
# Input: collector name string, log text, normalized rotation hash reference, and optional now_epoch.
# Output: rotated log text string.
sub _apply_log_rotation {
    my ( $self, $name, $text, $rotation, %args ) = @_;
    my $rotated = $text;

    my $retention_seconds = $self->_rotation_retention_seconds($rotation);
    if ( defined $retention_seconds ) {
        $rotated = $self->_trim_log_by_age(
            $name,
            $rotated,
            $retention_seconds,
            now_epoch => $args{now_epoch},
        );
    }

    if ( exists $rotation->{lines} ) {
        $rotated = $self->_trim_log_by_lines( $rotated, $rotation->{lines} );
    }

    return $rotated;
}

# _rotation_retention_seconds($rotation)
# Converts normalized time-based rotation rules into one retention window.
# Input: normalized rotation hash reference.
# Output: total retention seconds integer, or undef when no age rule was configured.
sub _rotation_retention_seconds {
    my ( $self, $rotation ) = @_;
    my %seconds_per_unit = (
        minutes => 60,
        hours   => 60 * 60,
        days    => 60 * 60 * 24,
        weeks   => 60 * 60 * 24 * 7,
        months  => 60 * 60 * 24 * 30,
    );

    my $seconds;
    for my $unit ( keys %seconds_per_unit ) {
        next if !exists $rotation->{$unit};
        $seconds ||= 0;
        $seconds += $rotation->{$unit} * $seconds_per_unit{$unit};
    }

    return $seconds;
}

# _trim_log_by_age($name, $text, $retention_seconds, %args)
# Keeps only collector log entries whose timestamps fall inside the retention window.
# Input: collector name string, log text, retention window in seconds, and optional now_epoch.
# Output: rotated log text string containing only retained entries.
sub _trim_log_by_age {
    my ( $self, $name, $text, $retention_seconds, %args ) = @_;
    return $text if !defined $retention_seconds;
    return $text if $text eq '';

    my $now_epoch = defined $args{now_epoch} ? $args{now_epoch} : time;
    my $cutoff = $now_epoch - $retention_seconds;
    my @kept;
    for my $entry ( $self->_split_log_entries($text) ) {
        my $entry_epoch = $self->_entry_timestamp_epoch( $name, $entry );
        push @kept, $entry if $entry_epoch >= $cutoff;
    }
    return join '', @kept;
}

# _trim_log_by_lines($text, $lines)
# Keeps only the trailing whole log entries that fit the configured line count.
# Input: log text string and non-negative line count.
# Output: rotated log text string containing at most the requested number of lines.
sub _trim_log_by_lines {
    my ( $self, $text, $lines ) = @_;
    return $text if $text eq '';

    my $has_trailing_newline = $text =~ /\n\z/ ? 1 : 0;
    # Splitting non-empty text with a negative limit always yields at least one
    # field, and a newline-terminated blob always yields an empty final field,
    # so the trailing-newline flag alone decides whether to drop it.
    my @parts = split /\n/, $text, -1;
    pop @parts if $has_trailing_newline;
    return $text if @parts <= $lines;
    @parts = @parts[ @parts - $lines .. $#parts ];
    my $trimmed = join( "\n", @parts ) . ( $has_trailing_newline ? "\n" : '' );
    return $self->_realign_to_entry_boundary( $text, $trimmed );
}

# _realign_to_entry_boundary($original, $trimmed)
# Drops the orphaned entry body a line count cut can leave in front of a
# collector log so the rotated transcript still starts at an entry header.
# Input: the log text before the line cut and the line-cut log text.
# Output: log text starting at an entry header, or an empty string when no whole entry survived the cut.
sub _realign_to_entry_boundary {
    my ( $self, $original, $trimmed ) = @_;
    return $trimmed if $trimmed =~ /\A=== collector /;
    # A log that already lacked a leading entry header was corrupted outside
    # rotation. Keep its trailing lines verbatim so rotation never quietly
    # deletes unrecognized content and the age trim still fails loudly on it.
    return $trimmed if $original !~ /\A=== collector /;
    my @entries = $self->_split_log_entries($trimmed);
    shift @entries;
    return join '', @entries;
}

# _split_log_entries($text)
# Splits one collector log blob into individual formatted log entries.
# Input: log text string.
# Output: ordered list of log entry text chunks.
sub _split_log_entries {
    my ( $self, $text ) = @_;
    return () if !defined $text || $text eq '';
    # The split pattern is a bare lookahead with no capture group, so split can
    # never hand back an undefined field; only the leading empty field produced
    # when the text starts at an entry header needs filtering out.
    return grep { $_ ne '' } split /(?=^=== collector )/m, $text;
}

# _entry_timestamp_epoch($name, $entry)
# Extracts and parses the timestamp from one formatted collector log entry.
# Input: collector name string and one log entry text chunk.
# Output: UTC epoch integer for the entry timestamp.
sub _entry_timestamp_epoch {
    my ( $self, $name, $entry ) = @_;
    my ($timestamp) = $entry =~ /\A=== collector [^\n]* \| \@ ([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:Z|[+-][0-9]{4}|[+-][0-9]{2}:[0-9]{2}))(?: \| [^\n]*)* ===\n/;
    die "Unable to parse collector log timestamp for $name\n"
      if !defined $timestamp;
    return $self->_iso8601_to_epoch($timestamp);
}

# _iso8601_to_epoch($timestamp)
# Converts one dashboard ISO-8601 timestamp string into epoch seconds.
# Input: timestamp string in YYYY-MM-DDTHH:MM:SSZ or YYYY-MM-DDTHH:MM:SS+HHMM form.
# Output: UTC epoch integer. Dies on anything unparseable (DD-904).
sub _iso8601_to_epoch {
    my ( $self, $timestamp ) = @_;
    my $epoch = eval {
        Developer::Dashboard::IsoTimestamp::_iso8601_to_epoch( $timestamp, on_error => 'die' );
    };
    die "Unsupported collector log timestamp $timestamp\n" if $@;
    return $epoch;
}

# _normalize_log_text($text)
# Normalizes captured command output for the log so each record has the
# same line count on every platform. On Windows the captured stdout ends
# with two line breaks (the PowerShell CRLF plus a second newline), which
# adds a blank line to every record and breaks --tail counts. Converts
# CRLF and lone CR to LF, then drops trailing blank lines so the text
# ends with exactly one newline.
# Input: text string (possibly undef).
# Output: normalized text string.
sub _normalize_log_text {
    my ($text) = @_;
    $text = '' if !defined $text;
    $text =~ s/\r\n/\n/g;
    $text =~ s/\r/\n/g;
    $text =~ s/\n+\z/\n/ if $text ne '';
    return $text;
}

# _with_trailing_newline($text)
# Ensures a text block ends with one newline for deterministic log formatting.
# Input: text string.
# Output: text string with a trailing newline.
sub _with_trailing_newline {
    my ($text) = @_;
    $text = '' if !defined $text;
    return $text =~ /\n\z/ ? $text : $text . "\n";
}

# _atomic_write_json($file, $data)
# Atomically writes JSON to a file using a pending temporary file.
# Input: target file path and Perl data structure.
# Output: written file path string.
sub _atomic_write_json {
    my ( $self, $file, $data ) = @_;
    return $self->_atomic_write_text( $file, json_encode($data) );
}

# _pending_path($file)
# Builds the per-writer temporary file name used to stage one atomic write.
# The name has to be unique per writing process: collectors configured with
# mode => 'multiple' run several worker processes against the same collector at
# the same time, and every one of them writes the same stdout/stderr/combined/
# last_run/job targets without holding a lock. A shared "<file>.pending" name let
# one worker truncate and then rename away another worker's staged file, which
# both lost that worker's output and made its rename fail, so the run died before
# the active-run counter could be decremented and the collector stayed reported
# as running forever. The process id plus wall-clock time is the same uniquifier
# the other lock-free atomic writers in this distribution use - but pid+time
# ALONE is not collision-safe within one process (DD-850, see DD-848): $$ is
# fixed for the process's life and time() has 1-second resolution, so the
# monotonic counter below is what actually guarantees no two calls from this
# process ever collide, regardless of timing.
# Input: target file path string.
# Output: pending temporary file path string.
my $_pending_path_seq = 0;

sub _pending_path {
    my ( $self, $file ) = @_;
    return sprintf '%s.%s.%s.%s.pending', $file, $$, time, ++$_pending_path_seq;
}

# _atomic_write_text($file, $text)
# Atomically writes raw text to a file by fully flushing a per-writer pending
# temporary file and then renaming it over the target in a single step. The write
# and the close are both checked so a short write or a failed flush is surfaced as
# an error instead of being renamed into place, and the target is never removed
# before the rename so consumers only ever observe the old or the new file, never
# a missing one. The pending name is unique per writing process so concurrent
# collector workers cannot clobber each other's staged file.
# Input: target file path and text string.
# Output: written file path string.
sub _atomic_write_text {
    my ( $self, $file, $text ) = @_;
    my $tmp = $self->_pending_path($file);
    return $self->{paths}->atomic_write_secure( $tmp, $file, $text );
}

# _read_status_file($file)
# Reads one collector status JSON file, returning undef when it is missing or
# invalid instead of exploding across status polling paths.
# Input: collector status file path string.
# Output: decoded status hash reference or undef.
sub _read_status_file {
    my ( $self, $file ) = @_;
    return if !-f $file;
    open my $fh, '<:raw', $file or die "Unable to read $file: $!";
    local $/;
    my $raw = <$fh>;
    my $data = eval { json_decode($raw) };
    return $data if !$@;
    return;
}

1;

__END__

=head1 NAME

Developer::Dashboard::Collector - file-backed collector storage

=head1 SYNOPSIS

  my $collector = Developer::Dashboard::Collector->new(paths => $paths);
  $collector->write_job('sample', { name => 'sample', command => 'true' });

  use Developer::Dashboard::Collector qw(readfile);
  my ( $stdout, $stderr, $last_run, $collector ) = readfile('sample');

=head1 DESCRIPTION

This module owns the on-disk storage model for collector job definitions,
status records, latest outputs, and persisted collector log transcripts. It
also applies collector log retention rules when housekeeping asks it to rotate
those transcripts. Both the age window and the line budget cut on entry
boundaries, so a rotated transcript always starts at a complete entry header
and stays parsable by the next rotation pass.

=head1 METHODS

The following methods manage collector definitions, execution records, output,
and retained log entries.

=head2 new, collector_paths, write_job, read_job, write_result, write_status, read_status, read_output, collector_exists, append_log_entry, rotate_log, read_log, inspect_collector, list_collectors

These object methods construct the store, resolve collector paths, and manage
definitions, status, results, output, and bounded log transcripts.

=head2 readfile

Exportable plain function (not a method), available via C<@EXPORT_OK>. Wraps
C<< __PACKAGE__->new_from_all_folders->read_output($alias) >> for a caller
that wants one collector's latest output without holding onto the collector
object itself. Still returns the object as its fourth value.

Construct and manage collector storage.

=for comment FULL-POD-DOC START

=head1 PURPOSE

This module is the file-backed persistence layer for collectors. It knows
where each collector stores its job definition, stdout, stderr, combined
output, last-run marker, status JSON, and transcript log across the layered
runtime roots, and it updates those files atomically.

=head1 WHY IT EXISTS

It exists because collectors are stateful background work. Their output,
status files, and transcript retention rules need one owner that handles
layered lookup, atomic writes, stable file layout, and explicit log rotation
instead of scattering those rules across the runner, prompt renderer,
inspection commands, and housekeeping code.

=head1 WHEN TO USE

Use this file when changing collector on-disk layout, status JSON fields, output artifact names, or the read/merge/write behavior for collector state.

=head1 HOW TO USE

Construct it with the active path registry, then use C<write_job>,
C<write_result>, C<write_status>, C<read_status>, C<read_output>,
C<rotate_log>, and C<list_collectors>. Keep collector storage rules here and
let the runner focus on process execution.

=head1 WHAT USES IT

It is used by C<Developer::Dashboard::CollectorRunner>, by the housekeeper
cleanup pass, by collector inspection/list commands, by prompt and status
views that read collector state, and by collector persistence tests.

=head1 EXAMPLES

Example 1:

  perl -Ilib -MDeveloper::Dashboard::Collector -e 1

Do a direct compile-and-load check against the module from a source checkout.

Example 2:

  prove -lv t/05-cli-smoke.t t/07-core-units.t

Run the focused regression tests that most directly exercise collector
persistence and log rotation behavior.

Example 3:

  HARNESS_PERL_SWITCHES=-MDevel::Cover prove -lr t

Recheck the module under the repository coverage gate rather than relying on a load-only probe.

Example 4:

  prove -lr t

Put any module-level change back through the entire repository suite before release.


=for comment FULL-POD-DOC END

=cut
