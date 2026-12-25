use strict;
use warnings;
use Test::More;
use ExtUtils::MakeMaker;

# PAUSE refuses to index a package whose version is lower than the indexed
# one, and a missing $VERSION counts as such: keep all packages in sync.
my $expected = MM->parse_version('lib/DBD/Patroni.pm');
like( $expected, qr/^\d+\.\d+$/, 'DBD::Patroni has a version' );

for my $file ( glob('lib/DBD/Patroni/*.pm') ) {
    is( MM->parse_version($file), $expected, "$file has the same version" );
}

done_testing();
