use strict;
use warnings;
use Test::More;

# Every test file uses strict, warnings and done_testing, never no_plan,
# and is listed in MANIFEST. Every module uses strict and warnings.

open my $mh, '<', 'MANIFEST' or die "Cannot read MANIFEST: $!";
my %manifest = map { ( /^(\S+)/ ) => 1 } grep { /\S/ } <$mh>;
close $mh;

my @tests = sort glob 't/*.t';
ok( scalar @tests, 'there are test files' );

for my $file (@tests) {
    open my $fh, '<', $file or die "Cannot read $file: $!";
    my $text = do { local $/; <$fh> };
    close $fh;
    like( $text, qr/^use strict;/m,     "$file uses strict" );
    like( $text, qr/^use warnings;/m,   "$file uses warnings" );
    like( $text, qr/^done_testing\(\);/m, "$file calls done_testing" );
    unlike( $text, qr/no_plan/,         "$file does not use no_plan" )
        if $file ne 't/07hygiene.t';
    ok( $manifest{$file}, "$file is in MANIFEST" );
}

my @modules = sort glob 'lib/Date/*.pm lib/Date/DayOfWeek/*.pm';
for my $file (@modules) {
    open my $fh, '<', $file or die "Cannot read $file: $!";
    my $text = do { local $/; <$fh> };
    close $fh;
    like( $text, qr/^use strict;/m,   "$file uses strict" );
    like( $text, qr/^use warnings;/m, "$file uses warnings" );
    like( $text, qr/^(?:our \$VERSION|our \( .*\$VERSION)/m, "$file uses our for VERSION" );
    unlike( $text, qr/use vars/, "$file does not use use vars" );
    ok( $manifest{$file}, "$file is in MANIFEST" );
}

done_testing();
