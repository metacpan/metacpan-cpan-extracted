use v5.36;

use Test::More;

use ExtUtils::MakeMaker;

my $main = 'lib/LinguINI.pm';
my $version = MM->parse_version( $main );

foreach my $file ( 'lib/LinguINI/Writer.pm', 'lib/LinguINI/Lint.pm', 'bin/lintguini' ) {
	is( MM->parse_version( $file ), $version, "$file has the version in $main" );
	}

done_testing();
