use strict;
use warnings;
use Test::More;

# Every test file uses strict and warnings, and ends with done_testing,
# so a test that quietly stops early is caught. Every test file is also
# in MANIFEST, so it ships in the release.
open( my $mf, '<', 'MANIFEST' ) or die "MANIFEST: $!";
my %manifest = map { chomp; ( split /\s+/ )[0] => 1 } grep { /\S/ } <$mf>;
close $mf;

my @files = sort glob('t/*.t');
ok( scalar @files, 'found test files' );

for my $file (@files) {
    open( my $fh, '<', $file ) or die "$file: $!";
    my $text = do { local $/; <$fh> };
    close $fh;

    like( $text, qr/^use strict;/m,          "$file uses strict" );
    like( $text, qr/^use warnings;/m,        "$file uses warnings" );
    like( $text, qr/^done_testing\(\);/m,    "$file ends with done_testing" );
    unlike( $text, qr/qw\(no_plan\)/,        "$file does not use no_plan" );
    ok( $manifest{$file},                    "$file is in MANIFEST" );
}

# No CVS keywords are left from the old repository.
for my $file ( 'lib/Date/Discordian.pm', 'bin/pddate', 'Makefile.PL', @files ) {
    open( my $fh, '<', $file ) or die "$file: $!";
    my $text = do { local $/; <$fh> };
    close $fh;
    my $keyword = join '|', map { '\$' . $_ . ':' } qw(Header Revision Id);
    unlike( $text, qr/$keyword/, "$file has no CVS keywords" );
}

done_testing();
