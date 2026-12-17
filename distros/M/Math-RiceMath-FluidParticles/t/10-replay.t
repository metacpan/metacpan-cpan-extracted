#!/usr/bin/perl
use strict;
use warnings;

use FindBin ();
use lib "$FindBin::Bin/lib";
use Test2::V0;
use Replay qw(read_results replay_row function_names);

# The expected values are the results of the Rust core that the gate writes with the example
# fixture_results; no value is typed here.
my $path = $ENV{RICEMATH_FLUID_PARTICLES_RESULTS};
plan( skip_all => 'repository checkout or RICEMATH_FLUID_PARTICLES_RESULTS required' )
    if ( !defined $path || !length $path ) && !-e "$FindBin::Bin/../../.git";
die "RICEMATH_FLUID_PARTICLES_RESULTS is not set: it must name the file of Rust fixture results\n"
    if !defined $path || !length $path;
die "RICEMATH_FLUID_PARTICLES_RESULTS names a file that is not readable: $path\n" if !-r $path;

my ( $rows, $end ) = read_results($path);

# The expanded wasm stream includes these exact functions, not yet bound by Perl.
my %unbound = map { $_ => 1 } qw(
    almedeij_drag_coefficient ceylan_drag_coefficient engelund_hansen_drag_coefficient
    graf_drag_coefficient mikhailov_freire_drag_coefficient wen_yu_voidage_inertial
    wen_yu_voidage_viscous fluidized_bed_pressure_drop bed_height_at_voidage
    richardson_minimum_fluidization_reynolds saxena_vogel_minimum_fluidization_reynolds
    babu_minimum_fluidization_reynolds thonglimp_minimum_fluidization_reynolds
);

# Given the fixture results, when bound R lines replay, then status, bits and field agree.
my ( @difference, %seen, %count );
for my $row ( @{$rows} ) {
    my ( undef, $type, $name, $id, undef, @want ) = @{$row};
    $count{$type}++;
    $seen{$name}{$type}++;
    next if $unbound{$name};
    my $got = eval { replay_row($row) };
    if ( !$got ) {
        push @difference, "$type $name $id: $@";
        next;
    }
    my @field = qw(status result field);
    for my $index ( 0 .. 2 ) {
        next if $got->[$index] eq $want[$index];
        push @difference, "$type $name $id: $field[$index] $got->[$index] != $want[$index]";
    }
}
note $_ for @difference[ 0 .. ( $#difference < 9 ? $#difference : 9 ) ];
note 'stream ' . scalar( @{$rows} ) . ', differences ' . scalar @difference;
is( scalar @difference, 0, 'every bound R line has the same status, bits and detail field' );

# Given the file, when counted, then the R count equals END and every function has a line.
is( scalar @{$rows},      $end, 'the R count equals END' );
is( $end,                 4662, 'expanded stream has 4662 rows (previously 4322)' );
is( \%count,              { f64 => 2332, f32 => 2330 }, 'expanded precision counts' );
is( scalar keys %seen,    49, 'expanded stream has 49 functions (previously 36)' );
is( scalar keys %unbound, 13, 'exactly 13 unbound functions' );
is( scalar( grep { !$unbound{ $_->[2] } } @{$rows} ),
    4322, 'all original bound rows still replay' );
my @function = function_names();
is( scalar @function,                    36, 'all 36 Perl functions remain bound' );
is( [ grep { $unbound{$_} } @function ], [], 'bound functions cannot be skipped' );
is( [ grep { !$seen{$_} } @function ],   [], 'every function has a line' );
is( [ grep { !$seen{$_}{f64} || !$seen{$_}{f32} } @function ],
    [], 'every function has both precisions' );
is( [ sort keys %seen ], [ sort @function, keys %unbound ], 'every name is in the table' );

done_testing;
