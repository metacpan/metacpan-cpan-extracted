package Test2::Harness::UI::Sync;
use strict;
use warnings;

use Scope::Guard;
use Carp qw/croak/;
use Scalar::Util qw/blessed/;
use Test2::Harness::Util::JSON qw/encode_json decode_json/;

our $VERSION = '0.001001';

use Object::HashBase;

# Rows are written to the destination in batches of at most this many.
use constant CHUNK_SIZE => 1000;

# The JSONL key for each table's rows.
my %TYPE = (
    runs       => 'run',
    run_fields => 'run_field',
    jobs       => 'job',
    job_fields => 'job_field',
    events     => 'event',
    binaries   => 'binary',
    reporting  => 'reporting',
    coverage   => 'coverage',
);
my %TABLE = reverse %TYPE;

# The fields copied as they are. Ids of users, projects, and files are replaced by names (%NAMED), since the
# destination has its own. The destination numbers run_ord and insert_ord itself.
my %FIELDS = (
    runs       => [qw/run_id status worker_id error added duration mode buffer passed failed retried concurrency parameters has_coverage/],
    run_fields => [qw/run_field_id run_id name data details raw link/],
    jobs       => [qw/run_id job_key job_id job_try job_ord is_harness_out status parameters name fail retry exit_code launch start ended duration pass_count fail_count/],
    job_fields => [qw/job_field_id job_key name data details raw link/],
    events     => [qw/event_id job_key event_ord is_subtest is_diag is_harness is_time has_binary stamp parent_id trace_id nested facets facets_line orphan orphan_line/],
    binaries   => [qw/binary_id event_id filename description is_image data/],
    reporting  => [qw/reporting_id run_id job_try subtest duration fail pass retry abort job_key event_id/],
    coverage   => [qw/coverage_id run_id job_key metadata/],
);

# Extra values for a row that get_or_create_id() creates. An older MySQL schema has no default for users.role,
# so a server not in strict mode would make the user an admin.
my %NEW_ROW = (users => {role => 'user'});

# Each id written as a name: [id field, its table, the name field there, the name's key in the JSONL].
my %NAMED = (
    runs => [
        ['user_id',    'users',    'username', 'username'],
        ['project_id', 'projects', 'name',     'project_name'],
    ],
    jobs      => [['test_file_id', 'test_files', 'filename', 'filename']],
    reporting => [
        ['project_id',   'projects',   'name',     'project_name'],
        ['user_id',      'users',      'username', 'username'],
        ['test_file_id', 'test_files', 'filename', 'filename'],
    ],
    coverage => [
        ['test_file_id',        'test_files',       'filename', 'test_file'],
        ['source_file_id',      'source_files',     'filename', 'source_file'],
        ['source_sub_id',       'source_subs',      'subname',  'source_sub'],
        ['coverage_manager_id', 'coverage_manager', 'package',  'coverage_manager'],
    ],
);

sub table_list { qw/runs run_fields jobs job_fields events binaries reporting coverage/ }

sub run_delta {
    my $self = shift;
    my ($a, $b) = @_;

    my ($a_runs, $a_all) = $self->_delta_runs($a);
    my ($b_runs, $b_all) = $self->_delta_runs($b);

    # A run that exists on the other side in any state must not be synced,
    # otherwise we try to insert a duplicate run_id. Only the list of runs to
    # copy is filtered by status.
    my %all_a = map { ($_ => 1) } @$a_all;
    my %all_b = map { ($_ => 1) } @$b_all;
    my %map_a = map { ($_ => 1) } @$a_runs;
    my %map_b = map { ($_ => 1) } @$b_runs;

    for my $run_id (@$a_runs) {
        next if $map_b{$run_id} || !$all_b{$run_id};
        warn "Run '$run_id' is finished in database A, but is pending, running, or broken in database B, not syncing it.\n";
    }

    for my $run_id (@$b_runs) {
        next if $map_a{$run_id} || !$all_a{$run_id};
        warn "Run '$run_id' is finished in database B, but is pending, running, or broken in database A, not syncing it.\n";
    }

    return {
        missing_in_a => [grep { !$all_a{$_} } @$b_runs],
        missing_in_b => [grep { !$all_b{$_} } @$a_runs],
    };
}

sub get_runs {
    my $self = shift;
    my ($orm_or_file, %params) = @_;

    return $self->_get_orm_runs($orm_or_file, %params) if blessed($orm_or_file);
    return $self->_get_jsonl_runs($orm_or_file);
}

