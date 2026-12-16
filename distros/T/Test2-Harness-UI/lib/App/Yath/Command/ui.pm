package App::Yath::Command::ui;
use strict;
use warnings;

our $VERSION = '0.001000';

use Test2::Harness::UI::Util qw/share_dir dbd_driver qdb_driver/;

use Test2::Harness::UI::Config;
use Test2::Harness::UI::Importer;
use Test2::Harness::UI::ORM;
use Test2::Harness::UI::ORM::Table::User;
use Test2::Harness::UI;

use DBIx::QuickDB;
use Plack::Builder;
use Plack::App::Directory;
use Plack::App::File;
use Plack::Runner;

use parent 'App::Yath::Command';
use Test2::Harness::Util::HashBase qw/<log_file/;

use App::Yath::Options;

include_options(
    'App::Yath::Options::PreCommand',
);

option_group {prefix => 'ui', category => "UI Options"} => sub {
    option schema => (
        type          => 's',
        default       => 'postgresql',
        long_examples => [' postgresql', ' mysql', ' mariadb', ' sqlite'],
        description   => "What type of database to use: postgresql, mysql, mariadb, or sqlite (a temporary file)",
    );

    option port => (
        type          => 's',
        long_examples => [' 8080'],
        description   => 'Port to use',
    );

    option port_command => (
        type          => 's',
        long_examples => [' get_port.sh', ' get_port.sh --pid $$'],
        description   => 'Use a command to get a port number. "$$" will be replaced with the PID of the yath process',
    );
};

sub summary { "Launch a standalone Test2-Harness-UI server for a log file" }

sub group { 'log' }

sub cli_args { "[--] event_log.jsonl[.gz|.bz2]" }

sub description {
    return <<"    EOT";
    EOT
}

sub run {
    my $self = shift;

    my $args     = $self->args;
    my $settings = $self->settings;

    my $schema = $settings->ui->schema;
    my $driver = qdb_driver($schema) or die "Unknown database '$schema', use postgresql, mysql, mariadb, or sqlite.\n";

    shift @$args if @$args && $args->[0] eq '--';

    $self->{+LOG_FILE} = shift @$args or die "You must specify a log file";
    die "'$self->{+LOG_FILE}' is not a valid log file"       unless -f $self->{+LOG_FILE};
    die "'$self->{+LOG_FILE}' does not look like a log file" unless $self->{+LOG_FILE} =~ m/\.jsonl(\.(gz|bz2))?$/;

    my $db = DBIx::QuickDB->build_db(harness_ui => {driver => $driver, dbd_driver => dbd_driver($schema)});

    my $dsn   = $db->connect_string('quickdb');
    my %creds = (dsn => $dsn, user => $db->username // '', pass => $db->password // '');
    Test2::Harness::UI::ORM->build_schema(credentials => \%creds);

    $ENV{HARNESS_UI_DSN} = $dsn;

    print "DSN: $dsn\n";
    my $config = Test2::Harness::UI::Config->new(
        dbi_dsn     => $dsn,
        dbi_user    => $creds{user},
        dbi_pass    => $creds{pass},
        single_user => 1,
        single_run  => 1,
    );

    my $orm  = $config->orm;
    my $user = $orm->insert(users     => {username => 'root', realname => 'root', role => 'user', Test2::Harness::UI::ORM::Table::User->password_fields('root')});
    my $proj = $orm->insert(projects  => {name     => 'default'});
    my $log  = $orm->insert(log_files => {name     => $self->{+LOG_FILE}, local_file => $self->{+LOG_FILE}});

    $orm->insert(
        runs => {
            user_id     => $user->field('user_id'),
            project_id  => $proj->field('project_id'),
            log_file_id => $log->field('log_file_id'),
            mode        => 'complete',
            status      => 'pending',
        }
    );

    Test2::Harness::UI::Importer->new(config => $config)->run(1);

    my $app = builder {
        mount '/js'          => Plack::App::Directory->new({root => share_dir('js')})->to_app;
        mount '/css'         => Plack::App::Directory->new({root => share_dir('css')})->to_app;
        mount '/favicon.ico' => Plack::App::File->new({file => share_dir('img') . '/favicon.ico'})->to_app;
        mount '/img'         => Plack::App::Directory->new({root => share_dir('img')})->to_app;

        mount '/' => sub {
            Test2::Harness::UI->new(config => $config)->to_app->(@_);
        };
    };

    my $port = $settings->ui->port;
    if (my $cmd = $settings->ui->port_command) {
        $cmd =~ s/\$\$/$$/;
        chomp($port = `$cmd`);
    }

    my $r       = Plack::Runner->new;
    my @options = ("--server", "Starman");

    push @options => ('--listen' => ":$port") if $port;

    $r->parse_options(@options);
    $r->run($app);

    return 0;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

App::Yath::Command::ui - Serve the UI for one yath log file.

=head1 DESCRIPTION

Loads a log file into a temporary database and serves the UI for it on a
local port, until you stop the command. It needs no setup, so it is the
quickest way to look at a log.

=head1 SYNOPSIS

=for highlighter language=bash

    yath ui test.jsonl.bz2
    yath ui --schema sqlite --port 8080 test.jsonl.gz

=head1 OPTIONS

=over 4

=item --schema postgresql

=item --schema mysql

=item --schema mariadb

=item --schema sqlite

The kind of temporary database to use. The default is C<postgresql>.

=item --port 8080

The port to serve on. The default is Plack's, 5000.

=item --port-command 'get_port.sh --pid $$'

A command that prints the port to use. C<$$> is replaced with the PID of the
yath process.

=back

=head1 NOTES

=over 4

=item 1.

The log is imported in C<complete> mode, so every event is kept.

=item 2.

The server needs Starman, and a database server of the chosen kind that
L<DBIx::QuickDB> can start, unless the schema is C<sqlite>.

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
