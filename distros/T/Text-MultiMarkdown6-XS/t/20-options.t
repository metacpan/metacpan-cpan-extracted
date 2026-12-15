use strict;
use warnings;

use Test::More;

use Text::MultiMarkdown6::XS qw(multimarkdown6);

sub dies_like {
	my( $code, $pattern, $label ) = @_;
	my $ok = eval { $code->(); 1 };
	ok( ! $ok, "$label dies" );
	like( $@, $pattern, "$label has the right message" );
	}

dies_like( sub { multimarkdown6( 'x', { bogus => 1 } ) },
	qr/Unknown option\(s\): bogus/, 'an unknown option' );

dies_like( sub { multimarkdown6( 'x', { format => 'latex' } ) },
	qr/Invalid value <latex> for option <format>; use one of: html, mmd/,
	'an unsupported format' );

dies_like( sub { multimarkdown6( 'x', { quotes => 'klingon' } ) },
	qr/Invalid value <klingon> for option <quotes>/, 'an unknown quote style' );

dies_like( sub { multimarkdown6( 'x', { document => 'page' } ) },
	qr/Invalid value <page> for option <document>/, 'an unknown document type' );

dies_like( sub { multimarkdown6( 'x', { critic => 'maybe' } ) },
	qr/Invalid value <maybe> for option <critic>/, 'an unknown critic choice' );

dies_like( sub { multimarkdown6( 'x', { format => undef } ) },
	qr/No value for option <format>/, 'an undefined format' );

dies_like( sub { multimarkdown6( undef ) },
	qr/No text to convert/, 'undefined text' );

dies_like( sub { multimarkdown6( 'x', [ quotes => 'french' ] ) },
	qr/Options must be a hash reference/, 'options that are not a hash reference' );

subtest 'language' => sub {
	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };

	is( multimarkdown6( q{"hi"}, { language => 'fr' } ), multimarkdown6( q{"hi"} ),
		'language does not change the result' );
	is( scalar @warnings, 1, 'one warning' );
	like( $warnings[0], qr/ignores the language option/, 'the warning says why' );
	};

done_testing();
