package Test2::Harness::UI::ORM::Table::Run;
use strict;
use warnings;

our $VERSION = '0.001001';

use DBIx::QuickORM::DSL qw/:table :row/;

table runs => sub {
    type $_ => 'UUID' for qw/run_id user_id project_id log_file_id/;
    type $_ => 'JSON' for qw/parameters/;

    schema {
        column run_id       => sub { type 'UUID';         primary_key };
        column run_ord      => sub { db_type 'bigint';    unique;   identity };
        column user_id      => sub { type 'UUID';         not_null; references 'users' };
        column status       => sub { enum 'queue_status'; not_null; default 'pending' };
        column worker_id    => sub { db_type 'text' };
        column error        => sub { db_type 'text' };
        column project_id   => sub { type 'UUID';         not_null; references 'projects' };
        column pinned       => sub { db_type 'boolean';   not_null; default \'FALSE' };
        column has_coverage => sub { db_type 'boolean';   not_null; default \'FALSE' };
        column added        => sub { db_type 'timestamp'; not_null; default \'CURRENT_TIMESTAMP' };
        column duration     => sub { db_type 'text' };
        column mode         => sub { enum 'run_modes';     not_null; default 'qvfd' };
        column buffer       => sub { enum 'run_buffering'; not_null; default 'job' };
        column log_file_id  => sub { type 'UUID';          references 'log_files' };
        column passed       => sub { db_type 'integer' };
        column failed       => sub { db_type 'integer' };
        column retried      => sub { db_type 'integer' };
        column concurrency  => sub { db_type 'integer' };
        column parameters   => sub { type 'JSON' };

        add_index 'status'                             => {name => 'run_status'};
        add_index ['user_id', 'run_ord']               => {name => 'run_user_ord'};
        add_index ['pinned', 'run_ord']                => {name => 'run_pinned_ord'};
        add_index 'added'                              => {name => 'run_added'};
        add_index ['project_id', 'run_ord']            => {name => 'run_project_ord'};
        add_index ['project_id', 'added']              => {name => 'run_project_added'};
        add_index ['project_id', 'user_id', 'run_ord'] => {name => 'run_project_user_ord'};

        table_options any_mysql => 'ROW_FORMAT=COMPRESSED';
    };
};

row {
    parent 'Test2::Harness::UI::ORM::Row';
};

no DBIx::QuickORM::DSL;

use IO::Compress::Gzip qw/gzip $GzipError/;
use IO::Uncompress::Gunzip qw/gunzip $GunzipError/;
use Test2::Harness::Util::JSON qw/encode_canon_json/;

# A coverage_data() page reads about this many rows. A page holds whole test files, so it can read more.
use constant COVERAGE_PAGE_ROWS => 10_000;

# A saved coverage export is gzipped in chunks of about this many bytes of JSON lines.
use constant COVERAGE_EXPORT_CHUNK => 1024 * 1024;

my %COMPLETE_STATUS = (complete => 1, failed => 1, canceled => 1, broken => 1);

my %COVERAGE_NAMES = (
    test_file_id        => ['test_files',       'filename'],
    source_file_id      => ['source_files',     'filename'],
    source_sub_id       => ['source_subs',      'subname'],
    coverage_manager_id => ['coverage_manager', 'package'],
);
my @SHORT_FIELDS = qw/run_field_id run_id name details raw link/;

