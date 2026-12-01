use v5.36;

use FindBin qw($Bin);
use lib "$Bin/../../src/lib";

use Test::More;

use_ok('Azure::SDK');
use_ok('Azure::SDK::AppConfiguration');
use_ok('Azure::SDK::Core');

my $core = Azure::SDK::Core->new(endpoint => 'http://127.0.0.1:10000/devstoreaccount1');

isa_ok($core, 'Azure::SDK::Core');
is($core->endpoint(), 'http://127.0.0.1:10000/devstoreaccount1', 'core stores the configured endpoint');
ok($core->diagnostics_enabled(), 'diagnostics are enabled by default');

done_testing();