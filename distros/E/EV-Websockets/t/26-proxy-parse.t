use strict;
use warnings;
use Test::More;
use File::Temp ();
use EV::Websockets;

# Unit tests for the proxy env-var parser. Pure Perl, no network/event loop.

my $parse = \&EV::Websockets::Context::_parse_proxy;

is_deeply([$parse->("http://proxy.example:8080/")], ["proxy.example", 8080],
    "scheme + host + port");
is_deeply([$parse->("https://proxy.example:3128")], ["proxy.example", 3128],
    "https scheme + host + port");
is_deeply([$parse->("socks5://10.0.0.1:1080")], ["10.0.0.1", 1080],
    "non-http scheme accepted");
is_deeply([$parse->("proxy.example:9999")], ["proxy.example", 9999],
    "bare host:port (no scheme)");
is_deeply([$parse->("proxy.example")], ["proxy.example", 1080],
    "host with no port defaults to 1080");
is_deeply([$parse->("user:pass\@proxy.example:8080")], ["proxy.example", 8080],
    "userinfo stripped, host:port kept");
is_deeply([$parse->("http://user:pass\@proxy.example")], ["proxy.example", 1080],
    "scheme + userinfo + host, default port");
is_deeply([$parse->("[2001:db8::1]:8080")], ["2001:db8::1", 8080],
    "IPv6 bracket notation with non-default port (brackets stripped, port kept)");
is_deeply([$parse->("http://[2001:db8::1]:3128")], ["2001:db8::1", 3128],
    "scheme + IPv6 bracket + non-default port (port not clobbered by strip)");
is_deeply([$parse->("[::1]")], ["::1", 1080],
    "IPv6 bracket notation, default port (brackets stripped)");
is_deeply([$parse->("[::ffff:1.2.3.4]:8080")], ["::ffff:1.2.3.4", 8080],
    "IPv4-mapped IPv6 with dots and port");
is_deeply([$parse->("[fe80::1%eth0]:8080")], ["fe80::1%eth0", 8080],
    "link-local IPv6 with zone id and port");
is_deeply([$parse->("10.20.30.40")], ["10.20.30.40", 1080],
    "bare IPv4, default port");

is_deeply([$parse->("")], [], "empty string -> no match");
is_deeply([$parse->(undef)], [], "undef -> no match");

# Env chain behind new(): lowercase preferred, uppercase fallback. Observed
# through the debug log, the only window into the proxy a context picked up.
sub _new_ctx_stderr_args {
    my ($env, %ctor) = @_;
    local %ENV = %ENV;
    delete @ENV{qw(http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY)};
    @ENV{keys %$env} = values %$env;
    my $tmp = File::Temp->new();
    open my $save, '>&', \*STDERR or die "dup stderr: $!";
    open STDERR, '>&', $tmp or die "redirect stderr: $!";
    EV::Websockets::_set_debug(1);
    my $ctx = eval { EV::Websockets::Context->new(%ctor) };
    my $err = $@;
    EV::Websockets::_set_debug(0);
    open STDERR, '>&', $save or die "restore stderr: $!";
    die $err if $err;
    seek $tmp, 0, 0;
    return do { local $/; <$tmp> };
}

sub _new_ctx_stderr { _new_ctx_stderr_args({ @_ }) }

like(_new_ctx_stderr(HTTP_PROXY => 'http://upper.example:8118'),
     qr/using proxy: upper\.example:8118/, 'uppercase HTTP_PROXY fallback used');
like(_new_ctx_stderr(http_proxy => 'http://lower.example:8228',
                      HTTP_PROXY => 'http://upper.example:8118'),
     qr/using proxy: lower\.example:8228/, 'lowercase http_proxy wins over uppercase');
unlike(_new_ctx_stderr(), qr/using proxy/, 'no proxy env, no proxy picked up');
like(_new_ctx_stderr_args({}, proxy => 'proxy.example'),
     qr/using proxy: proxy\.example:1080/, 'explicit proxy without port defaults to 1080');
