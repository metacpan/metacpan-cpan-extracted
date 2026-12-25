use strict;
use warnings;
use Test::More;
use if -d 'blib', lib => 'blib/lib', 'blib/arch';
use EV;
use EV::Websockets;
use Devel::Peek ();
use IO::Socket::INET;
delete @ENV{qw(http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY)}; # ignore ambient proxy env (tests use localhost)

EV::Websockets::_set_debug(1) if $ENV{EV_WS_DEBUG};

# Input validation that used to fail silently or asynchronously:
#   - close($code) passed any int straight to the wire (1005 sent verbatim,
#     70000 wrapped to 4464); RFC 6455 7.4 only permits a few ranges.
#   - an undef string option stringified to "" (with a warning), so
#     name => undef created a vhost named "".
#   - an unparseable port in a URL went through atoi() as 0, surfacing later
#     as an obscure asynchronous connect failure.
#   - a dangling option key (odd argument count) was silently ignored.
#   - adopt() accepted any pollable fd; a pipe was adopted and taken over.
#   - an unknown option key (a typo like on_mesage) was silently ignored.
#   - a wrong-typed option value (on_message => "foo") was silently dropped.
#   - listen(port => 70000) silently wrapped and bound 4464.
#   - a non-numeric listen port coerced to 0 and bound an ephemeral port.
#   - new(ssl_cert) without ssl_key silently ran without a client cert.

my %cb = (on_connect => sub { }, on_message => sub { }, on_close => sub { });
my $ctx = EV::Websockets::Context->new();

