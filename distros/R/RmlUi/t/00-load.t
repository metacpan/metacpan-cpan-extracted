use strict;
use warnings;
use Test::More;
use RmlUi;

is($RmlUi::VERSION, '0.06', 'Perl binding version');
for my $module (qw(RmlUi::Application RmlUi::Input RmlUi::Renderer RmlUi::System)) {
    use_ok($module);
    is($module->VERSION, $RmlUi::VERSION, "$module version matches binding");
}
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
