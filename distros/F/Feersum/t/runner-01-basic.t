#!perl
# Feersum::Runner and the feersum script serve the eg apps.  UNIX sockets keep
# the test off TCP ports another process could take between pick and bind.
use warnings;
use strict;
use Test::More;
use lib 't'; use Utils;
use File::Spec::Functions 'rel2abs';
use File::Temp qw(tempdir);
use IO::Socket::UNIX;
use POSIX ();
use Time::HiRes qw(time);

use constant TMULT => $ENV{PERL_TEST_TIME_OUT_FACTOR} || ($ENV{AUTOMATED_TESTING} ? 3 : 1);

my ($feersum_script) = grep { -f } map { "$_/feersum" } qw(blib/script blib/bin);
plan skip_all => "can't locate feersum starter script" unless $feersum_script;

my $dir = tempdir(DIR => '/tmp', CLEANUP => 1);   # short: sun_path is ~104 bytes
my $n = 0;

sub get_via {
    my ($start) = @_;
    my $path = "$dir/s" . ++$n;
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        $SIG{QUIT} = 'DEFAULT';
        open STDERR, '>', "$path.log" or die $!;
        eval { $start->($path) };
        warn $@ if $@;
        POSIX::_exit(1);
    }
    my $sock;
    my $deadline = time + 10 * TMULT;
    until ($sock || time > $deadline) {
        $sock = -S $path && IO::Socket::UNIX->new(Peer => $path);
        select undef, undef, undef, 0.05 unless $sock;
    }
    my $resp = '';
    if ($sock) {
        print {$sock} "GET / HTTP/1.0\r\nHost: localhost\r\n\r\n";
        $resp = eval {
            local $SIG{ALRM} = sub { die "read timeout\n" };
            alarm 10 * TMULT;
            local $/;
            my $r = <$sock> // '';
            alarm 0;
            $r;
        } // "$@";
    }
    reap_server($pid);
    diag slurp("$path.log") unless $resp =~ m{^HTTP/1\.[01] 200 };
    return $resp;
}

sub slurp { open my $fh, '<', shift or return ''; local $/; <$fh> }

my $app_path = rel2abs('eg/app.feersum');
ok -r $app_path, 'found eg/app.feersum';

require_ok 'Feersum::Runner';
like get_via(sub {
    my $app = do $app_path or die "eg/app.feersum: $@";
    Feersum::Runner->new(listen => [shift], app => $app, quiet => 1)->run;
}), qr{^HTTP/1\.[01] 200 .*\r\n\r\nHello customer number 0x[0-9a-f]+$}s, 'manual runner';

like get_via(sub {
    exec $^X, '-Mblib', $feersum_script, '--listen', shift, '--native', 'eg/app.feersum';
}), qr{^HTTP/1\.[01] 200 .*\r\n\r\nHello customer number 0x[0-9a-f]+$}s, 'script runner';

SKIP: {
    skip "can't locate JSON::XS", 1 unless eval { require JSON::XS };
    like get_via(sub {
        exec $^X, '-Mblib', $feersum_script, '--listen', shift, '--native', 'eg/chat.feersum';
    }), qr{^HTTP/1\.[01] 200 .*<title>Chat!</title>}s, 'chat runner';
}

done_testing;
