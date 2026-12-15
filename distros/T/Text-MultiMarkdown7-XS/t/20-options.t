use strict;
use warnings;

use Test::More;

use Text::MultiMarkdown7::XS qw(multimarkdown7);

sub dies_like {
	my( $code, $pattern, $label ) = @_;
	my $ok = eval { $code->(); 1 };
	ok( ! $ok, "$label dies" );
	like( $@, $pattern, "$label has the right message" );
	}

dies_like( sub { multimarkdown7( 'x', { bogus => 1 } ) },
	qr/Unknown option\(s\): bogus/, 'an unknown option' );

dies_like( sub { multimarkdown7( 'x', { format => 'latex' } ) },
	qr/Invalid value <latex> for option <format>; use one of: html, mmd/,
	'an unsupported format' );

dies_like( sub { multimarkdown7( 'x', { quotes => 'klingon' } ) },
	qr/Invalid value <klingon> for option <quotes>/, 'an unknown quote style' );

dies_like( sub { multimarkdown7( 'x', { language => 'xx' } ) },
	qr/Invalid value <xx> for option <language>/, 'an unknown language' );

dies_like( sub { multimarkdown7( 'x', { document => 'page' } ) },
	qr/Invalid value <page> for option <document>/, 'an unknown document type' );

dies_like( sub { multimarkdown7( 'x', { critic => 'maybe' } ) },
	qr/Invalid value <maybe> for option <critic>/, 'an unknown critic choice' );

dies_like( sub { multimarkdown7( 'x', { format => undef } ) },
	qr/No value for option <format>/, 'an undefined format' );

dies_like( sub { multimarkdown7( undef ) },
	qr/No text to convert/, 'undefined text' );

dies_like( sub { multimarkdown7( 'x', [ quotes => 'french' ] ) },
	qr/Options must be a hash reference/, 'options that are not a hash reference' );

done_testing();
