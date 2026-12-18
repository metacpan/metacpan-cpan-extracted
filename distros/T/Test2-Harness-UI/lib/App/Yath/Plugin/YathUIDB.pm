package App::Yath::Plugin::YathUIDB;
use strict;
use warnings;

our $VERSION = '0.001001';

use Test2::Harness::UI::Util qw/config_from_settings/;
use Test2::Harness::Util::JSON qw/decode_json/;
use Test2::Harness::Util qw/mod2file looks_like_uuid/;

use App::Yath::Options;
use parent 'App::Yath::Plugin';

option_group {prefix => 'yathui', category => "YathUI Options"} => sub {
    option user => (
        type        => 's',
        description => 'Username to attach to the data sent to the db',
        default     => sub { $ENV{USER} },
    );

    option schema => (
        type          => 's',
        default       => 'postgresql',
        long_examples => [' postgresql', ' mysql', ' mariadb', ' sqlite'],
        description   => "What type of database to use when using a temporary database: postgresql, mysql, mariadb, or sqlite",
    );

    option port => (
        type          => 's',
        long_examples => [' 8080'],
        description   => 'Port to use when running a local server',
        default       => 8080,
    );

    option port_command => (
        type          => 's',
        long_examples => [' get_port.sh', ' get_port.sh --pid $$'],
        description   => 'Use a command to get a port number. "$$" will be replaced with the PID of the yath process',
    );

    option resources => (
        type          => 'd',
        description   => 'Send resource info (for supported resources) to yathui at the specified interval in seconds (5 if not specified)',
        long_examples => ['', '=5'],
        autofill      => 5,
    );

    option only => (
        type        => 'b',
        description => 'Only use the YathUI renderer',
    );

    option db => (
        type        => 'b',
        description => 'Add the YathUI DB renderer in addition to other renderers',
    );

    option only_db => (
        type        => 'b',
        description => 'Only use the YathUI DB renderer',
    );

    option render => (
        type        => 'b',
        description => 'Add the YathUI renderer in addition to other renderers',
    );

    post 200 => sub {
        my %params   = @_;
        my $settings = $params{settings};

        my $yathui = $settings->yathui;

        if ($settings->check_prefix('display')) {
            my $display = $settings->display;
            if ($yathui->only) {
                $display->renderers = {
                    '@'                            => ['Test2::Harness::Renderer::UI'],
                    'Test2::Harness::Renderer::UI' => [],
                };
            }
            elsif ($yathui->only_db) {
                $display->renderers = {
                    '@'                              => ['Test2::Harness::Renderer::UIDB'],
                    'Test2::Harness::Renderer::UIDB' => [],
                };
            }
            elsif ($yathui->render) {
                unless ($display->renderers->{'Test2::Harness::Renderer::UI'}) {
                    push @{$display->renderers->{'@'}} => 'Test2::Harness::Renderer::UI';
                    $display->renderers->{'Test2::Harness::Renderer::UI'} = [];
                }
            }
            elsif ($yathui->db) {
                unless ($display->renderers->{'Test2::Harness::Renderer::UIDB'}) {
                    push @{$display->renderers->{'@'}} => 'Test2::Harness::Renderer::UIDB';
                    $display->renderers->{'Test2::Harness::Renderer::UIDB'} = [];
                }
            }
        }
    };
};

option_group {prefix => 'yathui-db', category => "YathUI Options"} => sub {
    option config => (
        type        => 's',
        description => "Module that implements 'MODULE->yath_ui_config(%params)' which should return a Test2::Harness::UI::Config instance.",
    );

    option driver => (
        type          => 's',
        description   => "DBI Driver to use",
        long_examples => [' Pg', ' MariaDB', ' SQLite'],
    );

    option name => (
        type        => 's',
        description => 'Name of the database to use for yathui',
    );

    option user => (
        type        => 's',
        description => 'Username to use when connecting to the db',
    );

    option pass => (
        type        => 's',
        description => 'Password to use when connecting to the db',
    );

    option dsn => (
        type        => 's',
        description => 'DSN to use when connecting to the db',
    );

    option host => (
        type        => 's',
        description => 'hostname to use when connecting to the db',
    );

    option port => (
        type        => 's',
        description => 'port to use when connecting to the db',
    );

    option socket => (
        type        => 's',
        description => 'socket to use when connecting to the db',
    );

    option flush_interval => (
        type          => 's',
        long_examples => [' 2', ' 1.5'],
        description   => 'When buffering DB writes, force a flush when an event is received at least N seconds after the last flush.',
    );

    option buffering => (
        type          => 's',
        long_examples => [' none', ' job', ' diag', ' run'],
        description   => 'Type of buffering to use, if "none" then events are written to the db one at a time, which is SLOW',
        default       => 'diag',
    );

    option coverage => (
        type        => 'b',
        description => 'Pull coverage data directly from the database (default: off)',
        default     => 0,
    );

    option durations => (
        type        => 'b',
        description => 'Pull duration data directly from the database (default: off)',
        default     => 0,
    );

    option duration_days => (
        type        => 's',
        description => 'Use durations data from runs added in the last N days (default: 7)',
        default     => 7,
    );

    option publisher => (
        type        => 's',
        description => 'When using coverage or duration data, only use data uploaded by this user',
    );

    option legacy_uuid_lookup => (
        type        => 'b',
        description => 'When an id from outside matches nothing, look it up again as an older MySQL install showed it (default: on for MariaDB DSNs)',
        default     => sub { undef },
    );

    option multi_statements => (
        type        => 'b',
        description => 'Send each write and the read-back of its row in one request on MySQL, MariaDB, and Percona, saving round trips (default: off)',
        default     => sub { undef },
    );
};