# --- option / URL / fd validation (all synchronous croaks) ------------------
{
    eval { $ctx->listen(port => 0, name => undef, %cb) };
    like($@, qr/must be a defined string/, 'listen(name => undef) croaks');

    eval { $ctx->listen(port => 0, %cb, 'orphan_key') };
    like($@, qr/odd number of options/, 'listen() with a dangling option key croaks');

    eval { $ctx->connect(url => "ws://127.0.0.1:notaport/", %cb, on_error => sub { }) };
    like($@, qr/invalid port 'notaport'/, 'connect() with an unparseable port croaks');

    eval { $ctx->connect(url => "ws://[::1]:notaport/", %cb, on_error => sub { }) };
    like($@, qr/invalid port 'notaport'/, 'connect() with an unparseable IPv6 port croaks');

    for my $url ('ws:///path', 'ws://:80/', 'ws://?x=1') {
        eval { $ctx->connect(url => $url, %cb, on_error => sub { }) };
        like($@, qr/no host in url/, "connect(url => '$url') croaks");
    }

    eval { $ctx->listen(port => 0, ssl_cert => $0, ssl_key => $0, %cb) };
    like($@, qr/check ssl_cert/, 'listen() with a bad certificate says so');

    eval { $ctx->connect(url => "ws://127.0.0.1:1/", protocol => [], %cb, on_error => sub { }) };
    like($@, qr/not a reference/, 'connect(protocol => []) croaks');
    eval { $ctx->listen(protocol => {}, port => 0, %cb) };
    like($@, qr/not a reference/, 'listen(protocol => {}) croaks');
    eval { $ctx->listen(name => [], port => 0, %cb) };
    like($@, qr/not a reference/, 'listen(name => []) croaks');

    {
        my @w;
        local $SIG{__WARN__} = sub { push @w, @_ };
        eval { $ctx->connect(url => "ws://127.0.0.1:1/", %cb, on_error => sub { }, undef) };
        like($@, qr/odd number of options/, 'dangling undef key croaks');
        like($@, qr/undef/, 'dangling undef key named, not empty');
        ok(!grep(/uninitialized/, @w), 'dangling undef key warns nothing');
    }
    {
        my @w;
        local $SIG{__WARN__} = sub { push @w, @_ };
        my $c = eval { $ctx->connect(url => "ws://127.0.0.1:1/", undef, 1,
            %cb, on_error => sub { }) };
        ok(!$@ && $c, 'mid-list undef key ignored, conn constructs') or diag $@;
        is(scalar(@w), 1, 'mid-list undef key warns exactly once');
        like($w[0] // '', qr/unknown option 'undef'/, 'mid-list undef key named');
        ok(!grep(/uninitialized/, @w), 'mid-list undef key warns nothing else');
    }

    pipe(my $pr, my $pw) or die "pipe: $!";
    eval { $ctx->adopt(fh => $pr, %cb) };
    like($@, qr/not a socket/, 'adopt() rejects a non-socket (pipe) handle');

    eval { $ctx->listen(port => 70000, %cb) };
    like($@, qr/invalid port/, 'listen(port => 70000) croaks instead of wrapping');
    eval { $ctx->listen(port => -1, %cb) };
    like($@, qr/invalid port/, 'listen(port => -1) croaks');
    eval { $ctx->listen(port => 65535, %cb) };
    ok(!$@ || $@ !~ /invalid port/, 'listen(port => 65535) passes the range check');

    eval { $ctx->connect(url => "ws://127.0.0.1:1/", max_message_size => -1,
        %cb, on_error => sub { }) };
    like($@, qr/must not be negative/, 'connect(max_message_size => -1) croaks instead of wrapping');
    eval { $ctx->listen(port => 0, max_message_size => -1, %cb) };
    like($@, qr/must not be negative/, 'listen(max_message_size => -1) croaks instead of wrapping');
    eval { $ctx->adopt(fh => $pr, max_message_size => -1, %cb) };
    like($@, qr/must not be negative/, 'adopt(max_message_size => -1) croaks instead of wrapping');

    eval { $ctx->connect(url => "ws://127.0.0.1:1/", connect_timeout => -1,
        %cb, on_error => sub { }) };
    like($@, qr/must be a non-negative number/, 'connect(connect_timeout => -1) croaks instead of disabling');
    my $nan = do { my $inf = 9**9**9; $inf - $inf };
    eval { $ctx->connect(url => "ws://127.0.0.1:1/", connect_timeout => $nan,
        %cb, on_error => sub { }) };
    like($@, qr/must be a non-negative number/, 'connect(connect_timeout => NaN) croaks instead of disabling');
    my $zero_ok = eval { $ctx->connect(url => "ws://127.0.0.1:1/", connect_timeout => 0,
        %cb, on_error => sub { }); 1 };
    ok($zero_ok, 'connect(connect_timeout => 0) disables the deadline quietly') or diag $@;

    my $held = IO::Socket::INET->new(LocalAddr => '0.0.0.0:0', Listen => 1,
        Proto => 'tcp', ReuseAddr => 0) or die "setup: $!";
    my $held_port = $held->sockport;
    eval { $ctx->listen(port => $held_port, %cb) };
    like($@, qr/\b\Q$held_port\E\b/, 'occupied-port croak names the port');

    my $lsn = IO::Socket::INET->new(LocalAddr => '127.0.0.1:0', Listen => 5,
        Proto => 'tcp', ReuseAddr => 1) or die "setup: $!";
    eval { $ctx->adopt(fh => $lsn, %cb) };
    like($@, qr/not a connected socket/, 'adopt() rejects a listening socket');

    my $leak_cb = sub { };
    my $refs_before = Devel::Peek::SvREFCNT(&$leak_cb);
    eval { $ctx->adopt(fh => {}, on_message => $leak_cb) } for 1..500;
    is(Devel::Peek::SvREFCNT(&$leak_cb), $refs_before,
        'rejected adopt() leaks no callback refs');

    eval { EV::Websockets::Context->new(ssl_cert => 'cert.pem') };
    like($@, qr/must both be set/, 'new(ssl_cert without ssl_key) croaks');
    eval { EV::Websockets::Context->new(ssl_key => 'key.pem') };
    like($@, qr/must both be set/, 'new(ssl_key without ssl_cert) croaks');

    my $port = eval { $ctx->listen(port => 0, %cb) };
    ok(!$@ && defined $port && $port > 0, 'a well-formed listen() still works');
}

# --- dying warn handlers and dying values must not leak retains --------------
{
    package t35::OvDie;
    use overload '""' => sub { die "ov-die\n" }, '0+' => sub { die "ov-die\n" },
        fallback => 1;
}
{
    my $ovdie = bless {}, 't35::OvDie';

    # A $SIG{__WARN__} that dies inside option checking must propagate
    # without leaking callbacks retained from earlier options.
    for my $case (
        ['listen',  sub { $ctx->listen(port => 0, on_message => $_[0], bogus_opt => 1) }],
        ['connect', sub { $ctx->connect(url => "ws://127.0.0.1:1/", on_message => $_[0],
                                        on_error => sub { }, bogus_opt => 1) }],
        ['adopt',   sub { pipe(my $r, my $w) or die "pipe: $!";
                         $ctx->adopt(fh => $r, on_message => $_[0], bogus_opt => 1) }],
    ) {
        my ($name, $call) = @$case;
        my $cb = sub { };
        my $refs_before = Devel::Peek::SvREFCNT(&$cb);
        my $err;
        {
            local $SIG{__WARN__} = sub { die "warn-died\n" };
            eval { $call->($cb) };
            $err = $@;
        }
        like($err, qr/warn-died/, "$name: dying warn handler propagates");
        is(Devel::Peek::SvREFCNT(&$cb), $refs_before,
            "$name: dying warn handler leaks no callback refs");
    }

    # A value that dies on stringification must fail before anything is kept.
    for my $case (
        ['listen port',  sub { $ctx->listen(on_message => $_[0], port => $ovdie) }],
        ['connect url',  sub { $ctx->connect(on_message => $_[0], url => $ovdie,
                                             on_error => sub { }) }],
        ['adopt max_message_size',
                         sub { $ctx->adopt(on_message => $_[0],
                                           max_message_size => $ovdie, fh => $_[1]) }],
    ) {
        my ($name, $call) = @$case;
        my $cb = sub { };
        my $refs_before = Devel::Peek::SvREFCNT(&$cb);
        pipe(my $pr, my $pw) or die "pipe: $!";
        eval { $call->($cb, $pr) };
        like($@, qr/ov-die/, "$name: dying value propagates");
        is(Devel::Peek::SvREFCNT(&$cb), $refs_before,
            "$name: dying value leaks no callback refs");
    }
}

# --- numeric options pre-coerce before anything is kept -----------------------
{
    package t35::OvNumDie;
    use overload '""' => sub { "1" }, '0+' => sub { die "ovnum-die\n" },
        fallback => 1;
}
{
    # ""-benign but 0+-dying: string pre-trigger passes, numeric must fail early.
    my $ovnum = bless {}, 't35::OvNumDie';
    for my $case (
        ['listen port',  sub { $ctx->listen(on_message => $_[0], port => $ovnum) }],
        ['connect max_message_size',
                         sub { $ctx->connect(on_message => $_[0], max_message_size => $ovnum,
                                             on_error => sub { }) }],
        ['connect connect_timeout',
                         sub { $ctx->connect(on_message => $_[0], connect_timeout => $ovnum,
                                             on_error => sub { }) }],
        ['adopt max_message_size',
                         sub { $ctx->adopt(on_message => $_[0], max_message_size => $ovnum,
                                           fh => $_[1]) }],
    ) {
        my ($name, $call) = @$case;
        my $cb = sub { };
        my $refs_before = Devel::Peek::SvREFCNT(&$cb);
        pipe(my $pr, my $pw) or die "pipe: $!";
        eval { $call->($cb, $pr) };
        like($@, qr/ovnum-die/, "$name: dying numeric propagates");
        is(Devel::Peek::SvREFCNT(&$cb), $refs_before,
            "$name: dying numeric leaks no callback refs");
    }

    # Garbage ports croak once, precisely: a typo'd port must not silently
    # bind elsewhere, and must not also warn (under FATAL warnings the vague
    # isn't-numeric text would shadow the precise croak).
    {
        my @w;
        local $SIG{__WARN__} = sub { push @w, @_ };
        eval { $ctx->listen(port => 'abc', %cb) };
        like($@, qr/invalid port 'abc'/, 'garbage port croaks (strict, no coercion)');
        is(scalar(@w), 0, 'garbage port warns nothing');
    }

    # ... and with a dying handler the precise croak still wins, leaking nothing.
    {
        my $cb = sub { };
        my $refs_before = Devel::Peek::SvREFCNT(&$cb);
        my $err;
        {
            local $SIG{__WARN__} = sub { die "warn-died\n" };
            eval { $ctx->listen(on_message => $cb, port => 'abc') };
            $err = $@;
        }
        like($err, qr/invalid port 'abc'/, 'garbage port + dying handler: precise croak wins');
        is(Devel::Peek::SvREFCNT(&$cb), $refs_before,
            'garbage port + dying handler leaks nothing');
    }
}

# --- unknown option keys warn but do not break the call -----------------------
{
    my @warn;
    local $SIG{__WARN__} = sub { push @warn, @_ };

    my $port = eval { $ctx->listen(port => 0, on_mesage => sub { }, %cb) };
    ok(!$@ && defined $port && $port > 0, 'listen() with an unknown option still works');
    like("@warn", qr/unknown option 'on_mesage'/, 'listen() warns on unknown option');

    @warn = ();
    my $conn = eval { $ctx->connect(url => "ws://127.0.0.1:1/",
        max_mesage_size => 99, on_error => sub { }, %cb) };
    ok(!$@ && defined $conn, 'connect() with an unknown option still works');
    like("@warn", qr/unknown option 'max_mesage_size'/, 'connect() warns on unknown option');

    @warn = ();
    pipe(my $pr, my $pw) or die "pipe: $!";
    eval { $ctx->adopt(fh => $pr, bogus_opt => 1, %cb) };
    like($@, qr/not a socket/, 'adopt() with an unknown option still validates fh');
    like("@warn", qr/unknown option 'bogus_opt'/, 'adopt() warns on unknown option');

    @warn = ();
    my $port2 = eval { $ctx->listen(port => 0, %cb) };
    ok(!$@ && defined $port2 && $port2 > 0 && !@warn, 'well-formed options warn nothing');

    @warn = ();
    my $ctx2 = eval { EV::Websockets::Context->new(loopp => EV::default_loop) };
    ok(!$@ && defined $ctx2, 'new() with an unknown option still works');
    like("@warn", qr/unknown option 'loopp'/, 'new() warns on unknown option');

    @warn = ();
    my $port3 = eval { $ctx->listen(port => 0, on_message => 'not-a-coderef', %cb) };
    ok(!$@ && defined $port3 && $port3 > 0, 'listen() with a wrong-typed value still works');
    like("@warn", qr/option 'on_message' is not a code reference/,
        'listen() warns on a non-coderef callback');

    @warn = ();
    my $conn2 = eval { $ctx->connect(url => "ws://127.0.0.1:1/",
        headers => 'not-a-hashref', on_error => sub { }, %cb) };
    ok(!$@ && defined $conn2, 'connect() with a wrong-typed value still works');
    like("@warn", qr/option 'headers' is not a hash reference/,
        'connect() warns on a non-hashref headers');

    @warn = ();
    pipe(my $qr, my $qw) or die "pipe: $!";
    eval { $ctx->adopt(fh => $qr, on_close => 42, %cb) };
    like($@, qr/not a socket/, 'adopt() with a wrong-typed value still validates fh');
    like("@warn", qr/option 'on_close' is not a code reference/,
        'adopt() warns on a non-coderef callback');

    @warn = ();
    my $port4 = eval { $ctx->listen(port => 0, on_message => undef, %cb) };
    ok(!$@ && defined $port4 && $port4 > 0 && !@warn,
        'an undef callback stays silent (conditional passthrough)');
}

# --- close() code validation (needs a live connection) ----------------------
{
    my (@bad, @good);
    my %keep;
    my $port = $ctx->listen(
        port => 0,
        on_connect => sub { $keep{srv} = $_[0] },
        on_message => sub { }, on_close => sub { },
    );
    $keep{cli} = $ctx->connect(
        url        => "ws://127.0.0.1:$port",
        on_connect => sub {
            my ($c) = @_;
            # reserved / out-of-range codes must be refused before the wire
            for my $code (999, 1004, 1005, 1006, 1015, 70000, -1) {
                push @bad, $code if eval { $c->close($code); 1 };
            }
            # permitted ranges must still be accepted
            for my $code (1000, 1011, 1013, 3000, 4999) {
                push @good, $code unless eval { $c->close($code); 1 };
            }
            EV::break;
        },
        on_message => sub { }, on_close => sub { },
        on_error   => sub { EV::break },
    );
    my $watchdog = EV::timer(10, 0, sub { EV::break });
    EV::run;

    is_deeply(\@bad,  [], 'close() rejects reserved/out-of-range codes')
        or diag "wrongly accepted: @bad";
    is_deeply(\@good, [], 'close() accepts RFC-permitted codes')
        or diag "wrongly rejected: @good";
}

# --- close() validates the code even on a dead connection ---------------------
{
    my ($srv, $cli_closed);
    my $port = $ctx->listen(
        port => 0,
        on_connect => sub { $srv = $_[0] },
        on_message => sub { }, on_close => sub { },
    );
    my $cli = $ctx->connect(
        url        => "ws://127.0.0.1:$port",
        on_connect => sub { $_[0]->close(1000) },
        on_message => sub { },
        on_close   => sub { $cli_closed = 1; EV::break },
        on_error   => sub { EV::break },
    );
    my $watchdog = EV::timer(10, 0, sub { EV::break });
    EV::run;

    ok($cli_closed, 'client connection closed');
    eval { $cli->close(1000) };
    ok(!$@, 'close(valid) on a closed connection is a no-op');
    eval { $cli->close(1005) };
    like($@, qr/invalid close code/, 'close(invalid) on a closed connection still croaks');
}

# --- mTLS pair check compares presence, not path lengths ---------------------
{
    require File::Temp;
    my $dir = File::Temp::tempdir(CLEANUP => 1);
    my ($cert, $key) = ("$dir/" . ("c" x 20), "$dir/" . ("k" x 22));
    for my $f ($cert, $key) {
        open my $fh, '>', $f or die "setup: $!";
        print $fh "GARBAGE";
        close $fh;
    }
    # libwebsockets before 5.0.0 refuses the garbage itself, later on
    eval { EV::Websockets::Context->new(ssl_cert => $cert, ssl_key => $key) };
    unlike($@, qr/must both be set/, 'new() accepts both mTLS paths set (differing lengths)');
}

# --- TLS file errors name the path -------------------------------------------
{
    eval { EV::Websockets::Context->new(ssl_cert => '/nonexistent/c.pem',
                                        ssl_key => '/nonexistent/k.pem') };
    like($@, qr/not readable/, 'new() with bogus mTLS paths croaks up front');
    eval { EV::Websockets::Context->new(ssl_ca => '/nonexistent/ca.pem') };
    like($@, qr/ssl_ca.*not readable/, 'new() with bogus ssl_ca croaks up front');
    eval { $ctx->listen(port => 0, ssl_cert => '/nonexistent/c.pem',
                        ssl_key => '/nonexistent/k.pem', %cb) };
    like($@, qr/ssl_cert.*not readable/,
        'listen() with bogus cert names the path, not the port');
}

# --- connect URL userinfo is rejected without echoing credentials ------------
{
    eval { $ctx->connect(url => 'ws://alice:s3cr3t-pass@127.0.0.1:1/ws') };
    like($@, qr/userinfo/, 'connect() with userinfo URL croaks');
    unlike($@, qr/s3cr3t/, 'userinfo croak echoes no password');
    eval { $ctx->connect(url => 'ws://mytoken123@127.0.0.1:1/') };
    like($@, qr/userinfo/, 'connect() with token-only URL croaks');
}

# --- CR/LF in url and protocol croaks (request splitting) --------------------
{
    eval { $ctx->connect(url => "ws://127.0.0.1:1/chat\r\nInjected: YES") };
    like($@, qr/CR or LF/, 'connect() with CRLF url croaks');
    eval { $ctx->connect(url => "ws://127.0.0.1:1/",
                         protocol => "chat\r\nInjected: YES") };
    like($@, qr/CR or LF/, 'connect() with CRLF protocol croaks');
    eval { $ctx->listen(port => 0, protocol => "chat\r\nInjected: YES", %cb) };
    like($@, qr/CR or LF/, 'listen() with CRLF protocol croaks');
}

# --- unknown options warn even with undef values (typo detection) ------------
{
    my @w;
    local $SIG{__WARN__} = sub { push @w, @_ };
    eval { $ctx->connect(url => "ws://127.0.0.1:1/",
                         bogus_opt => undef, on_error => sub { }) };
    ok((grep { /unknown option/ } @w), 'unknown option with undef value warns');
}

# --- ssl_verify pre-coerces truth before anything is kept --------------------
{
    package t35::OvBoolDie;
    use overload '""' => sub { "yes" }, 'bool' => sub { die "ovbool-die\n" },
        fallback => 0;
}
{
    my $ov = bless {}, 't35::OvBoolDie';
    my $cb = sub { };
    my $refs_before = Devel::Peek::SvREFCNT(&$cb);
    eval { $ctx->connect(on_message => $cb, ssl_verify => $ov,
                         url => "ws://127.0.0.1:1/", on_error => sub { }) };
    like($@, qr/ovbool-die/, 'connect ssl_verify: dying bool propagates');
    is(Devel::Peek::SvREFCNT(&$cb), $refs_before,
        'connect ssl_verify: dying bool leaks no callback refs');
}

# --- undef means absent: silent, defaults stand ------------------------------
{
    my @w;
    local $SIG{__WARN__} = sub { push @w, @_ };
    my $c1 = eval { $ctx->connect(url => "ws://127.0.0.1:1/",
        max_message_size => undef, connect_timeout => undef,
        protocol => undef, ssl_verify => undef, on_error => sub { }) };
    ok(!$@ && $c1, 'connect() with undef opts constructs') or diag $@;
    eval { $ctx->connect(url => undef, on_error => sub { }) };
    like($@, qr/url parameter is required/, 'connect(url => undef) reports required');
    my $p = eval { $ctx->listen(port => undef, max_message_size => undef, %cb) };
    ok($p > 0, 'listen(port => undef) binds ephemeral') or diag $@;
    my $lsn2 = IO::Socket::INET->new(LocalAddr => '127.0.0.1:0', Listen => 5,
        Proto => 'tcp', ReuseAddr => 1) or die "setup: $!";
    my $cli2 = IO::Socket::INET->new(PeerAddr => '127.0.0.1',
        PeerPort => $lsn2->sockport, Proto => 'tcp') or die "setup: $!";
    my $acc2 = $lsn2->accept or die "setup: $!";
    my $ac = eval { $ctx->adopt(fh => $acc2, max_message_size => undef, %cb) };
    ok(!$@ && $ac, 'adopt(max_message_size => undef) constructs') or diag $@;
    ok(!@w, 'undef opts warn nothing') or diag explain \@w;
}

# --- listen port strictly parsed ---------------------------------------------
{
    eval { $ctx->listen(port => "8080abc", %cb) };
    like($@, qr/invalid port '8080abc'/, 'listen(port => "8080abc") croaks');
    eval { $ctx->listen(port => "", %cb) };
    like($@, qr/invalid port ''/, 'listen(port => "") croaks');
    my $p0 = eval { $ctx->listen(port => 0, %cb) };
    ok($p0 > 0, 'listen(port => 0) still binds ephemeral') or diag $@;
    my $p0s = eval { $ctx->listen(port => "0", %cb) };
    ok($p0s > 0, 'listen(port => "0") still binds ephemeral') or diag $@;
}

# --- IPv6 URL trailer ---------------------------------------------------------
{
    eval { $ctx->connect(url => "ws://[127.0.0.1]junk:8080/",
                         %cb, on_error => sub { }) };
    like($@, qr/unexpected 'junk:8080' after IPv6 address/,
        'connect() with an IPv6 URL trailer croaks');
}

# --- unclosed IPv6 bracket ----------------------------------------------------
{
    eval { $ctx->connect(url => "ws://[::1/",
                         %cb, on_error => sub { }) };
    like($@, qr/unclosed '\[' in url/,
        'connect() with an unclosed IPv6 bracket croaks');
}

# --- garbage numeric options croak precisely (no warn-and-coerce to 0) --------
{
    my @w;
    local $SIG{__WARN__} = sub { push @w, @_ };
    eval { $ctx->connect(url => "ws://127.0.0.1:1/", max_message_size => "abc",
                         %cb, on_error => sub { }) };
    like($@, qr/must be a non-negative integer/,
        'connect(max_message_size => "abc") croaks');
    eval { $ctx->connect(url => "ws://127.0.0.1:1/", connect_timeout => "abc",
                         %cb, on_error => sub { }) };
    like($@, qr/must be a non-negative number/,
        'connect(connect_timeout => "abc") croaks');
    eval { $ctx->listen(port => 0, max_message_size => "abc", %cb) };
    like($@, qr/must be a non-negative integer/,
        'listen(max_message_size => "abc") croaks');
    ok(!@w, 'garbage numeric options warn nothing') or diag explain \@w;
}

# --- duplicate on_* options leak no callback ref ------------------------------
{
    my $cb1 = sub { };
    my $before = Devel::Peek::SvREFCNT(&$cb1);
    my $c = $ctx->connect(url => "ws://127.0.0.1:1/",
        on_connect => $cb1, on_connect => sub { },
        on_error => sub { });
    undef $c;
    is(Devel::Peek::SvREFCNT(&$cb1), $before,
        'duplicate on_connect leaks no ref (connect)');
    my $cb2 = sub { };
    $before = Devel::Peek::SvREFCNT(&$cb2);
    my $p = $ctx->listen(port => 0, on_message => $cb2,
        on_message => sub { });
    is(Devel::Peek::SvREFCNT(&$cb2), $before,
        'duplicate on_message leaks no ref (listen)');
}

# --- listen ssl_* undef means absent ------------------------------------------
{
    my $p = eval { $ctx->listen(port => 0, ssl_cert => undef,
        ssl_key => undef, ssl_ca => undef, %cb) };
    ok($p > 0, 'listen(ssl_* => undef) binds plaintext') or diag $@;
    eval { $ctx->listen(port => 0, ssl_cert => "x.pem",
        ssl_key => undef, %cb) };
    like($@, qr/must both be set/,
        'listen(ssl_cert set, ssl_key undef) still croaks');
}

# --- listen ssl_* refs are rejected as refs -----------------------------------
{
    eval { $ctx->listen(port => 0, ssl_cert => {}, %cb) };
    like($@, qr/ssl_cert must be a string, not a reference/,
        'listen(ssl_cert => {}) names the mistype');
}

done_testing;
