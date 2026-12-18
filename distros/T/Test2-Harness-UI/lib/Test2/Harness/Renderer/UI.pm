package Test2::Harness::Renderer::UI;
use strict;
use warnings;

use Carp qw/croak/;

use Test2::Harness::UI;
use Test2::Harness::UI::Config;
use Test2::Harness::UI::ORM;
use Test2::Harness::UI::ORM::Table::User;
use Test2::Harness::UI::RunProcessor;

use Test2::Harness::UI::Util qw/share_dir dbd_driver qdb_driver/;

use DBIx::QuickDB;
use Plack::Builder;
use Plack::App::Directory;
use Plack::App::File;
use Plack::Runner;

use Net::Domain qw/hostfqdn/;

our $VERSION = '0.001001';

use parent 'Test2::Harness::Renderer::UIDB';
use Test2::Harness::Util::HashBase qw{
    qdb
    app
    port
};

sub init {
    my $self = shift;

    my $settings = $self->{+SETTINGS};

    my $schema = $settings->yathui->schema // 'postgresql';
    my $driver = qdb_driver($schema) or die "Unknown database '$schema', use postgresql, mysql, mariadb, or sqlite.\n";

    my $tmp = $settings->check_prefix('workspace') ? $settings->workspace->workdir : undef;
    local $ENV{TMPDIR} = $tmp if $tmp;

    my $db = DBIx::QuickDB->build_db(harness_ui => {driver => $driver, dbd_driver => dbd_driver($schema)});
    $self->{+QDB} = $db;

    my $dsn   = $db->connect_string('quickdb');
    my %creds = (dsn => $dsn, user => $db->username // '', pass => $db->password // '');
    Test2::Harness::UI::ORM->build_schema(credentials => \%creds);

    $ENV{HARNESS_UI_DSN} = $dsn;

    my $config = Test2::Harness::UI::Config->new(
        dbi_dsn     => $dsn,
        dbi_user    => $creds{user},
        dbi_pass    => $creds{pass},
        single_user => 1,
        single_run  => 1,
    );

    my $orm = $config->orm;

    $self->{+USER} = 'root';
    $orm->insert(users => {username => 'root', realname => 'root', role => 'user', Test2::Harness::UI::ORM::Table::User->password_fields('root')});

    $self->{+PROJECT} = 'default';
    $orm->insert(projects => {name => 'default'});

    $self->{+CONFIG} = $config;

    my $port = $settings->yathui->port;
    if (my $cmd = $settings->yathui->port_command) {
        $cmd =~ s/\$\$/$$/;
        chomp($port = `$cmd`);
    }
    $port //= 8080;
    $self->{+PORT} = $port;

    $self->{+APP} = $self->start_app();

    $self->SUPER::init();
}

sub links {
    my $self = shift;

    return $self->{+LINKS} if defined $self->{+LINKS};

    my $port = $self->{+PORT};
    my $fqdn = hostfqdn();

    $self->{+LINKS} = "\nYathUI:\n  local: http://127.0.0.1:$port\n";
    if ($fqdn) {
        $self->{+LINKS} .= "  host:  http://$fqdn:$port\n";
    }

    my $dsn = $self->{+QDB}->connect_string('quickdb');
    $self->{+LINKS} .= "  DSN:   $dsn\n";

    if ($self->settings->yathui->resources) {
        $self->{+LINKS} .= "\nResource Links:\n";
        my $run_id = $self->settings->run->run_id;

        $self->{+LINKS} .= "  local: http://127.0.0.1:$port/resources/$run_id\n";
        if (my $fqdn = hostfqdn()) {
            $self->{+LINKS} .= "  host:  http://$fqdn:$port/resources/$run_id\n";
        }
    }

    return $self->{+LINKS} .= "\n";
}

sub start_app {
    my $self = shift;

    my $config   = $self->{+CONFIG};
    my $settings = $self->{+SETTINGS};

    my $pid = fork // die "Could not fork: $!";
    if ($pid) {
        return $pid;
    }

    setpgrp(0, 0);

    my $app = builder {
        mount '/js'          => Plack::App::Directory->new({root => share_dir('js')})->to_app;
        mount '/css'         => Plack::App::Directory->new({root => share_dir('css')})->to_app;
        mount '/favicon.ico' => Plack::App::File->new({file => share_dir('img') . '/favicon.ico'})->to_app;
        mount '/img'         => Plack::App::Directory->new({root => share_dir('img')})->to_app;

        mount '/' => sub {
            Test2::Harness::UI->new(config => $config)->to_app->(@_);
        };
    };

    $ENV{PLACK_ENV} = 'test';
    my $r       = Plack::Runner->new(access_log => undef, default_middleware => 0);
    my @options = ("--server", "Starman", '--workers' => 10);

    push @options => ('--listen' => ":" . $self->{+PORT});

    $r->parse_options(@options);
    open(STDERR, '>', '/dev/null');
    $r->run($app);

    exit(0);
}

sub finish {
    my $self = shift;
    my $out  = $self->SUPER::finish();

    return $out unless kill(0, $self->{+APP});

    print "Leaving yathui server open, press enter to stop it...\n";
    my $in = <STDIN>;

    kill('TERM', $self->{+APP});
    waitpid($self->{+APP}, 0);
    return $out;
}

sub DESTROY {
    my $self = shift;

    if (my $pid = $self->{+APP}) {
        kill('TERM', $pid);
        waitpid($pid, 0);
    }

    $self->SUPER::DESTROY();
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::Renderer::UI - A yath renderer that shows the run in a local UI.

=head1 DESCRIPTION

Starts a temporary database and a UI server on a local port, then records
the run there as L<Test2::Harness::Renderer::UIDB> does, so you can watch it
in a browser. C<--yathui-render> and C<--yathui-only> add it
(L<App::Yath::Plugin::YathUIDB>).

=head1 SYNOPSIS

=for highlighter language=bash

    yath test -pYathUIDB --yathui-render --yathui-port 8080

=head1 ATTRIBUTES AND METHODS

It has the methods of L<Test2::Harness::Renderer::UIDB>, plus these.

=over 4

=item $db = $renderer->qdb

Returns the L<DBIx::QuickDB> database.

=item $pid = $renderer->app

Returns the PID of the server process.

=item $port = $renderer->port

Returns the port the server listens on.

=item $text = $renderer->links

Returns the text printed at the start and end of the run, with the local and
host links to the UI and the DSN of the database.

=item $renderer->finish

Finishes the run, then keeps the server up until you press Enter.

=back

=head1 NOTES

=over 4

=item 1.

The run is recorded under the user C<root> (password C<root>) and the project
C<default>.

=item 2.

C<--yathui-schema> sets the kind of database. The server needs Starman.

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
