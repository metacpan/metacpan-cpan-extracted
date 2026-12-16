package App::Yath::Tester::UI;
use strict;
use warnings;

BEGIN { $ENV{T2_HARNESS_UI_ENV} = 'dev' }

use DBIx::QuickDB;
use Test2::Harness::UI::Config;
use Test2::Harness::UI::ORM;
use Test2::Harness::UI::ORM::Table::User;
use Test2::AsyncSubtest;

use Test2::API qw/context/;
use Test2::Tools::QuickDB;
use Test2::Tools::Basic qw/note/;

use POSIX ();
use Carp qw/croak/;
use Time::HiRes qw/sleep/;
use Test2::Harness::UI::Util qw/dbd_driver qdb_driver share_file/;
use Scope::Guard qw/guard/;
use File::Temp qw/tempfile/;

use Importer Importer => 'import';

our @EXPORT = qw/start_yathui_server/;

use Object::HashBase qw{
    +schema <db <dsn <config <socket <port +_starman_pid
};

our $DRIVER = skipall_unless_can_db(['PostgreSQL', 'MySQL', 'SQLite']);
$DRIVER =~ s{^.*::}{}g;
note("Using driver '$DRIVER'");

sub start_yathui_server {
    return __PACKAGE__->new(@_);
}

sub orm { shift->config->orm }

my $ID = 1;

sub init {
    my $self = shift;

    unless ($self->{+PORT}) {
        my ($fh, $name) = tempfile("YathUITestSocket-XXXXXXXX", SUFFIX => '.sock', TMPDIR => 1, UNLINK => 1);
        $self->{+SOCKET} = $name;
        close($fh);
    }

    my $schema = $self->{+SCHEMA} //= $DRIVER;
    my $driver = qdb_driver($schema) or croak "Unknown database '$schema', use postgresql, mysql, mariadb, or sqlite";
    skipall_unless_can_db($driver);

    my $id = $ID++;
    my $db = DBIx::QuickDB->build_db("harness_ui_${id}_$$" => {driver => $driver, dbd_driver => dbd_driver($schema)});
    $self->{+DB} = $db;

    my $dsn = $db->connect_string('quickdb');
    $self->{+DSN} = $dsn;

    my %creds = (dsn => $dsn, user => $db->username // '', pass => $db->password // '');
    Test2::Harness::UI::ORM->build_schema(credentials => \%creds);

    my $config = Test2::Harness::UI::Config->new(
        dbi_dsn     => $dsn,
        dbi_user    => $creds{user},
        dbi_pass    => $creds{pass},
        single_user => 1,
        show_user   => 1,
        email       => 'exodist7@gmail.com',
    );
    $self->{+CONFIG} = $config;

    my $pid = fork // die "Could not fork: $!";

    unless ($pid) {
        my $guard = guard {
            warn "Scope Leak in starman";
            POSIX::_exit(255);
        };

        local $ENV{HARNESS_UI_DSN} = $dsn;

        my $orm = $config->orm;
        $orm->insert(users    => {username => 'root', realname => 'root', role => 'user', Test2::Harness::UI::ORM::Table::User->password_fields('root')});
        $orm->insert(projects => {name     => 'test'});

        exec('starman', '-Ilib', '--listen' => ($self->{+PORT} ? ":$self->{+PORT}" : $self->{+SOCKET}), '--workers', 5, share_file('psgi/test.psgi'))
            or die "exec failed: $!";
    }

    $self->{+_STARMAN_PID} = $pid;

    return $self if $self->{+PORT};

    my $interval = 0.2;
    my $counter  = 0;
    until (-S $self->{+SOCKET}) {
        sleep $interval;
        $counter += $interval;

        # Only wait 20 seconds;
        croak "Timed out waiting for starman" if $counter >= 20;
    }

    return $self;
}

sub subtest {
    my $self = shift;
    my ($name, $sub) = @_;

    my $ctx = context();

    my $ast = Test2::AsyncSubtest->new(name => $name);
    $ast->run_fork($sub);
    $ast->finish;

    $ctx->release;
}

sub DESTROY {
    my $self = shift;

    my $pid = $self->{+_STARMAN_PID} or return;

    local $?;
    kill('TERM', $pid);
    waitpid($pid, 0);

    return;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

App::Yath::Tester::UI - Start a UI server with a fresh database for a test.

=head1 DESCRIPTION

A test helper. It builds a temporary database with the UI schema, and starts
a Starman server for the UI on a Unix socket or a port. The server stops when
the object goes away.

=head1 SYNOPSIS

    use Test2::V0;
    use App::Yath::Tester qw/yath/;
    use App::Yath::Tester::UI qw/start_yathui_server/;
    use HTTP::Tiny::UNIX;

    my $server = start_yathui_server();

    yath(
        command => 'test',
        args    => [
            '--yathui-db',
            '--yathui-db-dsn'  => $server->dsn,
            '--yathui-project' => 'test',
            '--yathui-user'    => 'root',
            't/simple.t',
        ],
    );

    my $res = HTTP::Tiny::UNIX->new->request(GET => 'http:' . $server->socket . '//recent/test/root');

=head1 ATTRIBUTES AND METHODS

=over 4

=item $db = $server->db

Returns the L<DBIx::QuickDB> database.

=item $dsn = $server->dsn

Returns the DSN of the database.

=item $config = $server->config

Returns the L<Test2::Harness::UI::Config> the server uses.

=item $orm = $server->orm

Returns the L<Test2::Harness::UI::ORM> from the config.

=item $path = $server->socket

Returns the path of the Unix socket the server listens on, or undef if it
listens on a port.

=item $port = $server->port

Returns the port the server listens on, or undef if it listens on a socket.

=item $server->subtest($name, sub { ... })

Runs the sub as a subtest in a forked process.

=back

=head1 EXPORTS

=over 4

=item $server = start_yathui_server()

=item $server = start_yathui_server(port => $port, schema => $schema)

Starts the server and returns the object. Exported by default.

B<Arguments:>

=over 4

=item * port => $port - Optional: Listen on this port. By default the server listens on a new Unix socket.

=item * schema => $schema - Optional: C<postgresql>, C<mysql>, C<mariadb>, or C<sqlite>. By default the first available of PostgreSQL, MySQL, and SQLite is used.

=back

=back

=head1 NOTES

=over 4

=item 1.

Loading the module sets C<T2_HARNESS_UI_ENV> to C<dev>, and skips the whole
test if none of PostgreSQL, MySQL, and SQLite is available.

=item 2.

The database has the user C<root> (password C<root>) and the project
C<test>. The server runs in single-user mode.

=item 3.

With C<port>, C<start_yathui_server()> returns without waiting for the
server to be ready. On a socket it waits up to 20 seconds.

=item 4.

C<starman> must be in C<PATH>.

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
