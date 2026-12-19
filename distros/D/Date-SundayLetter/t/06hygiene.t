use strict;
use warnings;
use Test::More;
use File::Spec;

use Date::SundayLetter;

# House rules: modern code, Apache 2.0, no CVS keywords, a clean MANIFEST,
# the standard POD sections, and the SYNOPSIS works.

sub slurp {
    my $file = shift;
    open my $fh, '<', $file or return '';
    local $/;
    return <$fh>;
}

my %manifest = map { /^(\S+)/ ? ( $1 => 1 ) : () } split /\n/, slurp('MANIFEST');
my $pm       = slurp('lib/Date/SundayLetter.pm');

# Tests
for my $file ( sort glob 't/*.t' ) {
    ok( $manifest{$file}, "$file is in MANIFEST" );
}

{

    for my $file ( sort glob 't/*.t' ) {
        my $t = slurp($file);
        like( $t, qr/^use strict;/m,          "$file uses strict" );
        like( $t, qr/^use warnings;/m,        "$file uses warnings" );
        like( $t, qr/^done_testing\(\);/m,    "$file ends with done_testing" );
        unlike( $t, qr/qw\(\s*no_plan\s*\)/,  "$file does not use no_plan" );
    }

    # MANIFEST lists only files that exist
    my @missing = grep { !-e $_ } sort keys %manifest;
    is_deeply( \@missing, [], 'every file in MANIFEST exists' );

    # Code
    like( $pm, qr/^use strict;/m,   'module uses strict' );
    like( $pm, qr/^use warnings;/m, 'module uses warnings' );
    like( $pm, qr/^our \$VERSION = '\d+\.\d+';/m, 'module has a plain our $VERSION' );
    unlike( $pm, qr/use vars/, 'module does not use use vars' );
    unlike( $pm, qr/Date::Leapyear/, 'module does not need Date::Leapyear' );

    # No CVS keywords anywhere
    for my $file ( 'lib/Date/SundayLetter.pm', 'Makefile.PL', glob 't/*.t' ) {
        my $keyword = join '|', map { '\$' . $_ . '[:\$]' } qw(Header Revision Id Date Author Log Source);
        unlike( slurp($file), qr/$keyword/, "$file has no CVS keywords" );
    }

    # License
    like( slurp('LICENSE'), qr/Apache License\s+Version 2\.0, January 2004/, 'LICENSE is Apache 2.0' );
    my ($license) = $pm =~ /^=head1 LICENSE\n(.*?)^=/ms;
    like( $license || '', qr/Apache License, Version 2\.0/, 'POD LICENSE names Apache 2.0' );
    like( $license || '', qr/Copyright 2001-2026 Rich Bowen\./, 'POD has the copyright line' );
    unlike( $pm . slurp('README'), qr/same terms as Perl|Artistic/i, 'no Perl or Artistic license terms left' );
    my $mf = slurp('Makefile.PL');
    like( $mf, qr/'?LICENSE'?\s*=>\s*'apache_2_0'/, 'Makefile.PL declares apache_2_0' );
    like( $mf, qr{github\.com/rbowen/date-sundayletter\.git}, 'Makefile.PL names the repository' );
    like( $mf, qr{github\.com/rbowen/date-sundayletter/issues}, 'Makefile.PL names the issue tracker' );
    unlike( $mf, qr/Date::Leapyear/, 'Makefile.PL does not list Date::Leapyear' );

    # POD
    for my $section ( 'NAME', 'SYNOPSIS', 'DESCRIPTION', 'FUNCTIONS', 'ERRORS',
        'WHAT USES THIS MODULE', 'SEE ALSO', 'AUTHOR', 'LICENSE' ) {
        like( $pm, qr/^=head1 \Q$section\E$/m, "POD has a $section section" );
    }
    unlike( $pm . slurp('README'), qr/reefknot|drbacchus\@|Date::ICal|Sunday Latters|Knowing the makes/i,
        'dead links, old addresses and typos are gone' );
    like( $pm, qr/Date::GoldenNumber/, 'POD mentions Date::GoldenNumber' );
    like( $pm, qr/own Date-GoldenNumber\s+distribution/, 'POD says where Date::GoldenNumber lives now' );
    unlike( $pm, qr/ships in the\s+L<Date::Passover> distribution/, 'POD no longer says it ships in Date-Passover' );
    like( $pm, qr/=item Date::Vruceleto/, 'POD mentions Date::Vruceleto, which points here' );
    like( $pm, qr/DateTime::Event::Easter/, 'POD mentions DateTime::Event::Easter' );

  SKIP: {
        skip 'Pod::Checker is not installed', 1 unless eval { require Pod::Checker; 1 };
        my $checker = Pod::Checker->new( -warnings => 2 );
        open my $null, '>', File::Spec->devnull or die;
        $checker->parse_from_file( 'lib/Date/SundayLetter.pm', $null );
        is( $checker->num_errors, 0, 'podchecker finds no errors' );
    }

    # README is the POD, as text
    like( slurp('README'), qr/^NAME\n    Date::SundayLetter - /m, 'README is generated from the POD' );
}

# The SYNOPSIS, run
{
    is( eval { Date::SundayLetter::sundayletter(1996) }, 'GF', 'SYNOPSIS: sundayletter(1996)' );
}
is( Date::SundayLetter::letter(1996), 'GF', 'SYNOPSIS: letter(1996)' );

done_testing();
