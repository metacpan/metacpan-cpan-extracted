package Test2::Harness::UI::ORM::Table::Job;
use strict;
use warnings;

our $VERSION = '0.001001';

use DBIx::QuickORM::DSL qw/:table :row/;

table jobs => sub {
    type $_ => 'UUID' for qw/job_key job_id run_id test_file_id/;
    type $_ => 'JSON' for qw/parameters/;

    schema {
        column job_key        => sub { type 'UUID';         primary_key };
        column job_id         => sub { type 'UUID';         not_null };
        column job_try        => sub { db_type 'integer';   not_null; default 0 };
        column job_ord        => sub { db_type 'bigint';    not_null };
        column run_id         => sub { type 'UUID';         not_null; references 'runs' };
        column is_harness_out => sub { db_type 'boolean';   not_null; default \'FALSE' };
        column status         => sub { enum 'queue_status'; not_null; default 'pending' };
        column parameters     => sub { type 'JSON' };
        column test_file_id   => sub { type 'UUID'; references 'test_files' };
        column name           => sub { db_type 'text' };
        column fail           => sub { db_type 'boolean' };
        column retry          => sub { db_type 'boolean' };
        column exit_code      => sub { db_type 'integer' };
        column launch         => sub { db_type 'timestamp' };
        column start          => sub { db_type 'timestamp' };
        column ended          => sub { db_type 'timestamp' };
        column duration       => sub { db_type 'double precision' };
        column pass_count     => sub { db_type 'bigint' };
        column fail_count     => sub { db_type 'bigint' };
        column stdout         => sub { db_type {any_mysql => 'longtext', any => 'text'} };
        column stderr         => sub { db_type {any_mysql => 'longtext', any => 'text'} };

        unique ['job_id', 'job_try'];
        add_index ['run_id', 'duration', 'test_file_id'] => {name => 'job_run_duration'};
        add_index 'test_file_id'                         => {name => 'job_file'};

        table_options any_mysql => 'ROW_FORMAT=COMPRESSED';
    };
};

row {
    parent 'Test2::Harness::UI::ORM::Row';
};

no DBIx::QuickORM::DSL;

use Test2::Harness::UI::Util::ImportModes qw/record_all_events mode_check/;

my %COMPLETE_STATUS = (complete => 1, failed => 1, canceled => 1, broken => 1);
my @SHORT_FIELDS    = qw/job_field_id job_key name details raw link/;
my @GLANCE_FIELDS   = qw/exit_code fail fail_count job_key job_try retry name pass_count status job_ord run_id/;

# PostgreSQL and MySQL sort an enum by its declared order, SQLite by the text. The CASE gives every database the
# declared order.
my $STATUS_ORDER;

sub status_order_sql {
    return $STATUS_ORDER //= do {
        my (undef, $values) = DBIx::QuickORM::DSL->enum_values('Test2::Harness::UI::ORM', 'queue_status', 'The job status order');
        my $i = 0;
        \join(' ', 'CASE status', (map { "WHEN '$_' THEN " . $i++ } @$values), 'END');
    };
}

# A NULL fail sorts as not failed, so every database orders it the same. fail only ever becomes true and status only
# moves forward, so a job's place in this order only ever moves up while it runs.
sub list_order {
    my $class = shift;
    return [{-desc => \'CASE WHEN fail THEN 1 ELSE 0 END'}, {-desc => $class->status_order_sql}, {-desc => [qw/job_try job_ord name/]}];
}

sub file {
    my $self = shift;
    my $id   = $self->field('test_file_id') // return undef;
    my $file = $self->orm->find(test_files => $id) or return undef;
    return $file->field('filename');
}

sub shortest_file { $_[0]->_shortest_file($_[0]->file) }
sub short_file    { $_[0]->_short_file($_[0]->file) }

