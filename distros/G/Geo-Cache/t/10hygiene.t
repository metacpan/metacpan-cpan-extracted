use strict;
use warnings;
use Test::More;
use File::Spec;

# Issue #1: modernize the distribution.
# House rules: modern code, Apache 2.0, current dependencies, a clean
# MANIFEST, the standard POD sections.

sub slurp {
    my $file = shift;
    open my $fh, '<', $file or return '';
    local $/;
    return <$fh>;
}

my %manifest = map { /^(\S+)/ ? ( $1 => 1 ) : () } split /\n/, slurp('MANIFEST');
my $pm = slurp('lib/Geo/Cache.pm');
my $mf = slurp('Makefile.PL');

{

    ok( eval { require Geo::Cache; 1 }, 'Geo::Cache loads' ) or diag $@;

    # Dependencies
    unlike( $pm . $mf, qr/Time::CTime/, 'Time::CTime is gone' );
    unlike( $pm . $mf, qr/XML::Simple/, 'XML::Simple is gone' );
    like( $mf, qr/'XML::LibXML'/, 'Makefile.PL lists XML::LibXML' );
    like( $mf, qr/MIN_PERL_VERSION\s*=>\s*'5\.014'/, 'Makefile.PL asks for Perl 5.014' );

    # Version lives in the module
    like( $pm, qr/^our \$VERSION = '\d+\.\d+';/m, 'module has a plain our $VERSION' );
    like( $mf, qr{VERSION_FROM\s*=>\s*'lib/Geo/Cache\.pm'}, 'Makefile.PL reads the version from the module' );
    ok( !-e 'VERSION', 'the separate VERSION file is gone' );
    ok( -e 'Changes',  'there is a Changes file' );

    # Code
    for my $file ( 'lib/Geo/Cache.pm', glob('lib/Geo/Cache/*.pm') ) {
        my $code = slurp($file);
        like( $code, qr/^use strict;/m,   "$file uses strict" );
        like( $code, qr/^use warnings;/m, "$file uses warnings" );
        unlike( $code, qr/use vars|AUTOLOAD/, "$file has no use vars or AUTOLOAD" );
    }

    # Tests
    for my $file ( sort glob 't/*.t' ) {
        my $t = slurp($file);
        ok( $manifest{$file}, "$file is in MANIFEST" );
        like( $t, qr/^use strict;/m,       "$file uses strict" );
        like( $t, qr/^use warnings;/m,     "$file uses warnings" );
        like( $t, qr/^done_testing\(\);/m, "$file ends with done_testing" );
    }
    my @missing = grep { !-e $_ } sort keys %manifest;
    is_deeply( \@missing, [], 'every file in MANIFEST exists' );

    # License
    like( slurp('LICENSE'), qr/Apache License\s+Version 2\.0, January 2004/, 'LICENSE is Apache 2.0' );
    my ($license) = $pm =~ /^=head1 LICENSE\n(.*?)(?:^=|\z)/ms;
    like( $license || '', qr/Apache License, Version 2\.0/, 'POD LICENSE names Apache 2.0' );
    unlike( $pm . slurp('README'), qr/same terms as Perl|Artistic/i, 'no Perl or Artistic license terms left' );
    like( $mf, qr/LICENSE\s*=>\s*'apache_2_0'/, 'Makefile.PL declares apache_2_0' );
    like( $mf, qr{github\.com/rbowen/geo-cache\.git},  'Makefile.PL names the repository' );
    like( $mf, qr{github\.com/rbowen/geo-cache/issues}, 'Makefile.PL names the issue tracker' );

    # POD
    for my $section ( 'NAME', 'SYNOPSIS', 'DESCRIPTION', 'METHODS', 'SEE ALSO', 'AUTHOR', 'LICENSE' ) {
        like( $pm, qr/^=head1 \Q$section\E$/m, "POD has a $section section" );
    }
    like( $pm, qr/Geo::Gpx/, 'POD mentions Geo::Gpx' );
    unlike( $pm, qr/drbacchus\.com/, 'the dead drbacchus.com default URL is gone' );

  SKIP: {
        skip 'Pod::Checker is not installed', 1 unless eval { require Pod::Checker; 1 };
        my $checker = Pod::Checker->new( -warnings => 2 );
        open my $null, '>', File::Spec->devnull or die;
        $checker->parse_from_file( 'lib/Geo/Cache.pm', $null );
        is( $checker->num_errors, 0, 'podchecker finds no errors' );
    }

    like( slurp('README'), qr/^NAME\n    Geo::Cache - /m, 'README is generated from the POD' );
}

done_testing();
