package Test2::Harness::UI::ORM::Table::Project;
use strict;
use warnings;

our $VERSION = '0.001000';

use DBIx::QuickORM::DSL qw/:table :row/;

table projects => sub {
    type $_ => 'UUID' for qw/project_id owner/;

    schema {
        column project_id => sub { type 'UUID';                                                                     primary_key };
        column name       => sub { db_type {postgresql => 'citext', any_mysql => 'varchar(128)', sqlite => 'text'}; collate {sqlite => 'NOCASE', any => undef}; not_null; unique };
        column owner      => sub { type 'UUID';                                                                     references 'users', 'user_id' };

        table_options any_mysql => 'ROW_FORMAT=COMPRESSED';
    };
};

row {
    parent 'Test2::Harness::UI::ORM::Row';
};

no DBIx::QuickORM::DSL;

use Carp qw/croak/;
use DateTime;

sub last_covered_run {
    my $self   = shift;
    my %params = @_;

    my %query = (
        status       => 'complete',
        project_id   => $self->field('project_id'),
        has_coverage => 1,
    );

    if (my $username = $params{user}) {
        my $user = $self->orm->handle('users')->where({username => $username})->first or return undef;
        $query{user_id} = $user->field('user_id');
    }

    return $self->orm->handle('runs')->where(\%query)->order_by({-desc => 'run_ord'})->one;
}

sub durations {
    my $self   = shift;
    my %params = @_;

    my $median = $params{median} || 0;
    my $short  = $params{short}  || 15;
    my $medium = $params{medium} || 30;
    my $days   = $params{days} // 7;

    croak "'days' must be a whole number above 0" unless $days =~ m/^[0-9]+\z/ && $days > 0;

    my $orm   = $self->orm;
    my %query = (
        'runs.project_id' => $self->field('project_id'),
        'runs.added'      => {'>=' => DateTime->now(time_zone => 'UTC')->subtract(days => $days)},
        'jobs.duration'   => {'!=' => undef},
    );

    if (my $username = $params{user}) {
        my $user = $orm->handle('users')->where({username => $username})->first or return {};
        $query{'runs.user_id'} = $user->field('user_id');
    }

    my $rows = $orm->handle('jobs')->join('runs')->join('test_files')->where(\%query)->group_by('test_files.filename');
    my %data = map { $_->field('filename') => $_->field('duration') } $rows->fields({filename => 'test_files.filename', duration => [max => 'jobs.duration']})->all;

    if ($median) {
        my $sorted = [sort { $data{$b} <=> $data{$a} || $a cmp $b } keys %data];
        return {lookup => \%data, sorted => $sorted};
    }

    for my $file (keys %data) {
        my $time = $data{$file};
        $data{$file} = $time < $short ? 'SHORT' : $time < $medium ? 'MEDIUM' : 'LONG';
    }

    return \%data;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::ORM::Table::Project - The projects table.

=head1 DESCRIPTION

A project: the runs of one code base, usually one distribution. Its schema is part of L<Test2::Harness::UI::ORM>.

=head1 SYNOPSIS

    my $project = $orm->handle('projects')->where({name => 'My-Dist'})->first;

    my $run   = $project->last_covered_run(user => 'bob');
    my $times = $project->durations(days => 7);    # {'t/foo.t' => 'SHORT', ...}

=head1 ATTRIBUTES AND METHODS

=over 4

=item $run = $project->last_covered_run

=item $run = $project->last_covered_run(user => $username)

Returns the project's latest complete run with coverage, by that user when
given, or undef if there is none.

=item $hashref = $project->durations(%params)

Returns the longest duration of each test file over the jobs of the
project's runs added in the last C<days> days (7 by default), as C<SHORT>,
C<MEDIUM>, or C<LONG>.
With C<median> it returns
C<< {lookup => {file => seconds}, sorted => [files, slowest first]} >>
instead.

    my $labels = $project->durations(days => 3, user => 'ci');    # {'t/foo.t' => 'LONG', ...}
    my $times  = $project->durations(median => 1);                 # {lookup => {'t/foo.t' => 42.5}, sorted => ['t/foo.t', ...]}

yath uses these to start the slowest tests first, since a slow test that
starts last holds up the end of the run. The longest time catches a test that
is slow only when it fails, and a test that got slower recently.

=over 4

=item * days => $n - Optional: Use the runs added in the last C<$n> days. The default is 7.

=item * user => $username - Optional: Only this user's runs.

=item * median => $bool - Optional: Return the longest times, not the labels.

=item * short => $seconds - Optional: Below this a file is C<SHORT>. The default is 15.

=item * medium => $seconds - Optional: Below this a file is C<MEDIUM>. The default is 30.

=back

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