sub get_coverage_searches {
    my ($plugin, $settings, $changes) = @_;

    my ($changes_exclude_loads, $changes_exclude_opens);
    if ($settings->check_prefix('finder')) {
        my $finder = $settings->finder;
        $changes_exclude_loads = $finder->changes_exclude_loads;
        $changes_exclude_opens = $finder->changes_exclude_opens;
    }

    my @searches;
    for my $source_file (keys %$changes) {
        my $changed_sub_map = $changes->{$source_file};
        my @changed_subs    = keys %$changed_sub_map;

        my $search = {'source_file.filename' => $source_file};
        unless ($changed_sub_map->{'*'} || !@changed_subs) {
            my %seen;

            my @inject;
            push @inject => '*'  unless $changes_exclude_loads;
            push @inject => '<>' unless $changes_exclude_opens;

            $search->{'source_sub.subname'} = {IN => [grep { !$seen{$_}++ } @inject, @changed_subs]};
        }

        push @searches => $search;
    }

    return @searches;
}

sub get_coverage_rows {
    my ($plugin, $settings, $changes) = @_;

    my $ydb = $settings->prefix('yathui-db') or return;
    return unless $ydb->coverage;

    my $orm     = config_from_settings($settings)->orm;
    my $pname   = $settings->yathui->project or die "yathui-project is required.\n";
    my $project = $orm->handle('projects')->where({name => $pname})->first;

    # A new project has no runs yet. Its first run creates it.
    unless ($project) {
        warn "yathui-db: project '$pname' not found, so no coverage data is used.\n";
        return;
    }

    my $run = $project->last_covered_run(user => $ydb->publisher) or return;

    my @searches = $plugin->get_coverage_searches($settings, $changes) or return;
    return $run->expanded_coverages({'-or' => \@searches});
}

my %CATEGORIES = (
    '*'  => 'loads',
    '<>' => 'opens',
);

sub test_map_from_coverage_rows {
    my ($plugin, $coverages) = @_;

    my %tests;
    while (my $cover = $coverages->next()) {
        my $test = $cover->row('test_file')->field('filename') or next;

        my $manager_row = $cover->row('coverage_manager');
        if (my $manager = $manager_row ? $manager_row->field('package') : undef) {
            unless ($tests{$test}) {
                if (eval { require(mod2file($manager)); 1 }) {
                    $tests{$test} = {manager => $manager, subs => [], loads => [], opens => []};
                }
                else {
                    warn "Error loading manager '$manager'. Running entire test '$test'.\nError:\n====\n$@\n====\n";
                    $tests{$test} = 0;
                    next;
                }
            }

            my $cat = $CATEGORIES{$cover->row('source_sub')->field('subname')} // 'subs';
            push @{$tests{$test}->{$cat}} => @{$cover->row('coverage')->field('metadata')};
        }
        else {
            $tests{$test} //= 0;
        }
    }

    return \%tests;
}

sub get_coverage_tests {
    my ($plugin, $settings, $changes) = @_;

    my $ydb = $settings->prefix('yathui-db') or return;
    return unless $ydb->coverage;

    my $coverages = $plugin->get_coverage_rows($settings, $changes) or return;

    my $tests = $plugin->test_map_from_coverage_rows($coverages);

    return $plugin->search_entries_from_test_map($tests, $changes, $settings);
}

sub search_entries_from_test_map {
    my ($plugin, $tests, $changes, $settings) = @_;

    my @out;
    for my $test (keys %$tests) {
        my $meta    = $tests->{$test};
        my $manager = $meta ? delete $meta->{manager} : undef;

        unless ($meta && $manager) {
            push @out => $test;
            next;
        }

        unless (eval { push @out => [$test, $manager->test_parameters($test, $meta, $changes, undef, $settings)]; 1 }) {
            warn "Error processing coverage data for '$test' using manager '$manager'. Running entire test to be safe.\nError:\n====\n$@\n====\n";
            push @out => $test;
        }
    }

    return @out;
}

