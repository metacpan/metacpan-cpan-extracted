use strict;
use warnings;
use Test::More;
use RmlUi;

is($RmlUi::VERSION, '0.02', 'Perl binding version');
like(RmlUi::version(), qr/^6\.3(?:$|[. -])/, 'native version');
ok(!RmlUi::is_initialized(), 'not initialized on import');
ok(RmlUi::initialize(), 'initialize');
ok(RmlUi::initialize(), 'initialize again');
ok(RmlUi::is_initialized(), 'runtime is active');
RmlUi::shutdown();
ok(!RmlUi::is_initialized(), 'shutdown');
RmlUi::shutdown();
ok(RmlUi::initialize(), 'initialize after shutdown');
RmlUi::shutdown();

done_testing;
