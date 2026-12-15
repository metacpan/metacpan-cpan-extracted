package main;

use strict;
use warnings;
use Scalar::Util              qw(blessed);
use Carp                      qw(croak);
use Math::RiceMath::UnitsGlue qw(find_unit power convert_exact Rational convert_text
    parse_unit format_base root);

my $foot = find_unit('ft');
printf "foot factor: %.8g\n",        $foot->value;
printf "square foot factor: %.8g\n", power( $foot, 2 )->value;
my $exact = convert_exact( Rational->from_int(3), $foot, find_unit('m') );
printf "3 ft in m (exact): %s\n",       $exact->to_string;
printf "32 degF in degC (f32): %.8g\n", convert_text( 32, 'degF', 'degC', 'f32' );
my $force  = parse_unit('kg*m/s^2');
my $buffer = "\0" x 32;
printf "force base: %s\n", format_base( $force->dimension, \$buffer );

my $ok    = eval { root( $foot, 0 ); 1 };
my $error = $@;
croak 'expected InvalidInput' if $ok;
if ( blessed($error) && $error->isa('Math::RiceMath::UnitsGlue::Error::InvalidInput') ) {
    printf "root error: %s field=%s reason=%s\n", $error->kind, $error->name, $error->reason;
}
else { croak $error; }

1;
