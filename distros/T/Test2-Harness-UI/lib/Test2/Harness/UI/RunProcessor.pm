package Test2::Harness::UI::RunProcessor;
use strict;
use warnings;

our $VERSION = '0.001000';

use DateTime;
use Time::HiRes qw/time/;
use List::Util qw/first min max/;
use MIME::Base64 qw/decode_base64/;

use Clone qw/clone/;
use Carp qw/croak confess/;
use Scalar::Util qw/blessed/;

use Test2::Util::Facets2Legacy qw/causes_fail/;
use Test2::Util::UUID qw/gen_uuid/;

use Test2::Harness::UI::Util qw/format_duration is_invalid_subtest_name/;

use Test2::Harness::Util::JSON qw/encode_json decode_json/;
use JSON::PP();

use Test2::Harness::UI::Util::ImportModes qw{
    %MODES
    record_all_events
    event_in_mode
    mode_check
    record_subtest_events
};

use Object::HashBase qw{
    <config

    <running <jobs <binaries

    signal

    <coverage <uncover <new_jobs <id_cache <file_cache

    <mode
    <interval <last_flush
    <run <run_id +has_coverage
    +user_id
    +project_id

    <first_stamp <last_stamp

    <passed <failed <retried
    <job0_id <job_ord

    <disconnect_retry
};

# Rows per statement when a bulk insert is replayed after a duplicate.
use constant REPLAY_CHUNK => 100;

sub trim_error {
    my $self = shift;
    my ($msg, $err) = @_;

    my @lines;
    if ($ENV{TEST2_HARNESS_IMPORT_VERBOSE}) {
        @lines = ($err);
    }
    else {
        @lines = split /\n/, $err;
        @lines = (@lines[1 .. 5], "\n[... TRIMMED, set the TEST2_HARNESS_IMPORT_VERBOSE=1 env var to see the entire error ...]\n", @lines[-5 .. -1]) if @lines > 12;
    }

    return join("\n" => $msg, @lines) . "\n";
}

sub orm { $_[0]->{+CONFIG}->orm }

