use v5.44;
use Test2::V0;

ok(lives { require Acme::PrettyCure }, 'Acme::PrettyCure loads') or diag $@;

done_testing;