sub complete { $COMPLETE_STATUS{$_[0]->field('status')} // 0 }

sub short_run_fields {
    my $self = shift;
    return $self->_short_fields_by_run([$self->field('run_id')])->{$self->field('run_id')} // [];
}

sub TO_JSON { $_[0]->batch_json([$_[0]])->[0] }

# Renders many runs with one query each for their users, projects, and fields.
sub batch_json {
    my $class = shift;
    my ($runs, %params) = @_;

    return [] unless @$runs;

    my $orm = $runs->[0]->orm;

    my %ids;
    for my $run (@$runs) {
        my ($run_id, $user_id, $project_id) = $run->fields(qw/run_id user_id project_id/);
        $ids{runs}{$run_id}         = 1;
        $ids{users}{$user_id}       = 1;
        $ids{projects}{$project_id} = 1;
    }

    my %users    = map { $_->field('user_id')    => $_->field('username') } $orm->handle('users')->where({user_id => {-in => [keys %{$ids{users}}]}})->fields(['username'])->all;
    my %projects = map { $_->field('project_id') => $_->field('name') } $orm->handle('projects')->where({project_id => {-in => [keys %{$ids{projects}}]}})->fields(['name'])->all;
    my $fields   = $class->_short_fields_by_run([keys %{$ids{runs}}], $orm);

    return [
        map {
            my $run = $_;
            my $out = $run->SUPER::TO_JSON();
            $out->{user}    = $users{$out->{user_id}};
            $out->{project} = $projects{$out->{project_id}};
            $out->{fields}  = $fields->{$out->{run_id}} // [];
            $out->{$_}      = undef for @{$params{null_fields} // []};
            $out;
        } @$runs
    ];
}

sub normalize_to_mode {
    my $self   = shift;
    my %params = @_;

    my $mode = $params{mode};
    if ($mode) { $self->update({mode => $mode}) }
    else       { $mode = $self->field('mode') }

    $_->normalize_to_mode(mode => $mode) for $self->follow_fk('jobs')->all;
}

sub expanded_coverages {
    my $self = shift;
    my ($query) = @_;

    my $pick_me = {'coverage.run_id' => $self->field('run_id')};
    $query = $query ? {-and => [$query, $pick_me]} : $pick_me;

    return $self->orm->handle('coverage')->join('test_files', as => 'test_file')->join('source_files', as => 'source_file')->join('source_subs', as => 'source_sub')->left_join('coverage_manager')->where($query)->order_by([map { "coverage.$_" } qw/test_file_id source_file_id source_sub_id/]);
}

sub coverage_data {
    my $self   = shift;
    my %params = @_;

    my $coverage = $self->orm->handle('coverage')->where({run_id => $self->field('run_id')});

    # Pages of whole test files, found through the unique key's (run_id, test_file_id) prefix.
    my @pages = ([]);
    my $size  = 0;
    for my $test ($coverage->group_by('test_file_id')->order_by('test_file_id')->fields({test_file_id => 'test_file_id', rows => [count => '*']})->all) {
        if ($size >= COVERAGE_PAGE_ROWS) {
            push @pages => [];
            $size = 0;
        }
        push @{$pages[-1]} => $test->field('test_file_id');
        $size += $test->field('rows');
    }

    my (%names, @queue);
    my $iterator = sub {
        until (@queue) {
            my $page = shift(@pages) // return undef;
            push @queue => $self->_coverage_page($coverage, $page, \%names) if @$page;
        }
        return shift @queue;
    };

    return $iterator if $params{iterator};

    my @out;
    while (my $item = $iterator->()) {
        push @out => $item;
    }

    return @out;
}

sub coverage_jsonl {
    my $self = shift;

    return $self->_coverage_lines unless $self->orm->has_coverage_exports;

    # A saved export is sent only while the run has coverage. The coverage delete clears has_coverage first.
    if ($self->field('has_coverage')) {
        my $saved = $self->_saved_coverage_jsonl;
        return $saved if $saved;
    }

    return $self->_coverage_lines(save => 1);
}

sub build_coverage_export {
    my $self = shift;

    return unless $self->orm->has_coverage_exports;
    return unless $self->field('status') eq 'complete';
    return if $self->_coverage_export_chunks;

    my $next = $self->_coverage_lines(save => 1);
    1 while defined $next->();

    return;
}

sub delete_coverage_export {
    my $self = shift;

    my $orm = $self->orm;
    $orm->handle('coverage_exports')->where({run_id => $self->field('run_id')})->delete if $orm->has_coverage_exports;

    return;
}

sub rerun_data {
    my $self = shift;

    my @rows = $self->orm->handle('jobs')->join('test_files')->where({'jobs.run_id' => $self->field('run_id')})->fields({
        job_try  => 'jobs.job_try',
        ended    => 'jobs.ended',
        fail     => 'jobs.fail',
        filename => 'test_files.filename',
    })->order_by('test_files.filename')->all;

    my $data = {};
    for my $job (@rows) {
        my $name = $job->field('filename') || next;

        my $row = $data->{$name} //= {};

        $row->{retry}++ if $job->field('job_try') > 0;

        next unless $job->field('ended');
        $row->{end}++;
        $row->{$job->field('fail') ? 'fail' : 'pass'}++;
    }

    return $data;
}

# Ordered by name, with the id breaking ties, so the order never depends on the query plan.
sub _short_fields_by_run {
    my $self = shift;
    my ($run_ids, $orm) = @_;

    $orm //= $self->orm;

    my %out;
    for my $row ($orm->handle('run_fields')->where({run_id => {-in => $run_ids}})->fields({(map { $_ => $_ } @SHORT_FIELDS), has_data => \'data IS NOT NULL'})->order_by([qw/name run_field_id/])->all) {
        my %data = map { $_ => $row->field($_) } @SHORT_FIELDS;
        $data{data} = $row->field('has_data') ? \'1' : \'0';
        push @{$out{$data{run_id}}} => \%data;
    }

    return \%out;
}

# Encodes coverage_data() as JSON lines. With save, it also gzips them in chunks in memory, and after the last line
# saves the chunks if the run is complete and still has coverage, and no other build saved them first.
sub _coverage_lines {
    my $self   = shift;
    my %params = @_;

    my $next = $self->coverage_data(iterator => 1);
    my $save = $params{save} && $self->field('status') eq 'complete';
    my ($buffer, @chunks) = ('');

    return sub {
        my $item = $next->();
        if ($item) {
            my $line = encode_canon_json($item) . "\n";
            $buffer .= $line if $save;
            push @chunks => $self->_gzip_coverage(\$buffer) if $save && length($buffer) >= COVERAGE_EXPORT_CHUNK;
            return $line;
        }

        if ($save) {
            $save = 0;
            push @chunks => $self->_gzip_coverage(\$buffer) if length $buffer;
            $self->_store_coverage_export(\@chunks);
        }

        return undef;
    };
}

sub _gzip_coverage {
    my $self = shift;
    my ($buffer) = @_;

    gzip($buffer => \my $data) or die "Could not gzip the coverage export: $GzipError";
    $$buffer = '';

    return $data;
}

# Saves the chunks in one transaction, so a reader finds all of them or none. If another build saved them first, its
# chunks are the same and these are dropped. The client already has its lines, so a failure only warns.
sub _store_coverage_export {
    my $self = shift;
    my ($chunks) = @_;

    my $orm    = $self->orm;
    my $run_id = $self->field('run_id');

    my $ok = eval {
        $orm->txn(sub {
            # If a delete clears has_coverage after this read, these chunks still commit, but no later request
            # sends them, since readers check has_coverage.
            return unless $orm->handle('runs')->where({run_id => $run_id})->fields(['run_id', 'has_coverage'])->bare->one->{has_coverage};

            # An empty export is one empty chunk, so that it counts as saved.
            my @data = @$chunks ? @$chunks : ($self->_gzip_coverage(\(my $empty = '')));
            my $ord  = 0;
            $orm->insert_many(coverage_exports => [map { {run_id => $run_id, chunk_ord => ++$ord, data => $_} } @data], savepoint => 0);
        });
        1;
    };
    return if $ok;

    # If chunks are there now, another build saved first. If even counting them fails, warn.
    my $err   = $@;
    my $saved = eval { $self->_coverage_export_chunks };
    warn "Could not save the coverage export of run $run_id:\n$err" unless $saved;

    return;
}

sub _coverage_export_chunks { $_[0]->orm->handle('coverage_exports')->where({run_id => $_[0]->field('run_id')})->count }

sub _saved_coverage_jsonl {
    my $self = shift;

    my $chunks = $self->_coverage_export_chunks or return undef;
    my $run_id = $self->field('run_id');
    my $rows   = $self->orm->handle('coverage_exports')->where({run_id => $run_id});

    my $ord = 0;
    return sub {
        return undef if $ord >= $chunks;
        $ord++;

        my $chunk = $rows->and({chunk_ord => $ord})->bare->one or die "The coverage export of run $run_id lost chunk $ord while it was read\n";
        gunzip(\($chunk->{data}) => \my $out)                  or die "Could not read chunk $ord of the coverage export of run $run_id: $GunzipError";
        return $out;
    };
}

# One page of coverage_data(). Rows of one test, source file, and sub from more than one job (a retry) are merged.
sub _coverage_page {
    my $self = shift;
    my ($coverage, $test_ids, $names) = @_;

    my @rows = $coverage->and({test_file_id => $test_ids})->order_by([qw/test_file_id source_file_id source_sub_id/])->fields([qw/test_file_id source_file_id source_sub_id coverage_manager_id job_key metadata/])->all;
    $self->_coverage_names($names, \@rows);

    my @groups;
    for my $row (@rows) {
        my %item = map { $_ => $row->field($_) } qw/test_file_id source_file_id source_sub_id coverage_manager_id job_key metadata/;
        my $key  = join "\0" => @item{qw/test_file_id source_file_id source_sub_id/};

        push @groups                => {key => $key, rows => []} unless @groups && $groups[-1]->{key} eq $key;
        push @{$groups[-1]->{rows}} => \%item;
    }

    my @tests;
    for my $group (@groups) {
        # The database leaves the order of a retry's rows open, so job_key decides it.
        my @rows  = sort { ($a->{job_key} // '') cmp ($b->{job_key} // '') } @{$group->{rows}};
        my $first = $rows[0];

        my $test = $names->{test_file_id}->{$first->{test_file_id}};
        push @tests => {manager => $first->{coverage_manager_id}, data => {test => $test, aggregator => 'Test2::Harness::Log::CoverageAggregator::ByTest', files => {}}}
            unless @tests && $tests[-1]->{data}->{test} eq $test;

        my $source = $names->{source_file_id}->{$first->{source_file_id}};
        my $sub    = $names->{source_sub_id}->{$first->{source_sub_id}};
        $tests[-1]->{data}->{files}->{$source}->{$sub} = $self->_merge_coverage_metadata(\@rows);
    }

    for my $test (@tests) {
        my $manager = $test->{manager} // next;
        $test->{data}->{manager} = $names->{coverage_manager_id}->{$manager};
    }

    return map { $_->{data} } @tests;
}

# A row with no metadata reads as ['*']. A retry's metadata is the union of its rows' metadata.
sub _merge_coverage_metadata {
    my $self = shift;
    my ($rows) = @_;

    return $rows->[0]->{metadata} // ['*'] if @$rows == 1;

    my (%seen, @out);
    for my $item (map { @{$_->{metadata} // ['*']} } @$rows) {
        push @out => $item unless $seen{ref($item) ? encode_canon_json($item) : "\0$item"}++;
    }

    return \@out;
}

# Adds the names of the rows' test files, source files, subs, and managers to the cache, by id field.
sub _coverage_names {
    my $self = shift;
    my ($names, $rows) = @_;

    my $orm = $self->orm;

    for my $id_field (sort keys %COVERAGE_NAMES) {
        my ($table, $name_field) = @{$COVERAGE_NAMES{$id_field}};
        my $cache = $names->{$id_field} //= {};

        my %need = map { my $id = $_->field($id_field); (defined($id) && !exists($cache->{$id})) ? ($id => 1) : () } @$rows;
        my @ids  = keys %need;

        while (my @chunk = splice(@ids, 0, 1000)) {
            $cache->{$_->field($id_field)} = $_->field($name_field) for $orm->handle($table)->where({$id_field => \@chunk})->fields([$name_field])->all;
        }
    }
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::ORM::Table::Run - The runs table.

=head1 DESCRIPTION

A test run: one upload of a yath log, or one live yath run. Its schema is part of L<Test2::Harness::UI::ORM>.

=head1 SYNOPSIS

    my $run = $orm->find(runs => $run_id);

    my $json  = $run->TO_JSON;
    my $files = $run->rerun_data;    # {'t/a.t' => {pass => 1, end => 1}, ...}

    my $next = $run->coverage_data(iterator => 1);
    while (my $test = $next->()) { ... }

=head1 ATTRIBUTES AND METHODS

=over 4

=item $bool = $run->complete

Returns true if the run has finished: complete, failed, canceled, or broken.

=item $arrayref = $run->short_run_fields

Returns the run's fields as hashrefs without their data. Each C<data> is
C<\'1'> if the field has data, otherwise C<\'0'>.

=item $hashref = $run->TO_JSON

Returns the run as L<Test2::Harness::UI::ORM::Row> does, plus C<user> (the
user name), C<project> (the project name), and C<fields> (from
C<short_run_fields()>). C<added>, like every time field, is UTC text such as
C<2026-12-03T15:19:07Z>.

=item $arrayref = Test2::Harness::UI::ORM::Table::Run->batch_json(\@runs)

=item $arrayref = Test2::Harness::UI::ORM::Table::Run->batch_json(\@runs, null_fields => \@names)

Returns C<TO_JSON()> for each run, in order, with one query each for all
their users, projects, and fields.

    my $data = Test2::Harness::UI::ORM::Table::Run->batch_json([$orm->handle('runs')->limit(10)->all]);

    # Runs fetched without their parameters
    my @names = grep { $_ ne 'parameters' } keys %{$orm->db_map->table_ref('runs')->{fields}};
    my @runs  = $orm->handle('runs')->fields(\@names)->all;
    my $list  = Test2::Harness::UI::ORM::Table::Run->batch_json(\@runs, null_fields => ['parameters']);

B<Arguments:>

=over 4

=item * null_fields => \@names - Optional: Send these fields as null, for runs fetched without them.

=back

=item $run->normalize_to_mode(mode => $mode)

Sets the run's mode, then deletes the events that mode does not keep from
each of its jobs. With no mode, it uses the run's own.

=item $handle = $run->expanded_coverages

=item $handle = $run->expanded_coverages(\%where)

Returns a handle on the run's coverage rows, joined to their test file
(C<test_file>), source file (C<source_file>), source sub (C<source_sub>), and
C<coverage_manager>, ordered by test file, source file, and sub. Its rows are
join rows.

    my @rows = $run->expanded_coverages({'source_file.filename' => 'lib/Foo.pm'})->all;
    my $test = $rows[0]->row('test_file')->field('filename');

=item @tests = $run->coverage_data

=item $iterator = $run->coverage_data(iterator => 1)

Returns the run's coverage grouped by test: one hashref per test, with
C<test>, C<aggregator>, C<files> (source file to sub to metadata), and
C<manager> when the test has one. With C<iterator> it returns a code reference
that returns one test per call, then undef.

    {
        test       => 't/foo.t',
        aggregator => 'Test2::Harness::Log::CoverageAggregator::ByTest',
        manager    => 'My::Coverage::Manager',
        files      => {'lib/Foo.pm' => {foo => [{subtest => 'a'}], '*' => ['*']}},
    }

It reads the coverage a few test files at a time.

B<Arguments:>

=over 4

=item * iterator => $bool - Optional: Return an iterator.

=back

B<NOTES:>

=over 4

=item 1.

A sub covered with no metadata gets C<['*']>.

=item 2.

If a test, source file, and sub have rows from more than one job, as after a
retry, the metadata is the union of theirs. A job's tries share one
coverage manager, so the union runs every subtest any try covered.

=back

=item $iterator = $run->coverage_jsonl

Returns a code reference that returns the run's coverage as JSON lines, one
piece of text per call, then undef. This is what the coverage route sends:
C<coverage_data()> with each test encoded as one line.

    my $next = $run->coverage_jsonl;
    while (defined(my $text = $next->())) { print $text }

If the database has the C<coverage_exports> table and the run has coverage,
the saved lines are sent. Otherwise the lines are read from the coverage rows,
and once the last one is sent they are saved, unless another call saved them
first. See L<Test2::Harness::UI::ORM::Table::CoverageExport>.

B<NOTES:>

=over 4

=item 1.

Only a run whose status is C<complete> and that still has coverage is saved.

=item 2.

Several calls may read the coverage rows at once. Each sends its own lines,
and if several save them, only the first save is kept.

=item 3.

If saving fails, the call warns and nothing is saved, so a later call builds
the export again.

=back

=item $run->build_coverage_export

Saves the run's coverage export, as reading all of C<coverage_jsonl()> does.
It does nothing if the database has no C<coverage_exports> table, the run is
not complete, or the export is saved. The importer calls it when a run with
coverage completes.

=item $run->delete_coverage_export

Deletes the run's saved coverage export, if the database has the table.
Deleting the coverage must delete the export too.

=item $hashref = $run->rerun_data

Returns a hashref of test file name to counts: C<retry> for retried jobs,
C<end> for finished ones, and C<pass> or C<fail> for how they finished.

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
