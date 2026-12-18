use strict;
use warnings;
use File::Spec;
use Test::More;

# Run the examples in the SYNOPSIS and compare with the results written in
# the comments, so the documentation cannot drift from the code.
open( my $fh, '<', 'lib/Date/Easter.pm' ) or die "lib/Date/Easter.pm: $!";
my $pod = do { local $/; <$fh> };
close $fh;
my ($synopsis) = $pod =~ /^=head1 SYNOPSIS\n(.*?)^=head1/ms;
ok( defined $synopsis, 'found the SYNOPSIS' );

my $checked = 0;
for my $line ( split /\n/, $synopsis ) {
    next unless $line =~ /^\s*\(\$month, \$day\) = (.+?);\s*# \((\d+), (\d+)\)\s*$/;
    my ( $call, @want ) = ( $1, $2, $3 );
    my @got = eval "use Date::Easter qw(:all); ($call)";
    is_deeply( \@got, \@want, "SYNOPSIS: $call" ) or diag $@;
    $checked++;
}
is( $checked, 6, 'checked all six examples' );

SKIP: {
    skip 'DateTime is not installed', 1 unless eval { require DateTime; 1 };
    my $dt = eval 'use Date::Easter qw(easter_datetime); easter_datetime(2026)';
    is( $dt->ymd, '2026-04-05', 'SYNOPSIS: easter_datetime(2026)' );
}

# The POD is well formed.
SKIP: {
    skip 'Pod::Checker is not installed', 2 unless eval { require Pod::Checker; 1 };
    for my $file ( 'lib/Date/Easter.pm', 'bin/easter' ) {
        my $checker = Pod::Checker->new( -warnings => 2 );
        open( my $null, '>', File::Spec->devnull ) or die $!;
        $checker->parse_from_file( $file, $null );
        is( $checker->num_errors, 0, "$file POD has no errors" );
    }
}

done_testing();
