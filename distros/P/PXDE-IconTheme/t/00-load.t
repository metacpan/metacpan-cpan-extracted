use v5.36;
use Test::More;
use PXDE::IconTheme;
is($PXDE::IconTheme::VERSION, '0.002', 'version');
isa_ok(PXDE::IconTheme->new(paths => []), 'PXDE::IconTheme');
done_testing;
