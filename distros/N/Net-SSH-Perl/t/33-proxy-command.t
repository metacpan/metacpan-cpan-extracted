#!/usr/bin/perl

use strict;
use warnings;

use File::Spec;
use File::Temp qw( tempdir );
use IO::Socket::INET;
use Test::More;
use Time::HiRes qw( sleep time );

use Net::SSH::Perl;
use Net::SSH::Perl::Buffer;
use Net::SSH::Perl::Key;

=head1 NAME

33-proxy-command.t - check that ProxyCommand connects through a command

=head1 DESCRIPTION

L<https://github.com/briandfoy/net-ssh-perl/issues/28>

With I<ProxyCommand> in the config, I<ssh> runs that command and talks to
the server through its input and output, instead of connecting to the
server itself. This module ignored the setting, so it tried to connect
directly, and timed out if the host was behind a firewall.

The proxy command in this test is a small Perl program that acts like a
server. It sends a version line, and writes what it got to a file: its
arguments, its process ID, and the version line from the client. That
checks that:

=over 4

=item * The client talks to the server through the command, and never
looks up the host itself.

=item * The command gets the host, port and user in place of C<%h>, C<%p>
and C<%r>, and C<%n> and C<%%> work too.

=item * I<ProxyCommand> works from a config file, and C<none> turns it
off.

=item * A command that doesn't start, or doesn't answer, is an error.

=item * On Windows, a command that runs I<ssh> gets a warning, since
Windows I<ssh.exe> doesn't work there that way.

=item * The command stops when the connection is done.

=item * The host goes in F<known_hosts> without its IP address, as I<ssh>
does it, since only the command might know how to find the host.

=back

=cut

my $dir = tempdir( CLEANUP => 1 );
my $server = File::Spec->catfile( $dir, 'server.pl' );
open my $fh, '>', $server or die "Can't write $server: $!";
print {$fh} <<'SERVER';
use strict;
use warnings;
my( $log, $mode, @args ) = @ARGV;
open my $out, '>', $log or die "Can't write $log: $!";
binmode $_ for *STDIN, *STDOUT;
select( ( select($out), $| = 1 )[0] );
print {$out} "pid $$\nargs @args\n";
if( $mode eq 'silent' ) {
    sleep 1 while 1;
    }
syswrite STDOUT, "SSH-2.0-FakeServer\r\n";
my $line = '';
while( sysread STDIN, my $c, 1 ) {
    $line .= $c;
    last if $c eq "\n";
    }
print {$out} "client $line";
1 while sysread STDIN, my $buffer, 8192;    # until the client is done
SERVER
close $fh;

# The hosts in this test don't exist, and only the command can reach them,
# so looking one up is a mistake. It's also slow.
{
    no warnings 'redefine';
    for my $name ( qw( Net::SSH::Perl::getaddrinfo Net::SSH::Perl::inet_aton
        Net::SSH::Perl::Util::Hosts::inet_aton ) ) {
        no strict 'refs';
        my $real = \&$name;
        *$name = sub {
            die "Looked up $_[0]\n" if $_[0] =~ /\.invalid\z/i;
            $real->(@_);
            };
        }
    }

my $count = 0;

subtest 'from options' => sub {
    my( $ssh, $log, $error ) = connect_with( 'far.invalid',
        'User alice', 'Port 2222', 'ProxyCommand %command %h %p %r %n %%' );
    is $error, '', 'it connects';
    is $ssh && $ssh->server_version_string, 'SSH-2.0-FakeServer', 'it talks to the server through the command';
    my %got = read_log($log);
    is $got{args}, 'far.invalid 2222 alice far.invalid %', 'the command gets the host, port and user';
    like $got{client}, qr/\ASSH-2\.0-\S+\r?\n\z/, 'the server gets the version line';
    ok process_is_gone( $got{pid}, $ssh ), 'the command stops when the connection is done';
    };

