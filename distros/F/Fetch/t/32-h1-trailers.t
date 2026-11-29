#!perl
use 5.008003;
use strict;
use warnings;
use IO::Socket::INET;
use Test::More;
use File::Spec ();
use File::Temp ();
use Fetch;

# The trailer section of a chunked HTTP/1.1 body:
#
#     0\r\n
#     grpc-status: 0\r\n
#     \r\n
#
# The fields are data, since gRPC reports its call status there and nowhere
# else. The section is also framing: the body is not over until the blank
# line that closes it. The decoder used to stop at the zero-size chunk, so a
# closing CRLF that arrived in a later segment was read as the start of the
# next response on a reused connection. The '/late' case reproduces that.
#
# The server is a bare socket so the test chooses every byte and pause. Each
# connection is served by its own child and stamps X-Conn: <n> on its
# responses, which tells a reused connection from a fresh one.

my $srv = IO::Socket::INET->new(
    LocalHost => '127.0.0.1', LocalPort => 0, Listen => 16, ReuseAddr => 1,
) or plan skip_all => "cannot listen: $!";
my $port = $srv->sockport;

sub pause { select undef, undef, undef, $_[0] }

my $pid = fork;
plan skip_all => "cannot fork: $!" unless defined $pid;
if (!$pid) {
    open STDOUT, '>', File::Spec->devnull();
    open STDERR, '>', File::Spec->devnull();
    alarm 120;
    $SIG{TERM} = sub { exit 0 };
    $SIG{CHLD} = 'IGNORE';
    my $n = 0;
    while (my $c = $srv->accept) {
        $n++;
        my $kid = fork;
        next if !defined $kid || $kid;   # the parent goes back to accept
        close $srv;
        $c->autoflush(1);
        while (defined(my $l = <$c>)) {
            my ($path) = $l =~ m{^\S+\s+(\S+)} or last;
            while (my $h = <$c>) { last if $h eq "\r\n" }
            my $head = "HTTP/1.1 200 OK\r\nX-Conn: $n\r\n"
                     . "Transfer-Encoding: chunked\r\n\r\n";
            my $body = "5\r\nhello\r\n";
            if ($path eq '/one') {
                print $c $head, $body,
                    "0\r\ngrpc-status: 0\r\ngrpc-message: fine\r\n\r\n";
            }
            elsif ($path eq '/none') {
                print $c $head, $body, "0\r\n\r\n";
            }
            elsif ($path eq '/split') {
                # every piece in its own segment, and the shapes a client
                # must cope with: wire case, padding, a line with no colon
                print $c $head, $body, "0\r\n";  pause(0.05);
                print $c "Grpc-Status:  7 \r\n";   pause(0.05);
                print $c "no colon here\r\nX-B:\t2\r\n"; pause(0.05);
                print $c "\r\n";
            }
            elsif ($path eq '/late') {
                # the body's last CRLF comes late; the NEXT request on this
                # connection must not see it
                print $c $head, $body, "0\r\n";
                pause(0.3);
                print $c "\r\n";
            }
            elsif ($path eq '/after') {
                print $c "HTTP/1.1 200 OK\r\nX-Conn: $n\r\nContent-Length: 5\r\n\r\nafter";
            }
            elsif ($path eq '/huge') {
                print $c $head, $body, "0\r\n";
                print $c "x-pad-$_: " . ('p' x 100) . "\r\n" for 1 .. 800;   # ~85KB
                print $c "\r\n";
            }
            elsif ($path eq '/cut') {
                # the server gives up inside the section: the body is whole
                print $c $head, $body, "0\r\nx-a: 1\r\n";
                last;
            }
            else {
                print $c "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n";
            }
        }
        close $c;
        exit 0;
    }
    exit 0;
}
close $srv;
pause(0.2);

my $base = "http://127.0.0.1:$port";
my $ua   = Fetch->new(timeout => 10);

# ---- the fields -----------------------------------------------------------------
{
    my $res = $ua->get("$base/one")->get;
    is($res->content, 'hello', 'the body is the body, without the trailers');
    is_deeply([ @{ $res->trailers || [] } ],
              [ 'grpc-status' => '0', 'grpc-message' => 'fine' ],
              'the trailer fields, in order');
    isa_ok($res->trailers, 'Fetch::Headers', 'trailers');
    ok(!(grep { /grpc/ } @{ $res->headers }), 'and they are not merged into the headers');
}
{
    my $res = $ua->get("$base/none")->get;
    is($res->content, 'hello', 'a chunked body with no trailers');
    is($res->trailers, undef, '  has no trailers at all (not an empty list)');
    ok(!exists $res->{trailers}, '  and no trailers key');
}
{
    my $res = $ua->get("$base/split")->get;
    is($res->content, 'hello', 'a trailer section split across segments');
    is_deeply([ @{ $res->trailers || [] } ], [ 'Grpc-Status' => '7', 'X-B' => '2' ],
              '  names in wire case, values trimmed, a line with no colon skipped');
}

