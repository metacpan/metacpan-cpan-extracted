use strict;
use warnings;
use Test::More;

# Every test file must use strict and warnings, end with done_testing,
# and be listed in MANIFEST.
open( my $mf, '<', 'MANIFEST' ) or die "MANIFEST: $!";
my %manifest = map { /^(\S+)/ ? ( $1 => 1 ) : () } <$mf>;
close $mf;

my @tests = glob('t/*.t');
ok( scalar @tests, 'found test files' );

for my $file (@tests) {
    open( my $fh, '<', $file ) or die "$file: $!";
    local $/;
    my $text = <$fh>;
    close $fh;
    like( $text, qr/^use strict;/m,   "$file uses strict" );
    like( $text, qr/^use warnings;/m, "$file uses warnings" );
    like( $text, qr/^done_testing\(\);/m, "$file ends with done_testing" );
    unlike( $text, qr/Test::More[^;]*no_plan/, "$file does not use no_plan" );
    ok( $manifest{$file}, "$file is in MANIFEST" );
}

done_testing();