like(_new_ctx_stderr_args({ https_proxy => 'http://env.example:8080' },
                          proxy_port => 3128),
     qr/using proxy: env\.example:3128/, 'explicit proxy_port beats env port');

for my $bad (0, 70000, 'abc') {
    my $err = do {
        local %ENV = %ENV;
        delete @ENV{qw(http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY)};
        local $@; eval { EV::Websockets::Context->new(proxy => 'p', proxy_port => $bad) }; $@;
    };
    like($err, qr/invalid proxy_port/, "proxy_port '$bad' croaks");
}

# A garbage proxy_port croaks even when the proxy is suppressed: the value
# is dead either way, but silently swallowing it hides typos. A valid port
# with a suppressed proxy still passes through quietly.
for my $bad (-1, 99999, '3.5', 'abc') {
    my $err = do {
        local %ENV = %ENV;
        delete @ENV{qw(http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY)};
        local $@; eval { EV::Websockets::Context->new(proxy => '', proxy_port => $bad) }; $@;
    };
    like($err, qr/invalid proxy_port/, "suppressed proxy + proxy_port '$bad' croaks");
}
{
    my $ctx = do {
        local %ENV = %ENV;
        delete @ENV{qw(http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY)};
        local $@; eval { EV::Websockets::Context->new(proxy => '', proxy_port => 8080) };
    };
    ok($ctx, 'suppressed proxy + valid proxy_port passes quietly') or diag $@;
}
{
    my $err = do {
        local %ENV = %ENV;
        delete @ENV{qw(http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY)};
        local $@; eval { EV::Websockets::Context->new(proxy => 'p:99999') }; $@;
    };
    like($err, qr/invalid proxy_port/, 'out-of-range port inside proxy URL croaks');
}

# Unicode digits in a port croak cleanly: \d would match them and then
# numify with a stray warning, so the parse uses [0-9].
{
    my @w;
    local $SIG{__WARN__} = sub { push @w, @_ };
    my $fw = "\x{FF18}\x{FF10}";
    my $err = do {
        local %ENV = %ENV;
        delete @ENV{qw(http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY)};
        local $@; eval { EV::Websockets::Context->new(proxy => "h:$fw") }; $@;
    };
    like($err, qr/invalid proxy/, 'fullwidth-digit proxy port croaks');
    my $err2 = do {
        local %ENV = %ENV;
        delete @ENV{qw(http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY)};
        local $@; eval { EV::Websockets::Context->new(proxy => 'h', proxy_port => $fw) }; $@;
    };
    like($err2, qr/invalid proxy_port/, 'fullwidth-digit proxy_port croaks');
    ok(!@w, 'no stray numify warning on unicode ports');
}

# IPv6 proxies are rejected: lws cannot route through them and would silently
# connect directly instead. Both the explicit form and the env form (whose
# brackets _parse_proxy strips) must croak.
for my $v6 ('::1', '2001:db8::1', 'fe80::1%eth0') {
    my $err = do {
        local %ENV = %ENV;
        delete @ENV{qw(http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY)};
        local $@; eval { EV::Websockets::Context->new(proxy => $v6) }; $@;
    };
    like($err, qr/IPv6/, "explicit IPv6 proxy '$v6' croaks");
}
{
    my $err = do {
        local %ENV = %ENV;
        delete @ENV{qw(http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY)};
        $ENV{http_proxy} = 'http://[2001:db8::1]:8080';
        local $@; eval { EV::Websockets::Context->new() }; $@;
    };
    like($err, qr/IPv6/, 'IPv6 http_proxy env croaks');
}

# Single-colon values are not IPv6: explicit host:port and userinfo whose
# password contains colons must survive construction.
for my $ok ('127.0.0.1:8080', 'user:p@ss:1@127.0.0.1') {
    my ($ctx, $err) = do {
        local %ENV = %ENV;
        delete @ENV{qw(http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY)};
        local $@; my $c = eval { EV::Websockets::Context->new(proxy => $ok) };
        ($c, $@);
    };
    ok(!$err && $ctx, "proxy '$ok' survives construction");
}

