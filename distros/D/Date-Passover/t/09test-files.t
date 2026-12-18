use strict;
use warnings;
use Test::More;

# Every test file uses strict and warnings and ends with done_testing, so
# a test that quietly stops early is caught. Every test file is also in
# MANIFEST, so it ships in the release.
open( my $mf, '<', 'MANIFEST' ) or die "MANIFEST: $!";
my %manifest = map { chomp; ( split /\s+/ )[0] => 1 } grep { /\S/ } <$mf>;
close $mf;

my @files = sort glob('t/*.t');
ok( scalar @files, 'found test files' );

for my $file (@files) {
    open( my $fh, '<', $file ) or die "$file: $!";
    my $text = do { local $/; <$fh> };
    close $fh;

    like( $text, qr/^use strict;/m,       "$file uses strict" );
    like( $text, qr/^use warnings;/m,     "$file uses warnings" );
    like( $text, qr/^done_testing\(\);/m, "$file ends with done_testing" );
    unlike( $text, qr/qw\(no_plan\)/,     "$file does not use no_plan" );
    ok( $manifest{$file}, "$file is in MANIFEST" );
}

# No CVS keywords are left from the old repository.
my @keywords = qw(Header Revision Id Date Author Source Log);
my $keyword  = join '|', @keywords;
my @checked  = ( glob('lib/Date/*.pm'), glob('bin/*'), 'Makefile.PL', @files );
for my $file (@checked) {
    open( my $fh, '<', $file ) or die "$file: $!";
    my $text = do { local $/; <$fh> };
    close $fh;
    unlike( $text, qr/\$(?:$keyword)(?:\$|:[ \t][^\$\n]*\$)/,
        "$file has no CVS keywords" );
}

done_testing();
