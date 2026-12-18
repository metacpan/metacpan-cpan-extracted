package Test2::Harness::UI::ORM;
use strict;
use warnings;

our $VERSION = '0.001001';

use DBIx::QuickORM::DSL ':orm';

orm {
    row_class 'Test2::Harness::UI::ORM::Row';
    tables 'Test2::Harness::UI::ORM::Table';
    autotype 'UUID', 'JSON', '+Test2::Harness::UI::ORM::Type::DateTime', 'Boolean';

    enum queue_status   => [qw/pending running complete broken canceled/];
    enum api_key_status => [qw/active disabled revoked/];
    enum run_modes      => [qw/summary qvfds qvfd qvf complete/];
    enum run_buffering  => [qw/none diag job run/];
    enum user_type      => [qw/admin user/];

    schema {
        schema_header postgresql => 'CREATE EXTENSION IF NOT EXISTS "citext"';
    };
};

no DBIx::QuickORM::DSL;

use Test2::Harness::Util qw/looks_like_uuid/;
use Test2::Harness::UI::UUID qw/uuid_lookup/;

sub has_coverage_exports { $_[0]->db_map->table_ref('coverage_exports') ? 1 : 0 }

sub vague_run_search {
    my $self   = shift;
    my %params = @_;

    my %query  = %{$params{query} // {status => 'complete'}};
    my $legacy = $params{legacy_uuid_lookup};

    my ($project, $user);

    if (my $username = $params{username}) {
        $user = $self->handle('users')->where({username => $username})->first or die "Invalid Username ($username)";
        $query{user_id} = $user->field('user_id');
    }

    if (my $project_name = $params{project_name}) {
        $project = $self->handle('projects')->where({name => $project_name})->first or die "Invalid Project ($project_name)";
        $query{project_id} = $project->field('project_id');
    }

    if (my $source = $params{source}) {
        my $is_uuid = looks_like_uuid($source);

        # A run named by its id is found whatever its status, user, or project.
        if ($is_uuid) {
            my $run = uuid_lookup($source, $legacy, sub { $self->find(runs => $_[0]) });
            return $params{list} ? $self->handle('runs')->where({run_id => $run->field('run_id')}) : $run if $run;
        }

        my $p =
            $is_uuid
            ? uuid_lookup($source, $legacy, sub { $self->find(projects => $_[0]) })
            : $self->handle('projects')->where({name => $source})->first;

        my $u =
              $p       ? undef
            : $is_uuid ? uuid_lookup($source, $legacy, sub { $self->find(users => $_[0]) })
            :            $self->handle('users')->where({username => $source})->first;

        if ($p) {
            die "Project mismatch ($source)" if $project && $project->field('project_id') ne $p->field('project_id');
            $query{project_id} = $p->field('project_id');
        }
        elsif ($u) {
            die "User mismatch ($source)" if $user && $user->field('user_id') ne $u->field('user_id');
            $query{user_id} = $u->field('user_id');
        }
        else {
            die "No UUID match in runs, users, or projects ($source)" if $is_uuid;
            die "No match for source ($source)";
        }
    }

    my $runs = $self->handle('runs')->where(\%query)->order_by($params{order_by} // {-desc => 'run_ord'});
    $runs = $runs->offset($params{idx}) if $params{idx};

    return $runs->limit($params{limit}) if $params{list} && $params{limit};
    return $runs                        if $params{list};
    return $runs->one;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::ORM - The UI's database: its tables, their schema, and their rows.

=head1 DESCRIPTION

The L<DBIx::QuickORM> ORM class for the UI. Each table has a class under
C<Test2::Harness::UI::ORM::Table::>, holding its schema and its row methods.
The SQL under F<share/schema/> is generated from these classes.

=head1 SYNOPSIS

    my $orm = $config->orm;    # a Test2::Harness::UI::ORM

    my $run  = $orm->find(runs => $run_id);
    my @jobs = $run->follow_fk('jobs')->order_by('job_ord')->all;

    my $latest = $orm->vague_run_search(project_name => 'My-Dist', username => 'bob');

Building a new database, or printing its SQL:

    my $orm = Test2::Harness::UI::ORM->new(credentials => \%credentials, build_schema => 1);

    my $sql = Test2::Harness::UI::ORM->build_sql(dialect => 'postgresql', pretty => 1);

For code written against the old DBIx::Class schema, see
L<Test2::Harness::UI::Manual::Upgrading>.

=head1 ATTRIBUTES AND METHODS

=over 4

=item $bool = $orm->has_coverage_exports

Returns true if the database has the C<coverage_exports> table. Databases
built by older releases lack it until its upgrade SQL is applied. The ORM
looks for it when it connects, so restart the UI after adding the table.

=item $run = $orm->vague_run_search(%params)

=item $handle = $orm->vague_run_search(list => 1, %params)

Finds the latest run matching loose criteria from a person: a user name, a
project name, or a C<source> that is a run id, a project id or name, or a
user id or name. Returns the run, or undef if none match. With C<list> it
returns a handle on the matching runs.

B<Arguments:>

=over 4

=item * query => \%where - Optional: Conditions on runs. The default is C<< {status => 'complete'} >>.

=item * username => $name - Optional: Only this user's runs.

=item * project_name => $name - Optional: Only this project's runs.

=item * source => $string - Optional: A run, project, or user, by id or name. A run id finds that run whatever its status, user, or project.

=item * order_by => $order - Optional: The default is C<< {-desc => 'run_ord'} >>.

=item * idx => $n - Optional: Skip the first C<$n> runs.

=item * list => $bool - Optional: Return a handle on every matching run.

=item * limit => $n - Optional: With C<list>, at most C<$n> runs.

=item * legacy_uuid_lookup => $bool - Optional: Retry ids in C<source> as an older MySQL install showed them (L<Test2::Harness::UI::UUID>).

=back

    my $run = $orm->vague_run_search(source => $id_or_name, legacy_uuid_lookup => $config->legacy_uuid_lookup);

    my @recent = $orm->vague_run_search(
        project_name => 'My-Dist',
        list         => 1,
        limit        => 10,
        query        => {},
    )->all;

B<NOTES:>

=over 4

=item 1.

Dies when a user, project, or source is not found, or when the source names another user or project than the one given.

=item 2.

When C<source> is a run id, that run is returned, or with C<list> a handle on it alone.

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