sub retry_on_disconnect {
    my $self = shift;
    my ($description, $callback) = @_;

    my ($attempt, $err);
    for my $i (0 .. ($self->{+DISCONNECT_RETRY} - 1)) {
        $attempt = $i;
        return 1 if eval { $callback->(); 1 };
        $err = $@;

        # Only the driver's message decides. DBI appends the statement and
        # bind values, and Carp a stack trace, and either can contain
        # "connect" (event facets, or this sub's own name).
        (my $msg = "$err") =~ s/\[for Statement.*//s;
        ($msg) = split /\n/, $msg;
        last unless $msg =~ m/(gone away|connect|timeout)/i;

        $self->reconnect;
    }

    die $self->trim_error(qq{Failed "$description" (attempt $attempt)}, "$err");
}

# Rows the processor writes are found again by their keys, and the run and
# job values it reads are kept in memory, so a new connection carries on where
# the old one stopped.
sub reconnect {
    my $self = shift;

    for (1 .. 10) {
        return if eval { $self->orm->reconnect; 1 };
        warn $@;
        sleep 1;
    }

    return;
}

sub _is_duplicate {
    my $self = shift;
    my ($err) = @_;

    return 0 unless blessed($err) && $err->isa('DBIx::QuickORM::Exception::DB');
    return ($err->kind // '') eq 'unique_violation' ? 1 : 0;
}

# DBI's execute_for_fetch() is one round trip per row on DBD::Pg and DBD::MariaDB, and a run can write hundreds of
# thousands of rows, so rows go out as multi-row INSERTs through insert_many(), all or none. A missing field is NULL.
# After a duplicate key the rows go in again with autocommit, REPLAY_CHUNK at a time, and only a chunk holding a
# duplicate goes in one row at a time. Duplicates are skipped. Any other error is fatal, and chunks already written
# stay committed. This needs autocommit, so do not call it inside a transaction.
sub insert_bulk {
    my $self = shift;
    my ($table, $rows) = @_;

    return unless $rows && @$rows;

    my %seen;
    my @fields = grep { !$seen{$_}++ } map { keys %$_ } @$rows;
    my @rows   = map {
        my $item = $_;
        +{map { ($_ => $item->{$_}) } @fields}
    } @$rows;

    $self->retry_on_disconnect(
        "Insert into '$table'",
        sub {
            my $orm = $self->orm;

            my $ok  = eval { $orm->insert_many($table => \@rows); 1 };
            my $err = $@;
            return 1 if $ok;
            die $err unless $self->_is_duplicate($err);

            # DBI appends the whole statement and every bind value to the
            # error, drop those from the warning.
            (my $short = "$err") =~ s/\s*\[for Statement.*//s;
            warn "Duplicate found:\n====\n$short\n====\n\nInserting into '$table' in chunks, falling back to 1 at a time on duplicates.\n";

            my @left = @rows;
            while (my @chunk = splice(@left, 0, REPLAY_CHUNK)) {
                next if eval { $orm->insert_many($table => \@chunk); 1 };
                my $err = $@;
                die $err unless $self->_is_duplicate($err);

                for my $row (@chunk) {
                    next if eval { $orm->insert_many($table => [$row]); 1 };
                    my $err = $@;
                    die $err unless $self->_is_duplicate($err);
                }
            }

            return 1;
        }
    );

    return;
}

sub format_stamp {
    my $self  = shift;
    my $stamp = shift;
    return undef unless $stamp;

    unless (ref($stamp)) {
        $self->{+FIRST_STAMP} = $self->{+FIRST_STAMP} ? min($self->{+FIRST_STAMP}, $stamp) : $stamp;
        $self->{+LAST_STAMP}  = $self->{+LAST_STAMP}  ? max($self->{+LAST_STAMP}, $stamp)  : $stamp;
    }

    return DateTime->from_epoch(epoch => $stamp, time_zone => 'UTC');
}

sub init {
    my $self = shift;

    croak "'config' is a required attribute"
        unless $self->{+CONFIG};

    $self->{+DISCONNECT_RETRY} //= 15;

    my $run;
    if ($run = $self->{+RUN}) {
        $self->{+RUN_ID} = $run->field('run_id');
        $self->{+MODE}   = $MODES{$run->field('mode')};

        # A running run was claimed by an importer. Setting it back to pending would let a second importer claim it too.
        $self->retry_on_disconnect("reset run '$self->{+RUN_ID}'" => sub { $self->orm->handle('runs')->where({run_id => $self->{+RUN_ID}, status => {'!=' => 'running'}})->update({status => 'pending'}) });
    }
    else {
        my $run_id = $self->{+RUN_ID} // croak "either 'run' or 'run_id' must be provided";
        my $mode   = $self->{+MODE}   // croak "'mode' is a required attribute unless 'run' is specified";
        $self->{+MODE} = $MODES{$mode} // croak "Invalid mode '$mode'";

        my $user_id    = $self->{+USER_ID}    // croak "'user_id' is required unless 'run' is specified";
        my $project_id = $self->{+PROJECT_ID} // croak "'project_id' is required unless 'run' is specified";

        $run = $self->{+RUN} = $self->orm->insert(
            runs => {
                run_id     => $run_id,
                user_id    => $user_id,
                project_id => $project_id,
                mode       => $mode,
                status     => 'pending',
            }
        );
    }

    $self->{+USER_ID}      = $run->field('user_id');
    $self->{+PROJECT_ID}   = $run->field('project_id');
    $self->{+HAS_COVERAGE} = $run->field('has_coverage') ? 1 : 0;

    $self->{+ID_CACHE} = {};
    $self->{+COVERAGE} = [];

    $self->{+PASSED} = 0;
    $self->{+FAILED} = 0;

    $self->{+JOB_ORD} = 1;
    $self->{+JOB0_ID} = gen_uuid();
}

sub user_id    { $_[0]->{+USER_ID} }
sub project_id { $_[0]->{+PROJECT_ID} }

sub update_run {
    my $self = shift;
    my ($changes) = @_;

    $self->retry_on_disconnect("update run '$self->{+RUN_ID}'" => sub { $self->orm->handle('runs')->where({run_id => $self->{+RUN_ID}})->update($changes) });
}

# Job values are kept in $job->{fields}, and the ones not yet written in
# $job->{changes}. A value equal to the one held is not a change.
sub _set_job_fields {
    my $self = shift;
    my ($job, %set) = @_;

    my ($fields, $changes) = @{$job}{qw/fields changes/};

    for my $name (keys %set) {
        my ($old, $new) = ($fields->{$name}, $set{$name});

        my $same = !defined($old) && !defined($new);
        $same ||= defined($old) && defined($new) && !ref($old)            && !ref($new)            && $old eq $new;
        $same ||= blessed($old) && blessed($new) && $old->isa('DateTime') && $new->isa('DateTime') && DateTime->compare($old, $new) == 0;
        next if $same;

        $fields->{$name} = $changes->{$name} = $new;
    }
}

sub _write_job {
    my $self = shift;
    my ($job) = @_;

    my $changes = $job->{changes};
    return unless %$changes;

    $self->retry_on_disconnect("update job result" => sub { $self->orm->handle('jobs')->where({job_key => $job->{job_key}})->update($changes) });
    $job->{changes} = {};
}

sub flush_all {
    my $self = shift;

    my $all = $self->{+JOBS};
    for my $jobs (values %$all) {
        for my $job (values %$jobs) {
            $job->{done} = 'end';
            $self->flush(job => $job);
        }
    }

    $self->flush_events();
    $self->flush_reporting();
}

sub flush {
    my $self   = shift;
    my %params = @_;

    my $job    = $params{job} or croak "job is required";
    my $fields = $job->{fields};

    my $bmode = $self->{+RUN}->field('buffer');
    my $int   = $self->{+INTERVAL};

    my $flush = $params{force} ? 'force' : 0;
    $flush ||= 'always' if $bmode eq 'none';
    $flush ||= 'diag'   if $bmode eq 'diag' && $fields->{fail} && $params{is_diag};
    $flush ||= 'job'    if $job->{done};
    $flush ||= 'status' if exists $job->{changes}->{status};
    $flush ||= 'fail'   if exists $job->{changes}->{fail};

    if ($int && !$flush) {
        my $last = $self->{+LAST_FLUSH};
        $flush = 'interval' if !$last || $int < time - $last;
    }

    return "" unless $flush;
    $self->{+LAST_FLUSH} = time;

    my $done = $job->{done};
    if ($done) {
        unless ($fields->{status} eq 'complete') {
            my $status = $self->{+SIGNAL} ? 'canceled' : 'broken';
            $status = 'canceled' if $done eq 'end';
            $self->_set_job_fields($job, status => $status);
        }

        # Normalize the fail/pass
        $self->_set_job_fields($job, fail => $fields->{fail} ? 1 : 0);
    }

    # Events go first, so a reader never sees a finished job without the
    # events held back until it ended.
    $self->flush_events();
    $self->_write_job($job);
    $self->flush_reporting();

    # Last time we need to write this, so clear it.
    delete $self->{+JOBS}->{$job->{job_id}}->{$job->{job_try}} if $done;

    return $flush;
}

sub _record_all_events {
    my $self = shift;
    my ($job) = @_;

    my $fields = $job->{fields};
    return record_all_events(mode => $self->{+MODE}, fail => $fields->{fail} // 0, is_harness_out => $fields->{is_harness_out});
}

sub flush_events {
    my $self = shift;

    return if mode_check($self->{+MODE}, 'summary');

    my @write;

    my $jobs = $self->{+JOBS};
    for my $tries (values %$jobs) {
        for my $job (values %$tries) {
            my $events   = $job->{events};
            my $deferred = $job->{deffered_events} //= [];

            if ($self->_record_all_events($job)) {
                push @write => (@$deferred, @$events);
                @$deferred = ();
            }
            else {
                for my $event (@$events) {
                    if (event_in_mode(event => $event, record_all_events => 0, mode => $self->{+MODE})) {
                        push @write => $event;
                    }
                    else {
                        push @$deferred => $event;
                    }
                }
            }

            @$events = ();
        }
    }

    return unless @write;

    my @write_bin;
    for my $e (@write) {
        my $list = delete $e->{has_binary};

        $e->{has_binary} = $list && @$list ? 1 : 0;
        next unless $e->{has_binary};

        for my $uuid (@$list) {
            push @write_bin => delete $self->{+BINARIES}->{$uuid};
        }
    }

    $self->insert_bulk(events   => \@write);
    $self->insert_bulk(binaries => \@write_bin);
}

sub flush_reporting {
    my $self = shift;

    my @write;

    my %mixin_run = (
        user_id    => $self->{+USER_ID},
        run_id     => $self->{+RUN_ID},
        run_ord    => $self->{+RUN}->field('run_ord'),
        project_id => $self->{+PROJECT_ID},
    );

    my $jobs = $self->{+JOBS};
    for my $tries (values %$jobs) {
        for my $job (values %$tries) {
            my $fields = $job->{fields};

            my $strip_event_id = 0;

            $strip_event_id = 1 unless record_subtest_events(
                fail => $fields->{fail} // 0,
                mode => $self->{+MODE},

                is_harness_out => 0,
            );

            my %mixin = (
                %mixin_run,
                job_try      => $job->{job_try} // 0,
                job_key      => $job->{job_key},
                test_file_id => $fields->{test_file_id},
            );

            if (my $duration = $job->{duration}) {
                my $raw_fail  = $fields->{fail};
                my $raw_retry = $fields->{retry};
                my $abort     = (defined($raw_fail) || defined($raw_retry)) ? 0 : 1;
                my $fail      = $raw_fail // 0;
                my $pass      = $fail ? 0 : 1;
                my $retry     = $raw_retry // 0;

                push @write => {
                    reporting_id => gen_uuid(),
                    duration     => $duration,
                    pass         => $pass,
                    fail         => $fail,
                    abort        => $abort,
                    retry        => $retry,
                    %mixin,
                };
            }

            my $reporting = delete $job->{reporting};

            for my $rep (@$reporting) {
                next unless defined $rep->{duration};
                next unless defined $rep->{subtest};

                delete $rep->{event_id} if $strip_event_id;

                %$rep = (
                    reporting_id => gen_uuid(),
                    %mixin,
                    %$rep,
                );

                push @write => $rep;
            }
        }
    }

    return unless @write;

    $self->insert_bulk(reporting => \@write);
}

sub start {
    my $self = shift;
    return if $self->{+RUNNING};

    $self->update_run({status => 'running'});

    $self->{+RUNNING} = 1;
}

sub get_job {
    my $self = shift;
    my (%params) = @_;

    my $is_harness_out = 0;
    my $job_id         = $params{job_id};

    if (!$job_id || $job_id eq '0') {
        $job_id         = $self->{+JOB0_ID};
        $is_harness_out = 1;
    }

    my $job_try = $params{job_try} // 0;

    my $job = $self->{+JOBS}->{$job_id}->{$job_try};
    return $job if $job;

    my $key = gen_uuid();

    my $test_file_id = undef;
    if (my $queue = $params{queue}) {
        my $file = $queue->{rel_file} // $queue->{file};
        $test_file_id = $self->get_test_file_id($file) if $file;
        $self->{+FILE_CACHE}->{$job_id} //= $test_file_id if $test_file_id;
    }

    $test_file_id //= $self->{+FILE_CACHE}->{$job_id};

    my %fields = (
        status         => 'pending',
        job_key        => $key,
        job_id         => $job_id,
        job_try        => $job_try,
        is_harness_out => $is_harness_out,
        job_ord        => $self->{+JOB_ORD}++,
        run_id         => $self->{+RUN_ID},
        fail_count     => 0,
        pass_count     => 0,
        test_file_id   => $test_file_id,

        $is_harness_out ? (name => "HARNESS INTERNAL LOG") : (),
    );

    $self->retry_on_disconnect("vivify job" => sub { $self->orm->insert(jobs => \%fields) });

    # Prevent duplicate coverage when --retry is used
    if ($job_try) {
        $self->retry_on_disconnect(
            "delete old coverage" => sub {
                my $orm  = $self->orm;
                my @keys = map { $_->field('job_key') } $orm->handle('jobs')->where({job_id => $job_id})->fields(['job_key'])->all;
                $orm->handle('coverage')->where({job_key => {-in => \@keys}})->delete;
            }
        );
    }

    if (my $old = $self->{+JOBS}->{$job_id}->{$job_try - 1}) {
        $self->{+UNCOVER}->{$old->{job_key}}++;
    }

    $job = {
        job_key => $key,
        job_id  => $job_id,
        job_try => $job_try,

        events    => [],
        orphans   => {},
        reporting => [],

        event_ord => 1,
        fields    => \%fields,
        changes   => {},
    };

    return $self->{+JOBS}->{$job_id}->{$job_try} = $job;
}

sub process_event {
    my $self = shift;
    my ($event, $f, %params) = @_;

    $f //= $event->{facet_data};
    $f = $f ? clone($f) : {};

    $self->start unless $self->{+RUNNING};

    my $job = $params{job} // $self->get_job(%{$f->{harness} // {}}, queue => $f->{harness_job_queued});

    my $e = $self->_process_event($event, $f, %params, job => $job);
    $self->clean($e);

    if (my $od = $e->{orphan}) {
        $job->{orphans}->{$e->{event_id}} = $e;
    }
    else {
        if (my $o = delete $job->{orphans}->{$e->{event_id}}) {
            $e->{orphan}      = $o->{orphan};
            $e->{orphan_line} = $o->{orphan_line} if defined $o->{orphan_line};
            $e->{stamp} //= $o->{stamp};
        }
        push @{$job->{events}} => $e;
    }

    $self->flush(job => $job, is_diag => $e->{is_diag});

    return;
}

sub finish {
    my $self = shift;
    my (@errors) = @_;

    $self->flush_all();

    my $status;
    my $dur_stat;
    my $aborted = 0;

    if (@errors) {
        my $error = join "\n" => @errors;
        $status   = {status => 'broken', error => $error};
        $dur_stat = 'abort';
    }
    else {
        my $stat;
        if ($self->{+SIGNAL}) {
            $stat     = 'canceled';
            $dur_stat = 'abort';
            $aborted  = 1;
        }
        else {
            $stat     = 'complete';
            $dur_stat = $self->{+FAILED} ? 'fail' : 'pass';
        }

        $status = {status => $stat, passed => $self->{+PASSED}, failed => $self->{+FAILED}, retried => $self->{+RETRIED}};
    }

    if ($self->{+FIRST_STAMP} && $self->{+LAST_STAMP}) {
        my $duration = $self->{+LAST_STAMP} - $self->{+FIRST_STAMP};
        $status->{duration} = format_duration($duration);

        $self->retry_on_disconnect(
            "insert duration row" => sub {
                my $fail = $aborted ? 0 : $self->{+FAILED} ? 1 : 0;
                my $pass = ($fail || $aborted) ? 0 : 1;
                $self->orm->insert(
                    reporting => {
                        reporting_id => gen_uuid(),
                        user_id      => $self->{+USER_ID},
                        run_id       => $self->{+RUN_ID},
                        project_id   => $self->{+PROJECT_ID},
                        run_ord      => $self->{+RUN}->field('run_ord'),
                        duration     => $duration,
                        retry        => 0,
                        pass         => $pass,
                        fail         => $fail,
                        abort        => $aborted,
                    }
                );
            }
        );
    }

    $self->update_run($status);

    return $status;
}

sub add_binary {
    my $self = shift;
    my $file = {@_};

    my $uuid = $file->{binary_id} //= gen_uuid();
    $file->{is_image} //= $file->{filename} =~ m/\.(a?png|gif|jpe?g|svg|bmp|ico)$/ ? 1 : 0;
    $file->{data} = decode_base64($file->{data});

    my $bins = $self->{+BINARIES} //= {};
    $bins->{$uuid} = $file;

    return $uuid;
}

sub _process_event {
    my $self = shift;
    my ($event, $f, %params) = @_;
    my $job = $params{job};

    my $harness = $f->{harness} // {};
    my $trace   = $f->{trace}   // {};

    my $e_id   = $harness->{event_id} // $event->{event_id} // die "No event id!";
    my $nested = $f->{hubs}->[0]->{nested} || 0;

    my $fail = causes_fail($f) ? 1 : 0;

    my $e = {
        $self->_event_flags($f, $fail),
        event_id   => $e_id,
        nested     => $nested,
        trace_id   => $trace->{uuid},
        job_key    => $job->{job_key},
        event_ord  => $job->{event_ord}++,
        stamp      => $self->format_stamp($harness->{stamp} || $event->{stamp} || $params{stamp}),
        has_binary => [$self->_add_binaries($f, $e_id)],
    };

    my $orphan = $nested ? 1 : 0;
    if (my $p = $params{parent_id}) {
        $e->{parent_id} ||= $p;
        $orphan = 0;
    }

    if ($orphan) {
        $self->clean($f);

        if ($f->{parent} && $f->{parent}->{children}) {
            $f->{parent}->{children} = "Removed";
        }

        $e->{orphan}      = encode_json($f);
        $e->{orphan_line} = $params{line} if $params{line};
    }
    else {
        if (my $fields = $f->{run_fields}) {
            $self->add_run_fields($fields);
        }

        if (my $job_coverage = $f->{job_coverage}) {
            $self->add_job_coverage($job, $job_coverage);
            $f->{job_coverage} = "Removed, used to populate the job_coverage table";
        }

        if (my $run_coverage = $f->{run_coverage}) {
            $f->{run_coverage} = "Removed, used to populate the run_coverage table";
            $self->add_run_coverage($run_coverage);
        }

        if ($f->{parent} && $f->{parent}->{children}) {
            $self->process_event({}, $_, job => $job, parent_id => $e_id, line => $params{line}) for @{$f->{parent}->{children}};
            $f->{parent}->{children} = "Removed, used to populate events table";

            $self->add_subtest_duration($job, $e, $f) unless $nested;
        }

        unless ($nested) {
            my $fields = $job->{fields};
            $self->_set_job_fields($job, fail_count => $fields->{fail_count} + 1, fail => 1) if $fail;
            $self->_set_job_fields($job, pass_count => $fields->{pass_count} + 1) if $f->{assert} && !$fail;

            $self->update_other($job, $f) if $e->{is_harness};
        }

        $self->clean($f);
        $e->{facets}      = encode_json($f);
        $e->{facets_line} = $params{line} if $params{line};
    }

    return $e;
}

sub _add_binaries {
    my $self = shift;
    my ($f, $e_id) = @_;

    my @ids;
    for my $file (@{$f->{binary} // []}) {
        my $data = delete $file->{data};
        $file->{data} = 'removed';
        push @ids => $self->add_binary(event_id => $e_id, filename => $file->{filename}, description => $file->{details}, data => $data, is_image => $file->{is_image});
    }

    return @ids;
}

sub _event_flags {
    my $self = shift;
    my ($f, $fail) = @_;

    my $is_diag = $fail;
    $is_diag ||= 1 if $f->{errors} && @{$f->{errors}};
    $is_diag ||= 1 if $f->{assert} && !($f->{assert}->{pass} || $f->{amnesty});
    $is_diag ||= 1 if $f->{info}   && first { $_->{debug} || $_->{important} } @{$f->{info}};

    return (
        is_diag    => $is_diag // 0,
        is_harness => (first { substr($_, 0, 8) eq 'harness_' } keys %$f)       ? 1 : 0,
        is_time    => ($f->{harness_job_end} && $f->{harness_job_end}->{times}) ? 1 : 0,
        is_subtest => $f->{parent}                                              ? 1 : 0,
    );
}

sub add_subtest_duration {
    my $self = shift;
    my ($job, $e, $f) = @_;

    return if $f->{hubs}->[0]->{nested};

    my $parent = $f->{parent}       // return;
    my $assert = $f->{assert}       // return;
    my $st     = $assert->{details} // return;
    return if is_invalid_subtest_name($st);

    my $start    = $parent->{start_stamp} // return;
    my $stop     = $parent->{stop_stamp}  // return;
    my $duration = $stop - $start;

    push @{$job->{reporting}} => {
        duration => $duration,
        subtest  => $st,
        event_id => $e->{event_id},
        abort    => 0,
        retry    => 0,
        $assert->{pass} ? (pass => 1, fail => 0) : (fail => 1, pass => 0),
    };
}

sub add_job_coverage {
    my $self = shift;
    my ($job, $job_coverage) = @_;

    my $job_id  = $job->{job_id};
    my $job_try = $job->{job_try} // 0;

    # Do not add coverage if a retry has already started. Events could be out of order.
    return if $self->{+JOBS}->{$job_id}->{$job_try + 1};
    return if $self->{+UNCOVER} && $self->{+UNCOVER}->{$job->{job_key}};

    my $test = $job_coverage->{test} // $self->_test_file_name($job->{fields}->{test_file_id});

    my $test_id    = $self->get_test_file_id($test) or confess("Could not get test id (for '" . ($test // 'undef') . "')");
    my $manager_id = $self->get_coverage_manager_id($job_coverage->{manager});
    my $job_key    = $job->{job_key};

    for my $source (keys %{$job_coverage->{files}}) {
        my $subs      = $job_coverage->{files}->{$source};
        my $source_id = $self->get_source_file_id($source);

        for my $sub (keys %$subs) {
            $self->_add_coverage(
                job_key             => $job_key,
                test_file_id        => $test_id,
                source_file_id      => $source_id,
                source_sub_id       => $self->get_source_sub_id($sub),
                coverage_manager_id => $manager_id,
                meta                => $subs->{$sub},
            );
        }
    }

    $self->flush_coverage;
}

sub _test_file_name {
    my $self = shift;
    my ($id) = @_;

    return undef unless $id;

    # A job's test_file_id comes from get_test_file_id(), which caches the name by id.
    return $self->{+ID_CACHE}->{test_files}->{test_file_id}->{$id};
}

sub add_run_coverage {
    my $self = shift;
    my ($run_coverage) = @_;

    my $files = $run_coverage->{files};
    my $meta  = $run_coverage->{testmeta};

    my (%test_ids, %manager_ids);

    for my $source (keys %$files) {
        my $subs      = $files->{$source};
        my $source_id = $self->get_source_file_id($source);

        for my $sub (keys %$subs) {
            my $tests  = $subs->{$sub};
            my $sub_id = $self->get_source_sub_id($sub);

            for my $test (keys %$tests) {
                my $test_id = $test_ids{$test} //= $self->get_test_file_id($test) or confess("Could not get test id (for '$test')");

                my $manager_id;
                if (defined(my $manager = $meta->{$test}->{manager})) {
                    $manager_id = $manager_ids{$manager} //= $self->get_coverage_manager_id($manager);
                }

                $self->_add_coverage(
                    test_file_id        => $test_id,
                    source_file_id      => $source_id,
                    source_sub_id       => $sub_id,
                    coverage_manager_id => $manager_id,
                    meta                => $tests->{$test},
                );
            }
        }
    }

    $self->flush_coverage;
}

# This runs once per coverage row, and there can be hundreds of thousands in
# one job, so the ids arrive resolved.
sub _add_coverage {
    my $self   = shift;
    my %params = @_;

    my $manager_id = $params{coverage_manager_id};
    my $meta       = $manager_id ? encode_json($params{meta}) : undef;

    my $coverage = $self->{+COVERAGE} //= [];

    push @$coverage => {
        coverage_id         => gen_uuid(),
        run_id              => $self->{+RUN_ID},
        test_file_id        => $params{test_file_id},
        source_file_id      => $params{source_file_id},
        source_sub_id       => $params{source_sub_id},
        coverage_manager_id => $manager_id,
        metadata            => $meta,
        job_key             => $params{job_key},
    };
}

sub flush_coverage {
    my $self = shift;

    my $coverage = $self->{+COVERAGE} or return;
    return unless @$coverage;

    unless ($self->{+HAS_COVERAGE}) {
        $self->update_run({has_coverage => 1});
        $self->{+HAS_COVERAGE} = 1;
    }

    $self->insert_bulk(coverage => $coverage);

    @$coverage = ();

    return;
}

# Another importer may insert the same name at the same time, find_or_insert()
# then finds the row it wrote.
sub _get_id {
    my $self = shift;
    my ($table, $id_field, $field, $value) = @_;

    return undef unless $value;

    my $cache = $self->{+ID_CACHE}->{$table}->{$field} //= {};
    return $cache->{$value} if $cache->{$value};

    my $row;
    $self->retry_on_disconnect("find or insert '$table'" => sub { $row = $self->orm->find_or_insert($table => {$field => $value}, by => [$field]) });

    my $id = $row->field($id_field);
    $self->{+ID_CACHE}->{$table}->{$id_field}->{$id} = $value;
    return $cache->{$value} = $id;
}

sub get_test_file_id {
    my $self = shift;
    my ($file) = @_;

    return $self->_get_id(test_files => 'test_file_id', filename => $file);
}

sub get_source_file_id {
    my $self = shift;
    my ($file) = @_;

    return $self->_get_id(source_files => 'source_file_id', filename => $file) // die "Could not get source id";
}

sub get_source_sub_id {
    my $self = shift;
    my ($sub) = @_;

    return $self->_get_id(source_subs => 'source_sub_id', subname => $sub) // die "Could not get sub id";
}

sub get_coverage_manager_id {
    my $self = shift;
    my ($package) = @_;

    return $self->_get_id(coverage_manager => 'coverage_manager_id', package => $package);
}

sub add_run_fields {
    my $self = shift;
    my ($fields) = @_;

    return $self->_add_fields(
        fields    => $fields,
        table     => 'run_fields',
        key_field => 'run_field_id',
        attrs     => {run_id => $self->{+RUN_ID}},
    );
}

sub add_job_fields {
    my $self = shift;
    my ($job, $fields) = @_;

    return $self->_add_fields(
        fields    => $fields,
        table     => 'job_fields',
        key_field => 'job_field_id',
        attrs     => {job_key => $job->{job_key}},
    );
}

sub _add_fields {
    my $self   = shift;
    my %params = @_;

    my $fields    = $params{fields};
    my $table     = $params{table};
    my $key_field = $params{key_field};
    my $attrs     = $params{attrs} // {};

    my @add;
    for my $field (@$fields) {
        my $id  = gen_uuid();
        my $new = {%$attrs, $key_field => $id};

        $new->{name}    = $field->{name}    || 'unknown';
        $new->{details} = $field->{details} || $new->{name};
        $new->{raw}     = $field->{raw}               if $field->{raw};
        $new->{link}    = $field->{link}              if $field->{link};
        $new->{data}    = encode_json($field->{data}) if $field->{data};

        push @add => $new;

        # Replace the item in the $fields array with the id
        $field = $id;
    }

    $self->insert_bulk($table => \@add);
}

sub clean_output {
    my $self = shift;
    my ($text) = @_;

    return undef unless defined $text;
    $text =~ s/^T2-HARNESS-ESYNC: \d+\n//gm;
    chomp($text);

    return undef unless length($text);
    return $text;
}

# These empty the caller's variable through $_[1] when nothing is left in it.
sub clean {
    my $self = shift;
    my ($s) = @_;
    return 0 unless defined $s;
    my $r = ref($_[0]) or return 1;
    if    ($r eq 'HASH')  { return $self->clean_hash(@_) }
    elsif ($r eq 'ARRAY') { return $self->clean_array(@_) }
    return 1;
}

sub clean_hash {
    my $self = shift;
    my ($s)  = @_;
    my $vals = 0;

    for my $key (keys %$s) {
        my $v = $self->clean($s->{$key});
        if   ($v) { $vals++ }
        else      { delete $s->{$key} }
    }

    $_[0] = undef unless $vals;

    return $vals;
}

sub clean_array {
    my $self = shift;
    my ($s) = @_;

    @$s = grep { $self->clean($_) } @$s;

    return @$s if @$s;

    $_[0] = undef;
    return 0;
}

sub update_other {
    my $self = shift;
    my ($job, $f) = @_;

    if (my $run_data = $f->{harness_run}) {
        my %changes;
        my $settings = $run_data->{settings} //= $f->{harness_settings};

        if (my $j = $settings->{runner}->{job_count}) {
            $changes{concurrency} = $j;
        }

        $self->clean($run_data);
        $changes{parameters} = $run_data;
        $self->update_run(\%changes);

        if (my $fields = $run_data->{harness_run_fields} // $run_data->{fields}) {
            $self->add_run_fields($fields);
        }
    }

    my %cols = %{$job->{fields}};

    # Handle job events
    if (my $job_data = $f->{harness_job}) {
        $cols{name} ||= $job_data->{job_name};
        $self->clean($job_data);
        $cols{parameters} = encode_json($job_data);
        $f->{harness_job} = "Removed, see job with job_key $cols{job_key}";
    }
    if (my $job_exit = $f->{harness_job_exit}) {
        $cols{exit_code} = $job_exit->{exit};

        if ($job_exit->{retry} && $job_exit->{retry} eq 'will-retry') {
            $cols{retry} = 1;
            $self->{+RETRIED}++;
            $self->{+FAILED}--;
        }
        else {
            $cols{retry} = 0;
        }

        $cols{stderr} = $self->clean_output(delete $job_exit->{stderr});
        $cols{stdout} = $self->clean_output(delete $job_exit->{stdout});
    }
    if (my $job_start = $f->{harness_job_start}) {
        $cols{test_file_id} ||= $self->get_test_file_id($job_start->{rel_file}) if $job_start->{rel_file};
        $cols{test_file_id} ||= $self->get_test_file_id($job_start->{file});
        $cols{start} = $self->format_stamp($job_start->{stamp});
    }
    if (my $job_launch = $f->{harness_job_launch}) {
        $cols{status} = 'running';

        $cols{test_file_id} ||= $self->get_test_file_id($job_launch->{file});
        $cols{launch} = $self->format_stamp($job_launch->{stamp});
    }
    if (my $job_end = $f->{harness_job_end}) {
        $cols{fail} ||= $job_end->{fail} ? 1 : 0;
        $cols{ended} = $self->format_stamp($job_end->{stamp});

        $cols{fail} ? $self->{+FAILED}++ : $self->{+PASSED}++;

        # All done
        $job->{done} = 1;
        $cols{status} = 'complete';

        if ($job_end->{rel_file} && $job_end->{times} && $job_end->{times}->{totals} && $job_end->{times}->{totals}->{total}) {
            $cols{test_file_id} ||= $self->get_test_file_id($job_end->{rel_file});

            if (my $duration = $job_end->{times}->{totals}->{total}) {
                $job->{duration} = $duration;
                $cols{duration} = $duration;
            }
        }
    }
    if (my $job_fields = $f->{harness_job_fields}) {
        $self->add_job_fields($job, $job_fields);
    }

    # Job times are stored to the second. MySQL would otherwise round the
    # fraction away and PostgreSQL would keep it.
    $cols{$_} && $cols{$_}->truncate(to => 'second') for qw/start launch ended/;

    $self->_set_job_fields($job, %cols);

    return;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::RunProcessor - Write the events of a yath run into the UI database.

=head1 DESCRIPTION

Turns yath log events into rows of a run: jobs, events, binaries, fields,
coverage, and reporting. The importer and the yathui-db renderer use it.

=head1 SYNOPSIS

    use Test2::Harness::UI::RunProcessor;

    my $processor = Test2::Harness::UI::RunProcessor->new(
        config => $config,
        run    => $orm->find(runs => $run_id),
    );

    $processor->start;
    $processor->process_event($_) for @events;    # decoded lines of a yath log

    my $status = $processor->finish;    # {status => 'complete', passed => 12, failed => 0, ...}

=head1 ATTRIBUTES AND METHODS

=over 4

=item $processor = Test2::Harness::UI::RunProcessor->new(config => $config, run => $run, %OPTS)

=item $processor = Test2::Harness::UI::RunProcessor->new(config => $config, run_id => $id, mode => $mode, user_id => $uid, project_id => $pid, %OPTS)

Processes events into an existing run, or inserts the run first. Either way it
sets the run's status to C<pending>, unless an existing run is C<running>.

B<Arguments:>

=over 4

=item * config => $config - Required: A L<Test2::Harness::UI::Config>.

=item * run => $run - Required unless C<run_id> is given: A row of the runs table.

=item * run_id => $id - Required unless C<run> is given: The id of the run to insert, with C<mode>, C<user_id>, and C<project_id>.

=item * interval => $seconds - Optional: Write buffered rows at least this often.

=item * disconnect_retry => $n - Optional: Attempts at a write that fails because the connection was lost. Default 15.

=back

=item $processor->start

Sets the run's status to C<running>. C<process_event()> calls it if you have
not.

=item $processor->process_event($event)

=item $processor->process_event($event, $facets, line => $n)

Adds one event to the run, and writes rows as the run's buffering mode says.
C<$facets> defaults to C<< $event->{facet_data} >>. C<line> is the event's
line number in the log, kept with the rows it produces.

=item $status = $processor->finish

=item $status = $processor->finish(@errors)

Writes what is still buffered, records the run's duration, and sets its final
status. Returns the fields written to the run as a hashref. If given errors,
the status is C<broken> with the errors joined as C<error>.

=item $processor->set_signal($name)

Marks the run as interrupted, so C<finish()> sets its status to C<canceled>.

=item $orm = $processor->orm

Returns the L<Test2::Harness::UI::ORM> from the config.

=item $uid = $processor->user_id

=item $pid = $processor->project_id

Return the run's user id and project id.

=item $processor->update_run(\%changes)

Updates the run's row with these field values.

=item $job = $processor->get_job(job_id => $id, job_try => $n, queue => \%queued)

Returns the hashref the processor keeps for this job and try, inserting the
job's row the first time. With no C<job_id>, or 0, it returns the job that
holds the harness's own output. For a retry, it deletes the coverage of the
job's earlier tries.

=item $reason = $processor->flush(job => $job)

=item $reason = $processor->flush(job => $job, force => 1, is_diag => $bool)

Writes the job's changes and the buffered events and reporting rows, if the
run's buffering mode, the interval, or the job's changes call for it. Returns
why it wrote, or an empty string if it did not.

=item $processor->flush_all

Marks every open job as ended and writes everything buffered. C<finish()>
calls it.

=item $processor->flush_events

=item $processor->flush_reporting

=item $processor->flush_coverage

Write the buffered event rows (with their binaries), reporting rows, and
coverage rows.

=item $processor->insert_bulk($table, \@rows)

Inserts the rows as multi-row INSERT statements, in one transaction. If a row
is already there, it inserts the others and skips the duplicates.

B<NOTES:>

=over 4

=item 1.

If a row lacks a field another row has, that field is written as NULL.

=item 2.

Do not call it inside a transaction. After a duplicate it inserts the rows
again with autocommit, and if another error stops it then, the rows written
before the error stay.

=back

=item $processor->retry_on_disconnect($description, sub { ... })

Runs the callback. If it dies because the connection was lost, this connects
again and runs it again, up to C<disconnect_retry> times. Dies with an error
naming C<$description> if the callback still fails, or fails for another
reason.

=item $processor->reconnect

Replaces the ORM's connection, trying up to 10 times a second apart. It warns
on each failure and returns without dying.

=item $text = $processor->trim_error($message, $error)

Returns C<$message> followed by C<$error>, with a long error cut to its first
and last lines unless the C<TEST2_HARNESS_IMPORT_VERBOSE> environment variable
is set.

=item $dt = $processor->format_stamp($epoch)

Returns the epoch time as a L<DateTime> in UTC, or undef if
C<$epoch> is false. It also tracks the earliest and latest stamps for the
run's duration.

=item $binary_id = $processor->add_binary(event_id => $id, filename => $name, data => $base64, %OPTS)

Buffers a binary to write with its event, and returns its id. C<data> is
base64 encoded. C<description> and C<is_image> are optional.

=item $processor->add_subtest_duration($job, $event_row, $facets)

Buffers a reporting row for the duration of the subtest in C<$facets>.

=item $processor->add_job_coverage($job, $job_coverage)

=item $processor->add_run_coverage($run_coverage)

Write the coverage rows of a C<job_coverage> or C<run_coverage> facet.

=item $id = $processor->get_test_file_id($filename)

=item $id = $processor->get_source_file_id($filename)

=item $id = $processor->get_source_sub_id($subname)

=item $id = $processor->get_coverage_manager_id($package)

Return the id of the row with this name, inserting the row if there is none.
The ids are cached.

=item $processor->add_run_fields(\@fields)

=item $processor->add_job_fields($job, \@fields)

Insert field rows for the run or the job. Each item of C<@fields> is replaced
with the id of its new row.

=item $processor->update_other($job, $facets)

Applies the run and job facets of a harness event to the run and the job.

=item $text = $processor->clean_output($text)

Returns process output without yath's sync lines and trailing newline, or
undef if nothing is left.

=item $bool = $processor->clean($data)

=item $bool = $processor->clean_hash(\%data)

=item $bool = $processor->clean_array(\@data)

Remove empty values from a nested structure in place. Return true if anything
is left. If nothing is, they set the variable passed in to undef.

=back

=head1 SOURCE

The source code repository for Test2-Harness-UI can be found at
L<https://github.com/Test-More/Test2-Harness-UI/>.

=head1 MAINTAINERS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 AUTHORS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 COPYRIGHT

Copyright Chad Granum E<lt>exodist7@gmail.comE<gt>.

This program is free software; you can redistribute it and/or
modify it under the same terms as Perl itself.

See L<https://dev.perl.org/licenses/>

=cut
