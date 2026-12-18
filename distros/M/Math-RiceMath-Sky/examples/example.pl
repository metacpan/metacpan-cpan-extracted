package main;

use strict;
use warnings;
use Carp                qw(croak);
use Math::RiceMath::Sky qw(julian_day mean_obliquity sun_position moon_illumination sun_rise_set);

my $jd = julian_day( 2024, 3, 20.0 );
printf "UT1 start: %.1f\n",                      $jd;
printf "Mean obliquity at TT start: %.6f rad\n", mean_obliquity( $jd + 69.0 / 86400 );
my $sun = sun_position( $jd + 69.0 / 86400 );
printf "Sun distance: %.6f au\n", $sun->{distance};
my $moon = moon_illumination( $jd + 69.0 / 86400 );
printf "Moon illuminated fraction: %.6f\n", $moon->{illuminated_fraction};
my $events = sun_rise_set( $jd, 69.0, 0.9, 0.0 );

if ( $events->{has_rise} ) {
    printf "Sunrise: %.6f UT1 JD\n", $events->{rise};
}
else {
    print "Sunrise: absent\n";
}

my $ok = eval { julian_day( 2024, 13, 1 ); 1 };
if ( !$ok ) {
    my $error = $@;
    if ( ref $error && $error->isa('Math::RiceMath::Sky::Error::InvalidInput') ) {
        printf "Caught %s: %s at argument %d\n", $error->kind_name, $error->field, $error->position;
    }
    else {
        croak $error;
    }
}

1;
