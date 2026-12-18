use strict;
use warnings;
use Test::More;

# Asparagus and Aubergine both export veggietime, so load them without
# importing. That keeps this test free of "redefined" warnings.
require_ok('Acme::Time::FooClock');
require_ok('Acme::Time::Asparagus');
require_ok('Acme::Time::Aubergine');
require_ok('Acme::Time::DimSum');
require_ok('Acme::Time::Donut');

# One version for the whole distribution
my $version = $Acme::Time::Asparagus::VERSION;
like( $version, qr/^\d+\.\d\d$/, 'Asparagus has a version like 1.23' );
for my $class (qw(FooClock Aubergine DimSum Donut)) {
    no strict 'refs';
    like( ${"Acme::Time::${class}::VERSION"},
        qr/^\d+\.\d\d$/, "$class has a version like 1.23" );
}

done_testing();
