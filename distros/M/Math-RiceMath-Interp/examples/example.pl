package main;

use strict;
use warnings;
use Math::RiceMath::Interp qw(check_grid find_interval pchip_slopes cubic_spline_slopes bilinear);

my @x = ( 0, 1, 2, 3 );
my @y = ( 1, 3, 5, 7 );

check_grid( 'x', \@x, 2 );
print "check_grid: ok\n";

my $index = find_interval( \@x, 1.5 );
print "find_interval: $index\n";

my @pchip = (0) x 4;
pchip_slopes( \@x, \@y, \@pchip );
print 'pchip_slopes: ', join( q{ }, map { sprintf '%.4f', $_ } @pchip ), "\n";

my @spline = (0) x 4;
my @work   = (0) x 4;
cubic_spline_slopes( \@x, \@y, { kind => 1, left => 0, right => 0 }, \@work, \@spline );
print 'cubic_spline_slopes: ', join( q{ }, map { sprintf '%.4f', $_ } @spline ), "\n";

my $grid = bilinear( [ 0, 1 ], [ 0, 1 ], [ 0, 1, 1, 2 ], [ 0.5, 0.5 ], 0 );
printf "bilinear: value %.4f dx %.4f dy %.4f\n", @{$grid}{qw(value dx dy)};

my @bad = ( 0, 2, 1 );
if ( !eval { check_grid( 'x', \@bad, 2 ); 1 } ) {
    my $error = $@;
    if ( ref $error && $error->isa('Math::RiceMath::Interp::Error::NotIncreasing') ) {
        print 'error: ', ref $error, "\n";
    }
}

1;
