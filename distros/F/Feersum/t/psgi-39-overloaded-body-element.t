#!perl
# A body element or write() argument with "" overloading is sent as its string;
# a blessed scalar ref without it is still sent as its referent.
use strict;
use warnings;
use Test::More;
use lib 't'; use Utils;
use Feersum;
use EV;
use IO::Socket::INET;
use POSIX ();

use constant TMULT => $ENV{PERL_TEST_TIME_OUT_FACTOR} || ($ENV{AUTOMATED_TESTING} ? 3 : 1);

package Str   { use overload '""' => sub { 'str:' . ${ $_[0] } }; }
package Hash  { use overload '""' => sub { 'hash:' . $_[0]{v} }; }
package Num   { use overload q{""} => sub { 17 }; }
package EqOnly { use overload '==' => sub { 1 }; }
package main;

sub obj { my ($v, $class) = @_; bless \$v, $class }
my %case = (
    '/single' => [[obj(a => 'Str')],                   'str:a'],
    '/multi'  => [['<', obj(b => 'Str'), '>'],         '<str:b>'],
    '/hash'   => [[bless({ v => 'h' }, 'Hash')],       'hash:h'],
    '/plain'  => [[obj(plain => 'Plain')],             'plain'],
    '/eqonly' => [[obj(eq => 'EqOnly')],               'eq'],
);
plan tests => 1 + keys(%case) + 2;

my ($listen, $port) = get_listen_socket();
ok $listen, "listen on $port";

my $pid = fork // die "fork: $!";
if (!$pid) {
    $SIG{QUIT} = 'DEFAULT';
    my $f = Feersum->new_instance;
    my @written;
    $f->use_socket($listen);
    $f->psgi_request_handler(sub {
        my $path = shift->{PATH_INFO};
        my @h = ('Content-Type' => 'text/plain');
        return sub {
            my $w = shift->([200, \@h]);
            @written = ();
            @written = map { $w->write($_) }
                obj(w => 'Str'), bless({ v => 'x' }, 'Hash'), obj(n => 'Num');
            $w->close;
        } if $path eq '/writer';
        return [200, \@h, [join ',', @written]] if $path eq '/written';
        return [200, \@h, $case{$path}[0]];
    });
    my $life = EV::timer(30 * TMULT, 0, sub { POSIX::_exit(0) });
    EV::run;
    POSIX::_exit(0);
}
my $cleanup = guard { reap_server($pid) };
close $listen;

sub get_body {
    my ($path, $method) = ($_[0], $_[1] // 'GET');
    my $s = IO::Socket::INET->new(PeerAddr => "127.0.0.1:$port", Timeout => 5 * TMULT)
        or return "connect: $!";
    print {$s} "$method $path HTTP/1.0\r\n\r\n";
    local $/;
    my $resp = <$s> // '';
    return $resp =~ /\r\n\r\n(.*)\z/s ? $1 : "bad response: $resp";
}

is get_body($_), $case{$_}[1], "body element $_" for sort keys %case;
is get_body('/writer'), 'str:whash:x17', 'write() with overloaded objects';
get_body('/writer', 'HEAD');
is get_body('/written'), '5,6,2', 'HEAD write() counts what GET would send';
