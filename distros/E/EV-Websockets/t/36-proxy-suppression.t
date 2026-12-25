use strict;
use warnings;
use Test::More;
use EV;
use EV::Websockets;
delete @ENV{qw(http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY)}; # ignore ambient proxy env (tests use localhost)

# proxy => '' must suppress env proxies: lws re-reads http_proxy behind our
# back when no proxy is configured, so with every proxy var pointing at a
# dead proxy a local connection must still succeed (direct).

sub _suppressed_connect {
    my ($env) = @_;
    my $srv = EV::Websockets::Context->new();
    my %keep;
    my $port = $srv->listen(port => 0, on_connect => sub { $keep{s} = $_[0] });
    my $ctx = do {
        local %ENV = %ENV;
        @ENV{keys %$env} = values %$env;
        EV::Websockets::Context->new(proxy => "");
    };
    my $res;
    my $t0 = EV::timer(0.1, 0, sub {
        $keep{c} = $ctx->connect(url => "ws://127.0.0.1:$port/",
            on_connect => sub { $res = "connected"; EV::break },
            on_error => sub { $res = "error: $_[1]"; EV::break });
    });
    my $to = EV::timer(8, 0, sub { $res //= "timeout"; EV::break });
    EV::run;
    return $res;
}

is(_suppressed_connect({ http_proxy => 'http://127.0.0.1:9' }), 'connected',
    "proxy => '' suppresses lowercase http_proxy");
is(_suppressed_connect({ map { $_ => 'http://127.0.0.1:9' }
        qw(http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY) }),
    'connected', "proxy => '' suppresses all proxy vars");

# Dial $mkctx->($port) through a logging stub; return (hits, wire bytes).
sub _stub_dial {
    my ($mkctx) = @_;
    require IO::Socket::INET;
    my $srv = IO::Socket::INET->new(LocalAddr => '127.0.0.1:0',
        Listen => 5, ReuseAddr => 1) or die $!;
    my $pport = $srv->sockport;
    my ($hits, $wire, $r) = (0, "");
    my $w = EV::io($srv, EV::READ, sub {
        my $c = $srv->accept or return;
        $hits++;
        $r = EV::io($c, EV::READ, sub {
            undef $r;
            sysread($c, my $b, 65536);
            $wire .= $b if defined $b;
            print $c "HTTP/1.1 500 nope\r\n\r\n";
            close $c;
        });
    });
    my $ctx = $mkctx->($pport);
    my $t0 = EV::timer(0.1, 0, sub {
        $ctx->connect(url => "ws://example.com/",
            on_connect => sub { EV::break }, on_error => sub { EV::break });
    });
    my $to = EV::timer(8, 0, sub { EV::break });
    EV::run;
    return ($hits, $wire);
}

{
    my ($hits_ignored, $wire) = _stub_dial(sub {
        my ($pport) = @_;
        local %ENV = %ENV;
        $ENV{https_proxy} = "http://user:s3cret\@127.0.0.1:$pport";
        EV::Websockets::Context->new();
    });
    like($wire, qr/Proxy-authorization: basic dXNlcjpzM2NyZXQ=/i,
        'env proxy userinfo sent as proxy auth');
}
{
    my ($hits, $wire_ignored) = _stub_dial(sub {
        my ($pport) = @_;
        EV::Websockets::Context->new(proxy => "127.0.0.1:$pport");
    });
    is($hits, 1, 'explicit host:port dials the proxy');
}

done_testing;