sub duration_data {
    my ($plugin, $settings) = @_;
    my $ydb = $settings->prefix('yathui-db') or return;
    return unless $ydb->durations;

    my $days = $ydb->duration_days // '';
    die "--yathui-db-duration-days must be a whole number above 0, not '$days'.\n" unless $days =~ m/^[0-9]+\z/ && $days > 0;

    my $orm     = config_from_settings($settings)->orm;
    my $pname   = $settings->yathui->project or die "yathui-project is required.\n";
    my $project = $orm->handle('projects')->where({name => $pname})->first;

    # A new project has no runs yet. Its first run creates it.
    unless ($project) {
        warn "yathui-db: project '$pname' not found, so no durations are used.\n";
        return;
    }

    my %args = (user => $ydb->publisher, days => $days);
    if (my $yui = $settings->prefix('yathui')) {
        $args{short}  = $yui->medium_duration;
        $args{medium} = $yui->long_duration;

        # TODO
        #$args{median} = $yui->median_durations;
    }

    return $project->durations(%args);
}

sub grab_rerun {
    my $this = shift;
    my ($rerun, %params) = @_;

    return (0) if $rerun =~ m/\.jsonl(\.gz|\.bz2)?/;

    my $settings  = $params{settings};
    my $mode_hash = $params{mode_hash} //= {all => 1};

    my $config = config_from_settings($settings);
    my $orm    = $config->orm;

    my ($ok, $err, $run);
    if ($rerun eq '1') {
        my $project_name = $settings->yathui->project;
        my $username     = $settings->yathui->user // $ENV{USER};
        $ok  = eval { $run = $orm->vague_run_search(query => {}, project_name => $project_name, username => $username); 1 };
        $err = $@;
    }
    elsif (looks_like_uuid($rerun)) {
        $ok  = eval { $run = $orm->vague_run_search(query => {}, source => $rerun, legacy_uuid_lookup => $config->legacy_uuid_lookup); 1 };
        $err = $@;
    }
    else {
        return (0);
    }

    unless ($run) {
        print $ok ? "No previous run found\n" : "Error getting rerun data from yathui database: $err\n";
        return (1);
    }

    print "Re-Running " . join(', ', sort keys %$mode_hash) . " tests from run id: " . $run->field('run_id') . "\n";

    my $data = $run->rerun_data;

    return (1, $data);
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

App::Yath::Plugin::YathUIDB - Connect yath to the UI database directly.

=head1 DESCRIPTION

Lets yath write runs into the UI database as they happen, and read coverage,
durations, and rerun data from it, without going through a UI server. It
provides the C<--yathui-db-*> connection options and the options that add
the UI renderers. The other C<--yathui-*> options, such as
C<--yathui-project>, C<--yathui-mode>, and C<--yathui-url>, come from
L<App::Yath::Plugin::YathUI>.

=head1 SYNOPSIS

=for highlighter language=bash

    # Record the run in the database as it goes
    yath test -pYathUIDB --yathui-db --yathui-db-dsn 'dbi:Pg:dbname=yathui' --yathui-project My-Dist

    # Run only the tests that cover changed code, from the latest coverage in the database
    yath test -pYathUIDB --yathui-db-coverage --yathui-db-dsn 'dbi:Pg:dbname=yathui' --yathui-project My-Dist

    # Record the run in a temporary database and watch it in a local UI
    yath test -pYathUIDB --yathui-render

=head1 OPTIONS

=head2 Renderers

=over 4

=item --yathui-db

Adds L<Test2::Harness::Renderer::UIDB>, which writes the run into the
database, to the other renderers.

=item --yathui-only-db

Uses L<Test2::Harness::Renderer::UIDB> as the only renderer.

=item --yathui-render

Adds L<Test2::Harness::Renderer::UI>, which starts a temporary database and
a local UI server for the run, to the other renderers.

=item --yathui-only

Uses L<Test2::Harness::Renderer::UI> as the only renderer.

=item --yathui-user NAME

The user to record runs under. The default is C<$ENV{USER}>.

=item --yathui-resources

=item --yathui-resources=SECONDS

Sends snapshots of the resources that support it, such as job slots, every
SECONDS seconds. The default is 5.

=item --yathui-schema postgresql

=item --yathui-schema mysql

=item --yathui-schema mariadb

=item --yathui-schema sqlite

The kind of temporary database C<--yathui-render> starts. The default is
C<postgresql>.

=item --yathui-port 8080

=item --yathui-port-command 'get_port.sh --pid $$'

The port the local server of C<--yathui-render> uses, or a command that
prints it. C<$$> is replaced with the PID of the yath process. The default
is 8080.

=back

=head2 Connecting

Give a DSN, or a driver and the parts to build one from.

=over 4

=item --yathui-db-dsn DSN

The DSN, such as C<dbi:Pg:dbname=yathui>.

=item --yathui-db-driver Pg

=item --yathui-db-name NAME

=item --yathui-db-host HOST

=item --yathui-db-port PORT

=item --yathui-db-socket PATH

The parts of a DSN. A socket is used in place of the host and port.

=item --yathui-db-user USER

=item --yathui-db-pass PASS

The database login.

=item --yathui-db-config MODULE

A module whose C<< MODULE->yath_ui_config(%options) >> returns the
L<Test2::Harness::UI::Config> to use, in place of the options above.

=item --[no-]yathui-db-legacy-uuid-lookup

If a run id given to yath, such as to C<--rerun>, matches nothing, look it
up again as an older MySQL install of the UI showed it. The default is on
for C<dbi:MariaDB:> DSNs and off for the others. Turn it off once no ids
from before the upgrade are in use (L<Test2::Harness::UI::Manual::Upgrading>).

=item --[no-]yathui-db-multi-statements

Turns on multi-statements for MySQL, MariaDB, and Percona. Each write and the
read-back of its row then go to the server in one request, saving round
trips. The default is off. When it is on, connecting fails if the server
refuses multi-statements.

On some deployments, connections have lost multi-statements after a few
hours. From then on, every write failed with an SQL syntax error near
C<BEGIN>. If you see those errors, turn this option off.

=back

=head2 Writing

=over 4

=item --yathui-db-buffering none

=item --yathui-db-buffering job

=item --yathui-db-buffering diag

=item --yathui-db-buffering run

How long events are held before they are written. C<none> writes each event
on its own, which is slow. The default is C<diag>.

=item --yathui-db-flush-interval SECONDS

While buffering, writes the buffer when an event arrives at least SECONDS
seconds after the last write.

=back

=head2 Reading

=over 4

=item --yathui-db-coverage

Reads the coverage of the project's latest covered run, to pick the tests
for changed code. Off by default.

=item --yathui-db-durations

Reads test durations from the project's runs: the longest time of each test
file. Off by default.

=item --yathui-db-duration-days NUM

The durations come from the runs added in the last NUM days. The default is
7.

=item --yathui-db-publisher NAME

Reads coverage and durations only from the runs of this user.

=back

=head1 ATTRIBUTES AND METHODS

Yath calls these plugin hooks.

=over 4

=item @tests = $plugin->get_coverage_tests($settings, \%changes)

Returns the tests that cover the changed files and subs, with the
parameters their coverage manager returns for them. Returns nothing unless
C<--yathui-db-coverage> is on. If the database does not have the project yet,
as before its first run, this warns and returns nothing.

=item $durations = $plugin->duration_data($settings)

Returns C<durations()> of the project
(L<Test2::Harness::UI::ORM::Table::Project>), or nothing unless
C<--yathui-db-durations> is on. If the database does not have the project yet,
as before its first run, this warns and returns nothing.

=item ($handled, $data) = $plugin->grab_rerun($rerun, settings => $settings)

Finds the run to run again. C<$rerun> is a run id, or C<1> for the latest
run of C<--yathui-user> in C<--yathui-project>. Returns C<(1, $data)> with
C<rerun_data()> of the run, C<(1)> if no run is found, and C<(0)> if
C<$rerun> is a log file or anything else this plugin does not handle.

=back

These are the steps of C<get_coverage_tests()>, for a subclass to override:

=over 4

=item @searches = $plugin->get_coverage_searches($settings, \%changes)

Returns the coverage conditions for the changed files and subs, one per
changed file.

=for highlighter language=perl

    # A whole file changed
    {'source_file.filename' => 'lib/Foo.pm'}

    # Some subs changed. '*' (code outside any sub) and '<>' (the file was opened) are added.
    {'source_file.filename' => 'lib/Foo.pm', 'source_sub.subname' => {IN => ['*', '<>', 'foo', 'bar']}}

=item $handle = $plugin->get_coverage_rows($settings, \%changes)

Returns a handle on the matching coverage rows of the latest covered run.
It warns and returns nothing when the database does not have the project
yet, so an override should do the same.

=item $tests = $plugin->test_map_from_coverage_rows($handle)

Returns a hashref that maps each test file to its coverage manager and to the
subs, file loads, and file opens that it covers, or to 0 when the whole test
must run.

=item @tests = $plugin->search_entries_from_test_map($tests, \%changes, $settings)

Turns that hashref into the test entries yath runs.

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
