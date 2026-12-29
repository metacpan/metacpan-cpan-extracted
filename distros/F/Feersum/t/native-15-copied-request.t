#!perl
# A copied or forged request object is refused instead of being dereferenced.
use strict;
use warnings;
use Test::More tests => 7;
use lib 't'; use Utils;
use Feersum;
use EV;
use IO::Socket::INET;
use POSIX ();
use Storable qw(dclone);

use constant TMULT => $ENV{PERL_TEST_TIME_OUT_FACTOR} || ($ENV{AUTOMATED_TESTING} ? 3 : 1);

my ($lsn, $port) = get_listen_socket();
ok $lsn, "listen on $port";

sub method_or_error { my $req = shift; return eval { $req->method } // $@ }

my %case = (
    '/live'   => sub { method_or_error($_[0]) },
    '/dclone' => sub { method_or_error(dclone([$_[0]])->[0]) },
    '/string' => sub { method_or_error(bless \(my $s = 'x'), 'Feersum::Connection') },
    '/hash'   => sub { method_or_error(bless {}, 'Feersum::Connection') },
);

my $pid = fork();
die "fork: $!" unless defined $pid;
if (!$pid) {
    $SIG{QUIT} = 'DEFAULT';
    $SIG{__WARN__} = sub { };    # DESTROY refuses the copies too
    my $f = Feersum->new_instance;
    $f->use_socket($lsn);
    $f->request_handler(sub {
        my $r = shift;
        $r->send_response(200, ['Content-Type' => 'text/plain'], $case{$r->path}->($r));
    });
    EV::run;
    POSIX::_exit(0);
}
close $lsn;

sub body_of {
    my $path = shift;
    my $c = IO::Socket::INET->new(PeerAddr => "127.0.0.1:$port", Timeout => 5 * TMULT)
        or return 'no connection';
    my $res = '';
    eval {
        local $SIG{ALRM} = sub { die "timeout\n" };
        alarm 10 * TMULT;
        print $c "GET $path HTTP/1.0\r\n\r\n";
        local $/;
        $res = <$c> // '';
        alarm 0;
    };
    alarm 0;
    return $res =~ /\r\n\r\n(.*)/s ? $1 : 'no response';
}

is body_of('/live'), 'GET', 'live request object works';
like body_of($_), qr/not a live Feersum::Connection/, "$_ copy refused"
    for qw(/dclone /string /hash);
is body_of('/live'), 'GET', 'server still serves';

kill 'QUIT', $pid;
waitpid $pid, 0;
is $? & 127, POSIX::SIGQUIT(), 'server lived until it was told to quit';
