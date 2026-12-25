use strict;
use warnings;
use Test::More;
use EV;

use_ok('EV::Websockets');
delete @ENV{qw(http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY)}; # ignore ambient proxy env (tests use localhost)

my $ctx = EV::Websockets::Context->new();
ok($ctx, 'Context created with default loop');

undef $ctx;
pass('Context destroyed without error');

{
    package MyCtx;
    our @ISA = ('EV::Websockets::Context');
}
{
    my $c = MyCtx->new();
    isa_ok($c, 'MyCtx', 'subclass ->new returns a subclass instance');
    my $port = eval { $c->listen(port => 0, on_connect => sub {}) };
    ok(!$@ && $port > 0, 'subclass instance is usable') or diag $@;
}

done_testing;
