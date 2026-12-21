use strict;
use warnings;
use Test::More;
use File::Spec;

# House rules: modern code, Apache 2.0, no CVS keywords, a clean MANIFEST,
# the standard POD sections, and links to the GitHub repository and to
# dates.rcbowen.com.

sub slurp {
    my $file = shift;
    open my $fh, '<', $file or return '';
    local $/;
    return <$fh>;
}

my %manifest = map { /^(\S+)/ ? ( $1 => 1 ) : () } split /\n/, slurp('MANIFEST');
my $pm = slurp('lib/Date/Chinese.pm');
my $mf = slurp('Makefile.PL');

{

    for my $file ( sort glob 't/*.t' ) {
        my $t = slurp($file);
        ok( $manifest{$file}, "$file is in MANIFEST" );
        like( $t, qr/^use strict;/m,       "$file uses strict" );
        like( $t, qr/^use warnings;/m,     "$file uses warnings" );
        like( $t, qr/^done_testing\(\);/m, "$file ends with done_testing" );
        unlike( $t, qr/^use Test::More qw\(\s*no_plan/m, "$file does not use no_plan" );
    }
    my @missing = grep { !-e $_ } sort keys %manifest;
    is_deeply( \@missing, [], 'every file in MANIFEST exists' );
    ok( -e 'Changes', 'there is a Changes file' );

    # Code
    like( $pm, qr/^use strict;/m,   'module uses strict' );
    like( $pm, qr/^use warnings;/m, 'module uses warnings' );
    like( $pm, qr/^our \$VERSION = '\d+\.\d+';/m, 'module has a plain our $VERSION' );
    unlike( $pm, qr/use vars/, 'module does not use use vars' );
    for my $file ( 'lib/Date/Chinese.pm', 'Makefile.PL', glob 't/*.t' ) {
        my $keyword = join '|', map { '\$' . $_ . '[:\$]' } qw(Header Revision Id Date Author Log Source);
        unlike( slurp($file), qr/$keyword/, "$file has no CVS keywords" );
    }

    # License and metadata
    like( slurp('LICENSE'), qr/Apache License\s+Version 2\.0, January 2004/, 'LICENSE is Apache 2.0' );
    my ($license) = $pm =~ /^=head1 LICENSE\n(.*?)(?:^=|\z)/ms;
    like( $license || '', qr/Apache License, Version 2\.0/, 'POD LICENSE names Apache 2.0' );
    like( $license || '', qr/Copyright 2001-2026 Rich Bowen\./, 'POD has the copyright line' );
    unlike( $pm . slurp('README'), qr/same terms as Perl|Artistic/i, 'no Perl or Artistic license terms left' );
    like( $mf, qr/LICENSE\s*=>\s*'apache_2_0'/, 'Makefile.PL declares apache_2_0' );
    like( $mf, qr/MIN_PERL_VERSION\s*=>\s*'5\.006'/, 'Makefile.PL gives a minimum Perl' );
    like( $mf, qr/TEST_REQUIRES/, 'Test::More is a test requirement, not a runtime one' );
    like( $mf, qr{github\.com/rbowen/date-chinese\.git},  'Makefile.PL names the repository' );
    like( $mf, qr{github\.com/rbowen/date-chinese/issues}, 'Makefile.PL names the issue tracker' );
    ok( !-e 'META.yml', 'no stale META.yml in the repository' ) if -d '.git';

    # POD
    for my $section ( 'NAME', 'SYNOPSIS', 'DESCRIPTION', 'FUNCTIONS', 'ERRORS', 'ABOUT THE CHINESE CALENDAR',
        'SEE ALSO', 'AUTHOR', 'LICENSE' ) {
        like( $pm, qr/^=head1 \Q$section\E$/m, "POD has a $section section" );
    }
    like( $pm, qr{https://dates\.rcbowen\.com/modules/date-chinese/}, 'POD points to the page on dates.rcbowen.com' );
    like( $pm, qr{https://github\.com/rbowen/date-chinese}, 'POD points to the GitHub repository' );
    like( $pm, qr/DateTime::Calendar::Chinese/, 'POD points to DateTime::Calendar::Chinese' );
    unlike( $pm, qr/conicide|placemat/i, 'the typo and the restaurant placemat are gone' );
    unlike( $pm, qr{http://www\.rcbowen\.com|drbacchus}i, 'old home page links are gone' );

  SKIP: {
        skip 'Pod::Checker is not installed', 1 unless eval { require Pod::Checker; 1 };
        my $checker = Pod::Checker->new( -warnings => 2 );
        open my $null, '>', File::Spec->devnull or die;
        $checker->parse_from_file( 'lib/Date/Chinese.pm', $null );
        is( $checker->num_errors, 0, 'podchecker finds no errors' );
    }
    like( slurp('README'), qr/^NAME\n    Date::Chinese - /m, 'README is generated from the POD' );
    like( slurp('README'), qr/dates\.rcbowen\.com/, 'README points to dates.rcbowen.com' );
}

done_testing();