# ---- the framing ----------------------------------------------------------------
{
    my $first = $ua->get("$base/late")->get;
    is($first->content, 'hello', 'a body whose final CRLF arrives late');
    my $second = $ua->get("$base/after")->get;
    is($second->status, 200, 'the next request on the same agent');
    is($second->content, 'after', '  reads its own response, not the stray CRLF');
    is($second->header('X-Conn'), $first->header('X-Conn'),
       '  over the SAME connection - reused, and still in frame');
}

# ---- the limits -----------------------------------------------------------------
{
    my $res = eval { $ua->get("$base/huge")->get };
    my $err = $@;
    ok(!$res, 'a trailer section past 64KB fails the request');
    like($err, qr/trailer section too large/, '  and says so');
}
{
    my $res = eval { $ua->get("$base/cut")->get };
    ok($res, 'a server that closes inside the trailer section') or diag $@;
    is($res && $res->content, 'hello', '  still delivers the whole body');
    is_deeply([ @{ ($res && $res->trailers) || [] } ], [ 'x-a' => '1' ],
              '  and the fields that did arrive');
}

# ---- streaming ------------------------------------------------------------------
{
    my $got = '';
    my $res = $ua->get("$base/one", on_body => sub { $got .= $_[0] })->get;
    is($got, 'hello', 'a streamed body');
    is_deeply([ @{ $res->trailers || [] } ],
              [ 'grpc-status' => '0', 'grpc-message' => 'fine' ],
              '  still has its trailers on the response');
}

# ---- against Hyperman, which sends them only to a client that asked -------------
SKIP: {
    skip 'Hyperman not installed', 6 unless eval { require Hyperman; 1 };
    skip 'Hyperman too old to send trailers', 6
        unless eval { Hyperman::_abi_version() >= 10 };

    my $probe = IO::Socket::INET->new(LocalHost => '127.0.0.1', LocalPort => 0,
        Listen => 1, ReuseAddr => 1) or skip "cannot pick a port: $!", 6;
    my $hport = $probe->sockport;
    close $probe;

    my $hpid = fork;
    skip "cannot fork: $!", 6 unless defined $hpid;
    if (!$hpid) {
        open STDOUT, '>', File::Spec->devnull();
        open STDERR, '>', File::Spec->devnull();
        Hyperman->run(host => '127.0.0.1', port => $hport, workers => 1, app => sub {
            my $env = shift;
            my $counted = $env->{PATH_INFO} eq '/counted';
            return sub {
                my $w = $_[0]->([ 200, [ 'Content-Type' => 'text/plain',
                                         ($counted ? ('Content-Length' => 2) : ()),
                                         'X-Asked' => ($env->{'psgix.hyperman.trailers'} ? 'yes' : 'no') ] ]);
                $w->write('ok');
                $w->close([ 'grpc-status' => 0 ]);
            };
        });
        exit 0;
    }
    my $up = 0;
    for (1 .. 100) {
        if (IO::Socket::INET->new(PeerAddr => "127.0.0.1:$hport")) { $up = 1; last }
        pause(0.05);
    }
    if (!$up) { kill 'TERM', $hpid; waitpid $hpid, 0; skip 'Hyperman did not start', 6 }

    my $hb = "http://127.0.0.1:$hport";
    my $asked = $ua->get("$hb/", headers => { TE => 'trailers' })->get;
    is_deeply([ @{ $asked->trailers || [] } ], [ 'grpc-status' => '0' ],
              'Hyperman sends trailers to a client whose TE asked for them');
    is($asked->header('X-Asked'), 'yes', '  and told the application it would');
    is($asked->content, 'ok', '  after the body');

    my $plain = $ua->get("$hb/")->get;
    is($plain->trailers, undef, 'and none to a client that did not ask');
    is($plain->header('X-Asked'), 'no', '  which the application was told');

    my $counted = $ua->get("$hb/counted", headers => { TE => 'trailers' })->get;
    is($counted->trailers, undef,
       'a body with its own Content-Length has nowhere to put them');

    kill 'TERM', $hpid;
    waitpid $hpid, 0;
}

done_testing;

END { local $?; if ($pid) { kill 'TERM', $pid; waitpid $pid, 0 } }