subtest 'with HostName' => sub {
    my( $ssh, $log, $error ) = connect_with( 'nickname',
        'HostName real.invalid', 'ProxyCommand %command %h %n' );
    is $error, '', 'it connects';
    my %got = read_log($log);
    is $got{args}, 'real.invalid nickname', '%h is the HostName, and %n is the name given to new';
    ok process_is_gone( $got{pid}, $ssh ), 'the command stops';
    };

subtest 'from a config file' => sub {
    my $config = File::Spec->catfile( $dir, 'config' );
    open my $fh, '>', $config or die "Can't write $config: $!";
    print {$fh} "Host *.behind.invalid\n    ProxyCommand %command %h %p\n";
    close $fh;
    my( $ssh, $log, $error ) = connect_with( { user_config => $config }, 'one.behind.invalid' );
    is $error, '', 'it connects';
    my %got = read_log($log);
    is $got{args}, 'one.behind.invalid 22', 'the command from the config file runs';
    ok process_is_gone( $got{pid}, $ssh ), 'the command stops';
    };

subtest 'known_hosts' => sub {
    my $known = File::Spec->catfile( $dir, 'known_hosts' );
    # check_host_key looks up the address only for a name like this one
    my $host = 'hostKeys.invalid';
    my( $ssh, $log, $error ) = connect_with( $host,
        "UserKnownHostsFile $known", 'UpdateHostKeys yes', 'ProxyCommand %command' );
    is $error, '', 'it connects';
    my( $old, $new ) = map { server_key() } 1, 2;

    ok eval { $ssh->check_host_key($old); 1 }, 'check_host_key adds the host' or diag $@;
    is_deeply [ hosts_in($known) ], [ $host ], 'without its address';

    open my $fh, '>>', $known or die "Can't write $known: $!";
    print {$fh} join( ' ', $host, $new->dump_public ), "\n";
    close $fh;
    my $from_server = Net::SSH::Perl::Buffer->new( MP => 'SSH2' );
    $from_server->put_str( $new->as_blob );
    ok eval { $ssh->client_input_hostkeys($from_server); 1 }, 'the server can update the keys' or diag $@;
    my @lines = do { open my $fh, '<', $known or die "Can't read $known: $!"; <$fh> };
    is scalar @lines, 1, 'the old key is gone';
    my $new_text = ( split / /, $new->dump_public )[1];
    like $lines[0] // '', qr/\A\Q$host\E \S+ \Q$new_text\E/, 'the new key stays';
    ok process_is_gone( { read_log($log) }->{pid}, $ssh ), 'the command stops';
    };

subtest 'ProxyCommand none' => sub {
    my $listener = IO::Socket::INET->new( Listen => 1, LocalAddr => '127.0.0.1', LocalPort => 0 )
        or die "Can't listen: $@";
    my $port = $listener->sockport;
    close $listener;
    my( undef, undef, $error ) = connect_with( '127.0.0.1', "Port $port", 'ProxyCommand none' );
    like $error, qr/Can't connect to 127\.0\.0\.1, port $port/, 'it connects directly';
    };

subtest 'a command that does not start' => sub {
    my $started = time;
    open my $stderr, '>&', \*STDERR or die "Can't save STDERR: $!";
    open STDERR, '>', File::Spec->devnull or die "Can't send STDERR to the null device: $!";
    my( undef, undef, $error ) = connect_with( 'far.invalid', 'ProxyCommand no-such-command-for-net-ssh-perl %h' );
    open STDERR, '>&', $stderr or die "Can't restore STDERR: $!";
    # Windows resets the connection instead of closing it
    like $error, qr/Connection closed by remote host|Read from socket failed|Can't run the ProxyCommand/, 'it is an error';
    cmp_ok time - $started, '<', 10, 'right away';
    };

subtest 'a command that does not answer' => sub {
    my $started = time;
    my( undef, $log, $error ) = connect_with( { mode => 'silent' }, 'far.invalid', 'ConnectTimeout 1', 'ProxyCommand %command' );
    like $error, qr/Timed out waiting for far\.invalid through its ProxyCommand/, 'it times out';
    cmp_ok time - $started, '<', 10, 'after ConnectTimeout';
    my %got = read_log($log);
    ok process_is_gone( $got{pid} ), 'the command stops';
    };

