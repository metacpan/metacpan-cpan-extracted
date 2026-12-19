use strict;
use warnings;
use Test::More;
use File::Spec;

use Date::GoldenNumber;

# House rules for the Date-GoldenNumber distribution: its own packaging,
# Apache 2.0, a clean MANIFEST, modern tests, and docs that make John
# Conway's part visible.

sub slurp {
    my $file = shift;
    open my $fh, '<', $file or return '';
    local $/;
    return <$fh>;
}

my $pm = slurp('lib/Date/GoldenNumber.pm');

like( $pm, qr/^use strict;/m,   'module uses strict' );
like( $pm, qr/^use warnings;/m, 'module uses warnings' );
like( $pm, qr/^our \$VERSION\s*= '\d+\.\d+';/m, 'module has a plain our $VERSION' );

for my $file ( sort glob 't/*.t' ) {
    my $t = slurp($file);
    like( $t, qr/^use strict;/m,       "$file uses strict" );
    like( $t, qr/^use warnings;/m,     "$file uses warnings" );
    like( $t, qr/^done_testing\(\);/m, "$file ends with done_testing" );
}

{

    my %manifest = map { /^(\S+)/ ? ( $1 => 1 ) : () } split /\n/, slurp('MANIFEST');
    ok( scalar keys %manifest, 'there is a MANIFEST' );
    for my $file ( 'lib/Date/GoldenNumber.pm', 'Makefile.PL', 'README', 'Changes', 'LICENSE',
        'MANIFEST', glob 't/*.t' ) {
        ok( $manifest{$file}, "$file is in MANIFEST" );
        ok( -e $file, "$file exists" );
    }

    my $mf = slurp('Makefile.PL');
    like( $mf, qr/NAME\W+Date::GoldenNumber/, 'Makefile.PL builds Date::GoldenNumber' );
    like( $mf, qr/'?LICENSE'?\s*=>\s*'apache_2_0'/, 'Makefile.PL declares apache_2_0' );
    like( $mf, qr{github\.com/rbowen/date-goldennumber\.git}, 'Makefile.PL names the repository' );
    like( $mf, qr{github\.com/rbowen/date-goldennumber/issues}, 'Makefile.PL names the issue tracker' );

    like( slurp('LICENSE'), qr/Apache License\s+Version 2\.0, January 2004/, 'LICENSE is Apache 2.0' );
    my ($license) = $pm =~ /^=head1 LICENSE\n(.*?)^=/ms;
    like( $license || '', qr/Copyright 2001-2026 Rich Bowen\./, 'POD has the copyright line' );
    like( slurp('Changes'), qr/^1\.18\b/m, 'Changes has this version' );
  SKIP: {
        # .gitignore is in the git repository, not in the CPAN tarball.
        skip 'not a git checkout', 1 unless -d '.git';
        like( slurp('.gitignore'), qr/^blib\/$/m, '.gitignore ignores build files' );
    }

    for my $section ( 'NAME', 'SYNOPSIS', 'DESCRIPTION', "JOHN CONWAY'S DATE CALCULATIONS",
        'EXAMPLE: ROSH HASHANAH', 'FUNCTIONS', 'ERRORS', 'WHAT USES THIS MODULE',
        'SEE ALSO', 'AUTHOR', 'LICENSE' ) {
        like( $pm, qr/^=head1 \Q$section\E$/m, "POD has a $section section" );
    }
    like( $pm, qr/Date::Doomsday/, 'POD points to Date::Doomsday, the other Conway module' );
    like( $pm, qr/Date::SundayLetter/, 'POD points to Date::SundayLetter' );
    like( $pm, qr/DateTime::Event::Easter/, 'POD points to DateTime::Event::Easter' );
    like( $pm, qr/L<Date::Indiction>/, 'POD mentions Date::Indiction, which points here' );
    like( $pm, qr{github\.com/rbowen/date-goldennumber}, 'POD gives the new repository' );
    unlike( $pm, qr{github\.com/rbowen/date-passover\b}, 'POD no longer gives the Passover repository as its source' );
    unlike( $pm, qr{http://www\.rcbowen\.com}, 'old home page link is gone' );
    like( slurp('README'), qr/^NAME\n    Date::GoldenNumber - /m, 'README is generated from the POD' );

  SKIP: {
        skip 'Pod::Checker is not installed', 1 unless eval { require Pod::Checker; 1 };
        my $checker = Pod::Checker->new( -warnings => 2 );
        open my $null, '>', File::Spec->devnull or die;
        $checker->parse_from_file( 'lib/Date/GoldenNumber.pm', $null );
        is( $checker->num_errors, 0, 'podchecker finds no errors' );
    }
}

# The SYNOPSIS
is( golden(1992), 17, 'SYNOPSIS: golden(1992) is 17' );

done_testing();
