use strict;
use warnings;

use Test::More;

# These inputs once crashed perl or ended it early with status 0, so
# convert each in a child process that prints a marker afterward.
my $marker = 'survived';

if( @ARGV ) {
	require Text::MultiMarkdown6::XS;
	print Text::MultiMarkdown6::XS::multimarkdown6( pack 'H*', $ARGV[0] ), "\n$marker\n";
	exit;
	}

my $wide = join( '|', ('a') x 200 ) . "\n" . join( '|', ('---') x 200 ) . "\n";

my @tests = (
	[ 'table in a bulleted list',   "* a | b\n--- | --:\n",     qr/<col style="text-align:right;"/ ],
	[ 'table in a numbered list',   "1. a | b\n---|---\n",      qr/<table/ ],
	[ 'TOC in a list, two spaces',  "# One\n\n*  {{TOC}}\n",    qr/href="#one"/ ],
	[ 'TOC in a list, tab',         "# One\n\n1.\t{{TOC}}\n",   qr/href="#one"/ ],
	[ 'TOC range in a list',        "# One\n\n## Two\n\n*  {{TOC:2}}\n", qr/<ul>\s*<li><a href="#two"/ ],
	[ 'empty inline glossary',      "[?()\n]" ],
	[ 'empty inline abbreviation',  "[>()\n]" ],
	[ 'header in a definition',     ": \n    --" ],
	[ 'empty link attribute',       qq([a]:" t=\tx) ],
	[ 'table with 200 columns',     "$wide$wide", qr/<table/ ],
	);

my $inc = join ' ', map { qq("-I$_") } grep { ! ref } @INC;

foreach my $test ( @tests ) {
	my( $label, $text, $pattern ) = @$test;
	my $hex    = unpack 'H*', $text;
	my $output = qx("$^X" $inc "$0" $hex);
	like( $output, qr/^$marker$/m, "$label: perl survives" );
	like( $output, $pattern, "$label: output" ) if $pattern;
	}

done_testing();