sub sync {
    my $self   = shift;
    my %params = @_;

    my $from_orm = $params{from_orm} or croak "Need an ORM to pull data from (from_orm)";
    my $to_orm   = $params{to_orm}   or croak "Need an ORM to push data to (to_orm)";
    my $run_ids  = $params{run_ids}  or croak "Need a list of run_id's to sync";

    my $name  = $params{name}  // "$from_orm -> $to_orm";
    my $skip  = $params{skip}  // {};
    my $cache = $params{cache} // {};
    my $debug = $params{debug} // 0;

    my ($rh, $wh);
    pipe($rh, $wh) or die "Could not open pipe: $!";
    $wh->autoflush(1);

    my $pid = fork // die "Could not fork: $!";
    unless ($pid) {
        close($wh);

        my $guard = Scope::Guard->new(sub {
            warn "Scope Leak";
            exit 255;
        });

        # The ORM gives this child a connection of its own, and leaves the parent's connections alone.
        my $ok = eval {
            $self->read_sync(
                orm     => $to_orm,
                run_ids => $run_ids,
                rh      => $rh,
                cache   => $cache,
                debug   => $debug,
            );
            1;
        };
        my $err = $@;

        $guard->dismiss();

        unless ($ok) {
            warn "[Loader] $name failed: $err";
            exit 255;
        }

        exit 0;
    }

    close($rh);

    my ($ok, $err);
    {
        # If the loader dies early our writes fail with EPIPE instead of the
        # signal killing us, so the loader's failure can still be reported.
        local $SIG{PIPE} = 'IGNORE';

        $ok = eval {
            $self->write_sync(
                orm     => $from_orm,
                run_ids => $run_ids,
                wh      => $wh,
                skip    => $skip,
                debug   => $debug,
            );
            1;
        };
        $err = $@;

        close($wh);
    }

    die "Loader exited badly" if $self->wait_on($pid => "[Loader] $name");
    die $err unless $ok;

    return;
}

sub wait_on {
    my $self = shift;
    my ($pid, $desc) = @_;

    my $check = waitpid($pid, 0);
    my $exit  = $?;
    if ($check != $pid) {
        warn "$desc waitpid failed: $check (exit: $?)";
        return $exit || 1;
    }

    return 0 unless $exit;

    if (my $sig = $exit & 127) {
        warn "$desc was killed by signal $sig\n";
    }
    else {
        warn "$desc exited badly: " . ($exit >> 8) . "\n";
    }

    return $exit;
}

sub write_sync {
    my $self   = shift;
    my %params = @_;

    my $orm     = $params{orm}     or croak "'orm' is required";
    my $run_ids = $params{run_ids} or croak "'run_ids' must be an arrayref of run ids";
    my $wh      = $params{wh}      or croak "'wh' is required and must be a writable filehandle";
    my $skip    = $params{skip}  // {};
    my $debug   = $params{debug} // 0;

    my @to_dump = map { "render_$_" } grep { !$skip->{$_} } $self->table_list;

    $wh->autoflush(1);
    STDOUT->autoflush(1);

    my $names   = {};
    my $total   = @$run_ids;
    my $counter = 0;
    for my $run_id (@$run_ids) {
        for my $meth (@to_dump) {
            for my $item ($self->$meth($orm, $run_id, $skip, $names)) {
                print $wh encode_json($item), "\n" or die "Could not write to the loader: $!";
            }
        }

        $counter++;
        print "  Dumped run $counter/$total: $run_id\n" if $debug;
    }

    return;
}