sub complete { $COMPLETE_STATUS{$_[0]->field('status')} // 0 }

sub short_job_fields {
    my $self = shift;
    return $self->_short_fields_by_job([$self->field('job_key')])->{$self->field('job_key')} // [];
}

sub TO_JSON {
    my $self = shift;
    my $out  = $self->SUPER::TO_JSON();

    my $file = $self->file;
    $out->{short_file}    = $self->_short_file($file);
    $out->{shortest_file} = $self->_shortest_file($file);
    $out->{fields}        = $self->short_job_fields;

    return $out;
}

sub glance_data { $_[0]->batch_glance_data([$_[0]])->[0] }

# Renders many jobs with one query for their test files and one for their fields.
sub batch_glance_data {
    my $class = shift;
    my ($jobs) = @_;

    return [] unless @$jobs;

    my $orm = $jobs->[0]->orm;

    my %file_ids = map { my $id = $_->field('test_file_id'); defined($id) ? ($id => 1) : () } @$jobs;
    my %files    = %file_ids ? (map { $_->field('test_file_id') => $_->field('filename') } $orm->handle('test_files')->where({test_file_id => {-in => [keys %file_ids]}})->fields(['filename'])->all) : ();
    my $fields   = $class->_short_fields_by_job([map { $_->field('job_key') } @$jobs], $orm);

    return [
        map {
            my $job = $_;
            my %data;
            @data{@GLANCE_FIELDS} = $job->fields(\@GLANCE_FIELDS);
            $data{$_}             = $job->raw_field($_) for qw/fail retry/;

            my $file_id = $job->field('test_file_id');
            my $file    = defined($file_id) ? $files{$file_id} : undef;
            $data{file}          = $file;
            $data{short_file}    = $job->_short_file($file);
            $data{shortest_file} = $job->_shortest_file($file);
            $data{fields}        = $fields->{$data{job_key}} // [];

            \%data;
        } @$jobs
    ];
}

sub normalize_to_mode {
    my $self   = shift;
    my %params = @_;

    my $mode = $params{mode} // $self->follow_fk('runs')->only->field('mode');

    return if record_all_events(mode => $mode, job => $self);
    return if mode_check($mode, 'complete');

    my $events = $self->follow_fk('events');

    unless (mode_check($mode, 'summary', 'qvf')) {
        die "Unknown mode '$mode'" unless mode_check($mode, 'qvfd', 'qvfds');

        my $keep = {-or => [is_diag => 1, is_harness => 1, is_time => 1]};
        push @{$keep->{-or}} => {is_subtest => 1, nested => 0} if mode_check($mode, 'qvfds');
        $events = $events->and({-not => $keep});
    }

    # Binaries cascade with their event, but databases built before the cascade was added need this.
    my @with_binary = map { $_->field('event_id') } $events->and({has_binary => 1})->fields(['event_id'])->all;
    $self->orm->handle('binaries')->where({event_id => {-in => \@with_binary}})->delete if @with_binary;

    $events->delete;
}

sub _shortest_file {
    my $self = shift;
    my ($file) = @_;
    return undef unless $file;
    return $1 if $file =~ m{([^/]+)$};
    return $file;
}

sub _short_file {
    my $self = shift;
    my ($file) = @_;
    return undef unless $file;
    return $1 if $file =~ m{/(t2?/.*)$}i;
    return $1 if $file =~ m{([^/\\]+\.(?:t2?|pl))$}i;
    return $file;
}

# Ordered by name, with the id breaking ties, so the order never depends on the query plan.
sub _short_fields_by_job {
    my $self = shift;
    my ($job_keys, $orm) = @_;

    $orm //= $self->orm;

    my %out;
    for my $row ($orm->handle('job_fields')->where({job_key => {-in => $job_keys}})->fields({(map { $_ => $_ } @SHORT_FIELDS), has_data => \'data IS NOT NULL'})->order_by([qw/name job_field_id/])->all) {
        my %data = map { $_ => $row->field($_) } @SHORT_FIELDS;
        $data{data} = $row->field('has_data') ? \'1' : \'0';
        push @{$out{$data{job_key}}} => \%data;
    }

    return \%out;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::ORM::Table::Job - The jobs table.

=head1 DESCRIPTION

A job: one test file, or one try of it, in a run. Its schema is part of L<Test2::Harness::UI::ORM>.

=head1 SYNOPSIS

    my $job = $orm->find(jobs => $job_key);

    my $file   = $job->short_file;    # 't/foo.t'
    my $glance = $job->glance_data;

=head1 ATTRIBUTES AND METHODS

=over 4

=item $bool = $job->complete

Returns true if the job has finished: complete, failed, canceled, or broken.

=item $sql_ref = Test2::Harness::UI::ORM::Table::Job->status_order_sql

Returns literal SQL, as a scalar reference, that sorts jobs by status in the
order the C<queue_status> enum declares, on every database.

    my @jobs = $orm->handle('jobs')->order_by({-desc => Test2::Harness::UI::ORM::Table::Job->status_order_sql})->all;

=item $arrayref = Test2::Harness::UI::ORM::Table::Job->list_order

Returns the order of a run's job list, for C<order_by()>: failed jobs first,
then by status (as C<status_order_sql()> sorts it), try, job order, and name,
each descending.

    my @jobs = $orm->handle('jobs')->where({run_id => $run_id})->order_by(Test2::Harness::UI::ORM::Table::Job->list_order)->all;

=item $filename = $job->file

Returns the name of the job's test file, or undef if it has none.

=item $name = $job->shortest_file

Returns the test file name without its directories.

=item $name = $job->short_file

Returns the test file name from its F<t/> or F<t2/> directory on, or the file
name alone for any other test.

=item $arrayref = $job->short_job_fields

Returns the job's fields as hashrefs without their data. Each C<data> is
C<\'1'> if the field has data, otherwise C<\'0'>.

=item $hashref = $job->TO_JSON

Returns the job as L<Test2::Harness::UI::ORM::Row> does, plus C<short_file>,
C<shortest_file>, and C<fields> (from C<short_job_fields()>).

=item $hashref = $job->glance_data

Returns the fields the job list shows, plus C<file>, C<short_file>,
C<shortest_file>, and C<fields>.

=item $arrayref = Test2::Harness::UI::ORM::Table::Job->batch_glance_data(\@jobs)

Returns C<glance_data()> for each job, in order, with one query for all their
test files and one for all their fields.

    my $data = Test2::Harness::UI::ORM::Table::Job->batch_glance_data([$run->follow_fk('jobs')->all]);

=item $job->normalize_to_mode(mode => $mode)

Deletes the job's events, and their binaries, that the mode does not keep.
With no mode, it uses the run's.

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