subtest 'a warning on Windows when the command runs ssh' => sub {
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    my @ssh = (
        'ssh -W %h:%p gateway',
        'ssh.exe -W far.invalid:22 gateway',
        'C:\\Windows\\System32\\OpenSSH\\ssh.exe -W far.invalid:22 gateway',
        '"C:\\Program Files\\OpenSSH\\SSH.EXE" -W far.invalid:22 gateway',
        );
    my @not_ssh = ( 'ncat far.invalid 22', 'perl relay.pl ssh', 'ssh-relay far.invalid' );
    {
        local $^O = 'MSWin32';
        my $first;
        for my $command ( @ssh, @not_ssh ) {
            @warnings = ();
            Net::SSH::Perl::_warn_about_proxy_command($command);
            my $expected = grep { $_ eq $command } @ssh;
            is scalar @warnings, $expected, ( $expected ? 'a warning' : 'no warning' ) . " for $command";
            $first //= $warnings[0];
            }
        like $first // '', qr/^Windows ssh doesn't work .+ "ProxyCommand on Windows" in Net::SSH::Perl/s,
            'it points to the docs';
        }
    {
        local $^O = 'linux';
        @warnings = ();
        Net::SSH::Perl::_warn_about_proxy_command($ssh[0]);
        is scalar @warnings, 0, 'no warning on other systems';
        }
    };

done_testing;

# Connect with these options, with %command for the fake server. The first
# argument can be a hash of settings for this. This gives the object, the
# fake server's log file, and the error if it didn't connect.
sub connect_with {
    my %setting = ref $_[0] ? %{ shift() } : ();
    my( $host, @options ) = @_;
    my $log = File::Spec->catfile( $dir, 'log-' . ++$count );
    my $command = join ' ', map { qq("$_") } $^X, $server, $log, $setting{mode} || 'talk';
    s/%command/$command/ for @options;
    if( my $config = $setting{user_config} ) {
        open my $fh, '<', $config or die "Can't read $config: $!";
        my $text = do { local $/; <$fh> };
        close $fh;
        $text =~ s/%command/$command/;
        open $fh, '>', $config or die "Can't write $config: $!";
        print {$fh} $text;
        close $fh;
        }
    my $ssh = eval {
        Net::SSH::Perl->new( $host,
            protocol    => 2,
            user_config => $setting{user_config} || File::Spec->devnull,
            options     => \@options );
        };
    ( $ssh, $log, $ssh ? '' : $@ );
    }

# The server sends only the public part
sub server_key {
    my $key = Net::SSH::Perl::Key->keygen('Ed25519');
    Net::SSH::Perl::Key->new_from_blob( $key->as_blob );
    }

sub hosts_in {
    my $file = shift;
    open my $fh, '<', $file or return;
    map { ( split / / )[0] } <$fh>;
    }

# What the fake server wrote, after it has written all of it
sub read_log {
    my $log = shift;
    my $started = time;
    my %got;
    while( time - $started < 5 ) {
        if( open my $fh, '<', $log ) {
            %got = map { /\A(\w+) (.*)\z/s ? ( $1, $2 ) : () } split /(?<=\n)(?=\w+ )/, do { local $/; <$fh> };
            chomp $got{$_} for grep { $_ ne 'client' } keys %got;
            return %got if exists $got{client} or exists $got{pid} && !kill 0, $got{pid};
            }
        sleep 0.05;
        }
    %got;
    }

# Let the connection go, then wait for the command to stop
sub process_is_gone {
    my $pid = shift;
    return 0 unless $pid;
    undef $_[0];
    my $started = time;
    while( time - $started < 5 ) {
        return 1 unless kill 0, $pid;
        sleep 0.05;
        }
    0;
    }