sub read_sync {
    my $self   = shift;
    my %params = @_;

    my $orm     = $params{orm}     or croak "'orm' is required";
    my $run_ids = $params{run_ids} or croak "'run_ids' must be an arrayref of run ids";
    my $rh      = $params{rh}      or croak "'rh' is required and must be a readable filehandle";
    my $cache   = $params{cache} // {};
    my $debug   = $params{debug} // 0;

    my %include = map { ($_ => 1) } @$run_ids;
    my $total   = @$run_ids;
    my $counter = 0;

    # The run being imported: its run_id and run_ord, its transaction, the rows waiting to be written, and whether it broke.
    my $run;

    my $fail = sub {
        my ($err) = @_;
        warn "Run '$run->{run_id}' could not be imported: $err";
        $run->{txn}->rollback if $run->{txn};
        $run->{broken} = 1;

        # Ids found or created for the rolled back run may have gone with it.
        %$cache = ();
    };

    my $finish = sub {
        return unless $run;

        unless ($run->{broken}) {
            # A refused commit rolls back by itself, so the transaction is gone before $fail sees it.
            my $ok = eval { $self->_flush($orm, $run); delete($run->{txn})->commit; 1 };
            $fail->($@) unless $ok;
        }

        if ($debug) {
            my $msg = $run->{broken} ? "  BROKEN run" : "Imported run";
            print "$msg $counter/$total: $run->{run_id}\n";
        }

        $run = undef;
    };

    while (my $line = <$rh>) {
        my $data = decode_json($line);

        my ($type, @bad) = keys %$data;
        die "Invalid data!" if @bad;
        my $table = $TABLE{$type} or die "Invalid data type '$type'";
        my $item  = $data->{$type};

        if ($type eq 'run') {
            $finish->();

            my $run_id = $item->{run_id};
            next unless $run_id && $include{$run_id};

            # The run may have been added to the destination after the delta
            # was calculated, never overwrite or duplicate it.
            if ($self->run_exists($orm, $run_id)) {
                warn "Run '$run_id' already exists in the destination database, skipping it.\n";
                next;
            }

            $counter++;
            $run = {run_id => $run_id, rows => [], txn => $orm->txn};
        }

        next unless $run && !$run->{broken};

        my $ok = eval { $self->_import_item($orm, $run, $table, $item, $cache); 1 };
        $fail->($@) unless $ok;
    }

    $finish->();

    return;
}

sub run_exists {
    my $self = shift;
    my ($orm, $run_id) = @_;

    return $orm->handle('runs')->where({run_id => $run_id})->count ? 1 : 0;
}

sub get_or_create_id {
    my $self = shift;
    my ($cache, $orm, $table, $field, $via_field, $via_value) = @_;

    return undef unless defined $via_value;

    return $cache->{$table}{$via_field}{$via_value}{$field} //= $orm->find_or_insert($table => {$via_field => $via_value, %{$NEW_ROW{$table} // {}}}, by => [$via_field])->field($field);
}

sub render_runs {
    my $self = shift;
    my ($orm, $run_id, $skip, $names) = @_;

    my $run = $orm->find(runs => $run_id) or die "Run '$run_id' is not in the source database";

    my $data = $self->_export($orm, runs => $run, $names);
    delete $data->{has_coverage} if $skip->{coverage};

    return {run => $data};
}

sub render_run_fields {
    my $self = shift;
    my ($orm, $run_id, $skip, $names) = @_;
    return $self->_export_rows($orm, run_fields => [$orm->handle('run_fields')->where({run_id => $run_id})->all], $names);
}

sub render_jobs {
    my $self = shift;
    my ($orm, $run_id, $skip, $names) = @_;
    return $self->_export_rows($orm, jobs => [$orm->handle('jobs')->where({run_id => $run_id})->all], $names);
}

sub render_job_fields {
    my $self = shift;
    my ($orm, $run_id, $skip, $names) = @_;
    my $h = $orm->handle('job_fields')->join('jobs')->where({'jobs.run_id' => $run_id});
    return $self->_export_joined($orm, job_fields => $h, $names);
}

sub render_events {
    my $self = shift;
    my ($orm, $run_id, $skip, $names) = @_;
    my $h = $orm->handle('events')->join('jobs')->where({'jobs.run_id' => $run_id, 'events.is_subtest' => 1});
    return $self->_export_joined($orm, events => $h, $names);
}

sub render_binaries {
    my $self = shift;
    my ($orm, $run_id, $skip, $names) = @_;
    my $h = $orm->handle('binaries')->join('events')->join('jobs', from => 'events')->where({'jobs.run_id' => $run_id, 'events.is_subtest' => 1});
    return $self->_export_joined($orm, binaries => $h, $names);
}

sub render_reporting {
    my $self = shift;
    my ($orm, $run_id, $skip, $names) = @_;
    return $self->_export_rows($orm, reporting => [$orm->handle('reporting')->where({run_id => $run_id})->all], $names);
}

sub render_coverage {
    my $self = shift;
    my ($orm, $run_id, $skip, $names) = @_;
    return $self->_export_rows($orm, coverage => [$orm->handle('coverage')->where({run_id => $run_id})->all], $names);
}

sub _delta_runs {
    my $self = shift;
    my ($in) = @_;

    return ($in, $in) if ref($in) eq 'ARRAY';

    my $runs = $self->get_runs($in);
    return ($runs, $runs) unless blessed($in);

    return ($runs, $self->get_runs($in, all => 1));
}

