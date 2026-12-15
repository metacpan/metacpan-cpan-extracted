use strict;
use warnings;

use File::Spec::Functions qw(catfile);
use FindBin qw($Bin);
use Test::More;

use Text::MultiMarkdown7::XS qw(multimarkdown7);

# Each .text file in t/corpus has a .html file next to it with the
# output this module made when the file was added. The inputs come
# from Text::MultiMarkdown, whose expected output is from its Perl
# code, so these files have the MultiMarkdown 7 output instead. This
# catches changes, such as from a new version of the bundled library.

my $corpus = catfile( $Bin, 'corpus' );

foreach my $dir ( entries( $corpus, sub { ! /\A\./ && -d catfile( $corpus, $_ ) } ) ) {
	subtest $dir => sub {
		my $path   = catfile( $corpus, $dir );
		my @inputs = entries( $path, sub { /\.text\z/ } );
		ok( scalar @inputs, "there are input files in $dir" );

		foreach my $input ( @inputs ) {
			( my $name = $input ) =~ s/\.text\z//;
			is( multimarkdown7( slurp( catfile( $path, $input ) ) ),
				slurp( catfile( $path, "$name.html" ) ), $name );
			}
		};
	}

sub entries {
	my( $dir, $filter ) = @_;
	opendir my $dh, $dir or BAIL_OUT( "Could not open $dir: $!" );
	my @entries = sort grep { $filter->() } readdir $dh;
	closedir $dh;
	return @entries;
	}

sub slurp {
	my( $file ) = @_;
	open my $fh, '<:raw', $file or BAIL_OUT( "Could not open $file: $!" );
	my $text = do { local $/; <$fh> };
	utf8::decode( $text ) or BAIL_OUT( "$file is not UTF-8" );
	return $text;
	}

done_testing();
