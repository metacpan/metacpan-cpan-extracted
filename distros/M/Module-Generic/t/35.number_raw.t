#!/usr/local/bin/perl
##----------------------------------------------------------------------------
## Module::Generic - t/number_raw.t
## Tests for the _set_get_number helper method in Module::Generic
## Verifies that the method operates properly with the constraint specified.
##----------------------------------------------------------------------------
BEGIN
{
    use strict;
    use warnings;
    use Cwd qw( abs_path );
    use lib abs_path( './lib' );
    use vars qw( $DEBUG );
    use Test::More qw( no_plan );
    use Module::Generic;
    our $DEBUG = exists( $ENV{AUTHOR_TESTING} ) ? $ENV{AUTHOR_TESTING} : 0;
};

use strict;
use warnings;

# Ensure we can load Module::Generic at all
# use_ok( 'Module::Generic' ) or BAIL_OUT( "Cannot load Module::Generic" );

my $obj = Module::Generic->new( debug => $DEBUG );
BAIL_OUT( 'Could not create a Module::Generic object' ) unless( defined( $obj ) );
my $opts = { field => 'number', constraint => 'unsigned_long_integer', raw => 1, undef_ok => 1 };

foreach my $value ( 0, 1, 5_242_880, 4_294_967_295 )
{
    my $rv = $obj->_set_get_number( $opts, $value );
    isa_ok( $rv, 'Module::Generic::Number' );
    is( "$rv", "$value", "Accepted $value" );
}
foreach my $value ( -1, 1.5, '4294967296', '123abc', '4,294,967,296', '', '01', '+1', "1\n", '1e2', [] )
{
    no warnings 'Module::Generic';
    my $rv = $obj->_set_get_number( $opts, $value );
    ok( !defined( $rv ), 'Rejected invalid input' );
    ok( $obj->error, 'Recorded an error' );
    my $current = $obj->_set_get_number( $opts );
    is( "$current", '4294967295', 'Preserved the previous value' );
}
my $rv = $obj->_set_get_number( $opts, undef );
ok( !defined( $rv ), 'Cleared the value' );
ok( !$obj->error, 'Clearing the value is not an error' );
$rv = $obj->_set_get_number( $opts );
ok( !defined( $rv ), 'Getter returns undef' );

foreach my $case (
    [ 'long', -2_147_483_648, 2_147_483_647 ],
    [ 'short', -32_768, 32_767 ],
    [ 'signed_byte', -128, 127 ],
    [ 'unsigned_byte', 0, 255 ],
    [ 'unsigned_short', 0, 65_535 ],
    [ 'unsigned_long', 0, 4_294_967_295 ],
)
{
    my( $name, $min, $max ) = @$case;
    foreach my $alias ( $name, "${name}_int", "${name}_integer" )
    {
        my $def = { %$opts, constraint => $alias };
        foreach my $value ( $min, $max )
        {
            my $rv = $obj->_set_get_number( $def, $value );
            ok( defined( $rv ), "$alias accepts $value" );
            is( "$rv", "$value", 'Stored the accepted value' );
        }
        foreach my $value ( $min - 1, $max + 1 )
        {
            no warnings 'Module::Generic';
            my $rv = $obj->_set_get_number( $def, $value );
            ok( !defined( $rv ), "$alias rejects $value" );
            ok( $obj->error, 'Recorded a range or constraint error' );
        }
    }
}

{
    no warnings 'Module::Generic';
    $rv = $obj->_set_get_number({ %$opts, constraint => 'unsigned_long_integar' }, 42 );
    ok( !defined( $rv ) && $obj->error, 'Unknown constraint is rejected in raw mode' );
    $rv = $obj->_set_get_number({ %$opts, undef_ok => 0 }, undef );
    ok( !defined( $rv ) && $obj->error, 'Explicit undef_ok false rejects undef' );
    $rv = $obj->_set_get_number({ field => 'number', constraint => 'unsigned_long', raw => 1 }, undef );
    ok( !defined( $rv ) && !$obj->error, 'Omitted undef_ok permits undef' );
}

foreach my $def ( { field => 'number', constraint => 'unsigned_long' }, { field => 'number', constraint => 'unsigned_long', raw => 0 } )
{
    my $rv = $obj->_set_get_number( $def, '01' );
    ok( defined( $rv ), 'Historical numeric validation permits leading zeroes' );
    is( 0 + $rv, 1, 'Historical value is numerically one' );
}

my $calls = 0;
my $def = { %$opts, check => sub { $calls++; return(1); } };
{
    no warnings 'Module::Generic';
    $rv = $obj->_set_get_number( $def, '42x' );
    ok( !defined( $rv ), 'Raw constraint rejects before custom check' );
}
is( $calls, 0, 'Custom check was not called' );
$rv = $obj->_set_get_number( $def, 42 );
ok( defined( $rv ), 'Valid input accepted by custom check' );
is( $calls, 1, 'Custom check was called once' );

{
    no warnings 'Module::Generic';
    $rv = $obj->_set_get_number( $opts, bless( {}, 'RawNumberMismatch' ) );
    ok( !defined( $rv ), 'String outside the allowed range cannot use a different numeric overload to bypass the check' );
}
$rv = $obj->_set_get_number( $opts, bless( {}, 'RawNumberValid' ) );
ok( defined( $rv ), 'Valid string representation accepted despite a different numeric overload' );
is( "$rv", '42', 'Stored the validated representation' );

done_testing();

package
    RawNumberMismatch;  # Hide from CPAN
use overload '""' => sub { return('4294967296'); }, '0+' => sub { return(1); }, fallback => 1;

package
    RawNumberValid;  # Hide from CPAN
use overload '""' => sub { return('42'); }, '0+' => sub { return(4_294_967_296); }, fallback => 1;

__END__
