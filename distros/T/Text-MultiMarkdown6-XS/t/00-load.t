use strict;
use warnings;

use Test::More;

my $class = 'Text::MultiMarkdown6::XS';

use_ok( $class ) or BAIL_OUT( "$class did not compile" );

my $version = $class->mmd_version;
like( $version, qr/\A6\./, 'the bundled library is MultiMarkdown 6' );
diag( "MultiMarkdown $version" );

# The two libraries define many of the same global symbols, so check
# that loading both in one process keeps them apart.
SKIP: {
	skip 'Text::MultiMarkdown7::XS is not installed', 3
		unless eval { require Text::MultiMarkdown7::XS; 1 };
	like( Text::MultiMarkdown7::XS->mmd_version, qr/\A7\./,
		'Text::MultiMarkdown7::XS still has MultiMarkdown 7' );
	like( Text::MultiMarkdown6::XS->mmd_version, qr/\A6\./,
		'Text::MultiMarkdown6::XS still has MultiMarkdown 6' );
	like( Text::MultiMarkdown7::XS::multimarkdown7( '"hi"', { quotes => 'french' } ),
		qr/&#171;hi&#187;/, 'Text::MultiMarkdown7::XS still converts' );
	}

done_testing();
