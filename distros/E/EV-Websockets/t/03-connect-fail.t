use strict;
use warnings;
use Test::More;
use EV;
use EV::Websockets;
delete @ENV{qw(http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY)}; # ignore ambient proxy env (tests use localhost)

EV::Websockets::_set_debug(1) if $ENV{EV_WS_DEBUG};

my $ctx = EV::Websockets::Context->new();
my $connected = 0;
my $failed = 0;
my $err_msg;

# Connect to a closed port
my $conn = $ctx->connect(
    url => "ws://127.0.0.1:1",
    on_connect => sub {
        $connected = 1;
        EV::break;
    },
    on_error => sub {
        my ($c, $err) = @_;
        diag "Connection failed as expected: $err";
        $err_msg = $err;
        $failed = 1;
        EV::break;
    },
);

# Timeout after 2 seconds
EV::timer(2, 0, sub { EV::break; });

EV::run;

ok(!$connected, 'Should not connect to closed port');
ok($failed, 'Should trigger on_error');
like($err_msg // '', qr/127\.0\.0\.1/, 'failure names the host it could not reach');

done_testing;