sub _get_jsonl_runs {
    my $self = shift;
    my ($file) = @_;

    my $runs = [];

    open(my $fh, '<', $file) or croak "Could not open file '$file' for reading: $!";
    while (my $line = <$fh>) {
        # We only care about lines that start with this, the format does not allow this to false-positive
        next unless $line =~ m/\{"run":\{.*"run_id":"([^"]+)"/;
        push @$runs => $1;
    }

    return $runs;
}

sub _get_orm_runs {
    my $self = shift;
    my ($orm, %params) = @_;

    my $runs = $orm->handle('runs')->fields(['run_id'])->order_by('added');
    $runs = $runs->where({status => {-not_in => [qw/pending running broken/]}}) unless $params{all};

    return [map { $_->field('run_id') } $runs->all];
}

sub _export_joined {
    my $self = shift;
    my ($orm, $table, $h, $names) = @_;

    my @fields = (@{$FIELDS{$table}}, map { $_->[0] } @{$NAMED{$table} // []});
    my @rows   = map { $_->row($table) } $h->fields([map { "$table.$_" } @fields])->all;

    return $self->_export_rows($orm, $table, \@rows, $names);
}

sub _export_rows {
    my $self = shift;
    my ($orm, $table, $rows, $names) = @_;

    my $type = $TYPE{$table};
    return map { +{$type => $self->_export($orm, $table, $_, $names)} } @$rows;
}

sub _export {
    my $self = shift;
    my ($orm, $table, $row, $names) = @_;

    my $data = $row->export_data($FIELDS{$table});

    for my $named (@{$NAMED{$table} // []}) {
        my ($id_field, $from, $name_field, $key) = @$named;
        my $id = $row->field($id_field);
        $data->{$key} = defined($id) ? $names->{$from}->{$id} //= $orm->find($from => $id)->field($name_field) : undef;
    }

    return $data;
}

sub _import_item {
    my $self = shift;
    my ($orm, $run, $table, $item, $cache) = @_;

    # A field missing from the item, such as has_coverage when coverage is skipped, gets its default.
    my %row = map { ($_ => $item->{$_}) } grep { exists $item->{$_} } @{$FIELDS{$table}};

    for my $named (@{$NAMED{$table} // []}) {
        my ($id_field, $from, $name_field, $key) = @$named;
        $row{$id_field} = $self->get_or_create_id($cache, $orm, $from, $id_field, $name_field, $item->{$key});
    }

    # Bytes read back from JSON may carry the UTF-8 flag, and must be sent as bytes.
    utf8::downgrade($row{data}) if $table eq 'binaries' && defined $row{data};

    if ($table eq 'runs') {
        $run->{run_ord} = $orm->insert(runs => \%row)->field('run_ord');
        return;
    }

    $row{run_ord} = $run->{run_ord} if $table eq 'reporting';

    $self->_flush($orm, $run) if @{$run->{rows}} >= CHUNK_SIZE || ($run->{table} && $run->{table} ne $table);
    $run->{table} = $table;
    push @{$run->{rows}} => \%row;

    return;
}

sub _flush {
    my $self = shift;
    my ($orm, $run) = @_;

    my $rows = $run->{rows};
    return unless @$rows;

    # A failure rolls back the whole run, so the rows need no savepoint of their own.
    $orm->insert_many($run->{table} => [@$rows], void => 1, savepoint => 0);
    @$rows = ();

    return;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Sync - Copy the summary of runs from one UI database to another.

=head1 DESCRIPTION

Keeps the run summaries of two UI databases in step, such as the databases of
two datacenters that each take their own uploads. It copies what the next
test runs and the summary views need, and leaves the full detail of a run on
the server that took its upload. The copy goes through a JSONL stream, so the
databases can be of any kind, such as PostgreSQL and MariaDB.

=head1 SYNOPSIS

    use Test2::Harness::UI::Sync;

    my $from = $source_config->orm;
    my $to   = $dest_config->orm;

    my $sync  = Test2::Harness::UI::Sync->new();
    my $delta = $sync->run_delta($from, $to);

    $sync->sync(
        from_orm => $from,
        to_orm   => $to,
        run_ids  => $delta->{missing_in_b},
        debug    => 1,    # Print a line for each run
    );

Writing a JSONL file, and loading it later:

    open(my $wh, '>', 'runs.jsonl') or die "Could not open runs.jsonl: $!";
    $sync->write_sync(orm => $from, run_ids => \@run_ids, wh => $wh);
    close($wh) or die "Could not close runs.jsonl: $!";

    open(my $rh, '<', 'runs.jsonl') or die "Could not open runs.jsonl: $!";
    $sync->read_sync(orm => $to, run_ids => $sync->get_runs('runs.jsonl'), rh => $rh);

=head1 ATTRIBUTES AND METHODS

=over 4

=item @tables = $sync->table_list()

Returns the names of the tables a sync copies, in the order it copies them.

=item $run_ids = $sync->get_runs($orm)

=item $run_ids = $sync->get_runs($orm, all => 1)

=item $run_ids = $sync->get_runs($jsonl_file)

Returns an arrayref of the run ids in a database or a JSONL file. From a
database it leaves out pending, running, and broken runs unless you pass
C<< all => 1 >>.

=item $delta = $sync->run_delta($a, $b)

Returns the finished runs that exist on only one side. C<$a> and C<$b> are each
an ORM, a JSONL file, or an arrayref of run ids.

    my $delta = $sync->run_delta($from, $to);
    # {missing_in_a => \@run_ids, missing_in_b => \@run_ids}

A run that exists on the other side in any state is never listed. If it is
finished on one side but not on the other, it gets a warning.

=item $sync->sync(from_orm => $from, to_orm => $to, run_ids => \@run_ids, %OPTS)

Copies the runs from one database to the other. A forked child loads the
destination while the parent reads the source.

B<Arguments:>

=over 4

=item * from_orm => $orm - Required: The source database.

=item * to_orm => $orm - Required: The destination database.

=item * run_ids => \@run_ids - Required: The runs to copy.

=item * name => $name - Optional: A name for this sync in warnings and errors.

=item * skip => {$table => 1} - Optional: Tables to leave out, named as C<table_list()> names them.

=item * cache => \%cache - Optional: Ids of users, projects, and file names known to be in the destination. C<sync()> loads in a forked child, so the ids it finds are not added to this hash. C<read_sync()> adds them.

=item * debug => $bool - Optional: Print a line for each run dumped and imported.

=back

B<NOTES:>

=over 4

=item 1.

Each run is imported in its own transaction. If a run fails to import, it is rolled back with a warning saying why, and the other runs are still imported.

=item 2.

If a run already exists in the destination, it is skipped with a warning.

=item 3.

If the loader fails, C<sync()> dies, and the loader warns with the reason. Both ORMs stay usable in the parent.

=back

=item $sync->write_sync(orm => $orm, run_ids => \@run_ids, wh => $fh, %OPTS)

Writes the runs to C<$fh> as JSONL. It takes C<skip> and C<debug> as C<sync()> does.

=item $sync->read_sync(orm => $orm, run_ids => \@run_ids, rh => $fh, %OPTS)

Reads JSONL from C<$fh> and imports the listed runs into the database, each in
its own transaction. It takes C<cache> and C<debug> as C<sync()> does.

=item $bool = $sync->run_exists($orm, $run_id)

Returns true if the run is in the database in any state.

=item $id = $sync->get_or_create_id($cache, $orm, $table, $id_field, $name_field, $name)

Returns the id of the row in C<$table> with that name, inserting the row if
there is none. It returns undef if C<$name> is undef. A user it inserts gets the role
C<user>.

    my $user_id = $sync->get_or_create_id({}, $orm, users => 'user_id', username => 'bob');

=back

=head1 NOTES

=over 4

=item 1.

A sync copies these rows of each run, and nothing else:

=over 4

=item * C<runs>: the run, without C<pinned>, C<log_file_id>, or C<run_ord>.

=item * C<run_fields> and C<jobs>.

=item * C<job_fields> of the run's jobs.

=item * C<events> that are subtests, and the C<binaries> of those events.

=item * C<reporting> and C<coverage>.

=back

Other events, log files, resources, and the C<sweeps> rows are not copied.

=item 2.

Users, projects, and file names are matched by name in the destination, and
created there when missing. Runs, jobs, events, and the other copied rows keep
their ids.

=item 3.

Both databases must run the same release of this module, since files written
by other releases are not read. Upgrade both ends together, or pause the sync
while they differ.

=item 4.

Each line of the JSONL holds one row, as C<{"TYPE":{...}}>. The run comes first, then the rows that belong to it.

=item 5.

Values are written as the database returned them, except UUIDs, which are strings. JSON fields are JSON text.

=item 6.

Only the fields the sync knows are read from the JSONL. Other keys are ignored.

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
