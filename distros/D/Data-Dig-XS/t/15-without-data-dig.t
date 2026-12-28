use strict;
use warnings;

# Data::Dig::XS loaded on its own, without Data::Dig, which nothing here loads

use Test::More tests => 3;

use Data::Dig::XS;

my $order = { customer => { city => 'Oakland' } };

is( Data::Dig::XS::dig( $order, qw(customer city) ), 'Oakland', 'an ordinary walk needs no Data::Dig' );

for my $function_name (qw(dig dig_m)) {
    my $function = Data::Dig::XS->can($function_name);

    my $line     = __LINE__ + 1;
    my $error    = eval { $function->( $order, undef ); 1 } ? 'lived' : $@;
    my $expected = "Data::Dig::XS needs Data::Dig for this call: load Data::Dig, and call its $function_name";

    is( $error, "$expected at ${\__FILE__} line $line.\n", "$function_name(...) says to load Data::Dig when it needs it" );
}
