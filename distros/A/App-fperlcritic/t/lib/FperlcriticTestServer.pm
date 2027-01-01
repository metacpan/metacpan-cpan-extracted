package FperlcriticTestServer;

use 5.014;
use strict;
use warnings FATAL => 'all';
use re '/aa';

use File::Temp       ();
use IO::File         ();
use IO::Socket::UNIX ();
use POSIX            ();

use App::fperlcritic::Server ();
use FperlcriticPoll          ();

=head1 NAME

FperlcriticTestServer - start a real fperlcritic-server for a test

=head1 DESCRIPTION

C<start> runs L<App::fperlcritic::Server> on a Unix socket in a temporary
directory, as C<start_server> would, by setting C<SERVER_STARTER_PORT> to the
descriptor of that socket.  The server runs in a process group of its own,
and writes its log to F<server.log> in the directory.  C<stop> stops it, and
every process of its group.  C<with_server> runs code with a server, and
stops the server also when the code dies.  A server that a test leaves
running keeps the output of the test open, and C<prove> then waits forever.

=cut

# Run code with a server: the code gets the directory, the path of the
# socket and the pid.  Returns what the code returns, after the server stops.
sub with_server {
    my ($code) = @_;
    my ( $dir, $path, $pid ) = start();
    my @result = eval { $code->( $dir, $path, $pid ) };
    my $error  = $@;
    stop($pid);
    die $error if $error ne q{};
    return @result;
}

# Start a server, and wait until its socket is there.  Returns the
# directory, the path of the socket and the pid of the server.
sub start {
    my $dir    = File::Temp->newdir;
    my $path   = "$dir/fperlcritic.sock";
    my $listen = IO::Socket::UNIX->new( Local => $path, Listen => 5 ) or die "Cannot listen on $path: $!";    ## no critic (InputOutput::RequireBriefIOOpen) -- open across the fork, for the server to inherit
    my $pid    = fork // die "fork: $!";
    if ( !$pid ) {
        setpgrp 0, 0;
        local $ENV{SERVER_STARTER_PORT} = "$path=" . $listen->fileno;
        my $log = IO::File->new( "$dir/server.log", '>' ) or POSIX::_exit(2);
        open STDERR, '>&', $log or POSIX::_exit(2);                                                           ## no critic (InputOutput::RequireBriefOpen PreferredModules)
        App::fperlcritic::Server->run( min_servers => 2, min_spare_servers => 1, max_spare_servers => 2 );
        POSIX::_exit(0);
    }
    $listen->close;
    FperlcriticPoll::poll( sub { -S $path } );
    return ( $dir, $path, $pid );
}

# Stop a server that start started, and every process of its group.
sub stop {
    my ($pid) = @_;
    kill 'TERM', $pid;
    my $reaped = FperlcriticPoll::poll( sub { waitpid( $pid, POSIX::WNOHANG() ) == $pid } );
    kill 'KILL', -$pid;
    waitpid $pid, 0 if !$reaped;
    return;
}

1;