# Explicit proxy values are normalized like env values (scheme/host/port
# split); only http/https schemes are accepted and unparseable values croak
# instead of failing async with a bogus diagnosis.
for my $case (
    [ 'http://proxy.example:8080', 'proxy.example:8080',
      'explicit proxy URL normalized to host:port' ],
    [ '127.0.0.1:2727', '127.0.0.1:2727', 'explicit host:port split' ],
    [ 'user:s3cret@h:8080', 'h:8080', 'explicit userinfo kept for auth' ],
) {
    my ($out, $err) = do {
        local $@;
        my $o = eval { _new_ctx_stderr_args({}, proxy => $case->[0]) };
        ($o, $@);
    };
    ok(!$err, "$case->[2] (survives)");
    like($out // '', qr/using proxy: \Q$case->[1]\E$/m, $case->[2]);
    unlike($out // '', qr/s3cret/, "$case->[2] (password scrubbed)")
        if $case->[0] =~ /s3cret/;
}
{
    my $out = _new_ctx_stderr(https_proxy => 'http://user:s3cret@h:8080');
    like($out, qr/using proxy: h:8080/, 'env userinfo: host:port picked up');
    unlike($out, qr/s3cret/, 'env userinfo: password scrubbed from debug log');
}
for my $bad_env (
    [ { all_proxy => 'socks5://127.0.0.1:1080' }, 'socks5 all_proxy' ],
    [ { http_proxy => 'ftp://h:21' }, 'ftp http_proxy' ],
) {
    my $err = do {
        local %ENV = %ENV;
        delete @ENV{qw(http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY)};
        @ENV{keys %{$bad_env->[0]}} = values %{$bad_env->[0]};
        local $@; eval { EV::Websockets::Context->new() }; $@;
    };
    like($err, qr/unsupported proxy scheme/, "$bad_env->[1] croaks");
}
like(_new_ctx_stderr(http_proxy => 'HTTP://h:8080'), qr/using proxy: h:8080/,
    'uppercase HTTP scheme accepted');
for my $bad_explicit (':foo') {
    my $err = do {
        local %ENV = %ENV;
        delete @ENV{qw(http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY)};
        local $@; eval { EV::Websockets::Context->new(proxy => $bad_explicit) }; $@;
    };
    like($err, qr/invalid proxy/, "explicit proxy '$bad_explicit' croaks");
}
{
    my $err = do {
        local %ENV = %ENV;
        delete @ENV{qw(http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY)};
        $ENV{http_proxy} = ':foo';
        local $@; eval { EV::Websockets::Context->new() }; $@;
    };
    like($err, qr/invalid proxy/, 'garbage proxy env fails closed');
}
unlike(_new_ctx_stderr(http_proxy => ''), qr/using proxy/,
    'empty http_proxy means direct (disable idiom)');

# A password containing @ splits userinfo at the last @ (like lws does),
# so the host and port route correctly instead of from a password fragment.
{
    my $out = _new_ctx_stderr_args({}, proxy => 'user:p@ss:1@127.0.0.1');
    like($out, qr/using proxy: 127\.0\.0\.1:1080$/m,
        'password with @ routes to the real host:port');
}

# Trailing garbage after the port fails closed instead of silently
# defaulting (unexpanded ${PORT} in config is the realistic trigger).
is_deeply([$parse->('h:abc')], [], 'non-numeric port parses to nothing');
is_deeply([$parse->('myproxy:8080junk')], [], 'trailing port junk parses to nothing');
for my $bad_proxy ('h:abc', 'h:${PORT}', 'myproxy:8080junk') {
    my $err = do {
        local %ENV = %ENV;
        delete @ENV{qw(http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY)};
        local $@; eval { EV::Websockets::Context->new(proxy => $bad_proxy) }; $@;
    };
    like($err, qr/invalid proxy/, "proxy '$bad_proxy' fails closed");
}
like(_new_ctx_stderr(http_proxy => 'http://h:8080/'), qr/using proxy: h:8080$/m,
    'trailing slash still accepted');

done_testing;
