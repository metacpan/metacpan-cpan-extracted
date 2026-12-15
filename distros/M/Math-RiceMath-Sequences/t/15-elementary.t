package main;

use strict;
use warnings;
use Test2::V0;
use File::Spec ();
use FindBin    ();
use lib File::Spec->catdir( $FindBin::Bin, 'lib' );
use Fixture qw(read_rows error_matches);
use Math::BigInt;
use Math::RiceMath::Sequences qw(factorial double_factorial subfactorial polygonal pyramidal
    polygonal_index euler_transform inverse_euler_transform fibonacci lucas fibonacci_into fibonacci_index);

my $path = File::Spec->catfile( $FindBin::Bin, 'fixtures', 'values.tsv' );
my %call = map { $_ => __PACKAGE__->can($_) } qw(factorial double_factorial subfactorial
    polygonal pyramidal polygonal_index fibonacci lucas fibonacci_index);
$call{fibonacci_into} = sub {
    my @out = (0) x $_[0];
    fibonacci_into( \@out );
    return '[' . join( ',', @out ) . ']';
};

for my $name (qw(euler_transform inverse_euler_transform)) {
    my $code = __PACKAGE__->can($name);
    $call{$name} = sub {
        my ( $list, $ol, $wl ) = @_;
        $list =~ s/[\[\]]//gxms;
        my @a    = length $list ? split /,/xms, $list : ();
        my @out  = (0) x $ol;
        my @work = (0) x $wl;
        $code->( \@a, \@out, \@work );
        return '[' . join( ',', @out[ 0 .. $#a ] ) . ']';
    };
}
my %counts;

# Given generated rows, when the ports run, then exact outputs and Rust error variants agree.
for my $row ( @{ read_rows($path) } ) {
    my $code = $call{ $row->{function} } or next;
    $counts{ $row->{function} }++;
    my $got   = eval { $code->( split /;/xms, $row->{args} ) };
    my $err   = $@;
    my $label = "$row->{function}($row->{args})";
    if ( defined $row->{error} ) {
        ok( error_matches( $row->{error}, $err ), "$label error" ) or diag("$err");
        next;
    }
    is( $err,                         q{},       "$label succeeds" );
    is( defined $got ? $got : 'none', $row->{o}, "$label exact" );
    is( $got,                         $row->{x}, "$label route X" ) if defined $row->{x};
}
is( [ sort keys %counts ], [ sort keys %call ], 'all twelve functions replayed' );
my $total = 0;
$total += $_ for values %counts;
is( $total, 1000, 'all fixture rows replayed' );

# Given Rust edge inputs, when called, then empty cases, membership and overflow agree.
is( factorial(0),            '1', 'empty factorial' );
is( double_factorial(0),     '1', 'empty double factorial' );
is( subfactorial(1),         '0', 'singleton derangement' );
is( polygonal( 3, 0 ),       '0', 'zero polygonal' );
is( pyramidal( 4, 0 ),       '0', 'zero pyramid' );
is( polygonal_index( 3, 0 ), '0', 'zero membership' );
is( fibonacci(0),            '0', 'F zero' );
is( lucas(1),                '1', 'L one' );
is( fibonacci_index(1),      1,   'first repeated term' );
my @empty;
fibonacci_into( \@empty );
is( \@empty, [], 'empty prefix' );

for my $code ( \&factorial, \&double_factorial, \&subfactorial, \&fibonacci, \&lucas ) {
    ok( error_matches( 'Overflow', dies { $code->(4_294_967_295) } ),
        'large index stops at overflow' );
}
for my $code ( \&polygonal, \&pyramidal, \&polygonal_index ) {
    ok( error_matches( 'InvalidInput:s', dies { $code->( 2, 0 ) } ),
        'sides checked even for zero' );
}

# Given disjoint buffers, when each transform runs, then tails and input stay unchanged.
for my $code ( \&euler_transform, \&inverse_euler_transform ) {
    my @a    = ( 1, -1, 2, 0 );
    my @out  = (0) x 5;
    my @work = (0) x 5;
    $out[-1] = $work[-1] = 123;
    $code->( \@a, \@out, \@work );
    is( \@a, [ 1, -1, 2, 0 ], 'input unchanged' );
    is( [ $out[-1], $work[-1] ], [ 123, 123 ], 'tails unchanged' );
    ok( error_matches( 'InvalidInput:out', dies { $code->( [1], [], [] ) } ), 'out checked first' );
    ok( error_matches( 'InvalidInput:work', dies { $code->( [1], [123], [] ) } ),
        'work checked second' );
    $code->( [], [], [] );
}
my @b    = (0) x 4;
my @a    = (0) x 4;
my @work = (0) x 4;
euler_transform( [ 1, -1, 2, 0 ], \@b, \@work );
inverse_euler_transform( \@b, \@a, \@work );
is( \@a, [ 1, -1, 2, 0 ], 'signed round trip' );
my $min = Math::BigInt->new(2)->bpow(127)->bneg->bstr;
ok( error_matches( 'Overflow', dies { inverse_euler_transform( [ 0, $min ], \@a, \@work ) } ),
    'signed product overflow' );
done_testing;

1;
