package main;

use strict;
use warnings;
use File::Spec;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Carp qw(croak);
use Test2::V0;
use Math::RiceMath::FluidFriction;
use Replay qw(read_results call_row argument_names);

# Given the variable is unset, then the test fails with a message that names it.
my $path     = $ENV{RICEMATH_FLUID_FRICTION_RESULTS};
my $in_clone = -e File::Spec->catfile( $Bin, File::Spec->updir, File::Spec->updir, '.git' );
if ( !$in_clone && !defined $path ) {
    plan( skip_all => 'RICEMATH_FLUID_FRICTION_RESULTS is unset outside a git clone' );
}
if ( !defined $path || !-f $path ) {
    croak 'RICEMATH_FLUID_FRICTION_RESULTS must name the fixture results file of the Rust core';
}

my $FULL = 'Math::RiceMath::FluidFriction';
my ( $rows, $end ) = read_results($path);
my ( @diffs, %seen, $checked );
my $detailed = 0;

for my $row ( @{$rows} ) {
    $seen{"$row->{prec}/$row->{name}"}++;
    my ( $status, $value, $details ) = call_row( $FULL, $row );
    my @bad;
    push @bad, "status $status != $row->{status}" if $status != $row->{status};
    push @bad, "bits $value != $row->{value}"     if $value ne $row->{value};
    if ( $row->{details} ) {
        $detailed++;

        # The Perl error holds the field from its position; the reason is compared when present.
        my ( $field, $reason ) = @{$details};
        push @bad, "field $field != $row->{details}[0]" if $field ne $row->{details}[0];
        push @bad, "reason $reason != $row->{details}[1]"
            if $reason ne q{-} && $reason ne $row->{details}[1];
    }
    $checked++;
    push @diffs, "$row->{kind} $row->{prec} $row->{name}: " . join q{; }, @bad if @bad;
}

note "replayed $checked lines, $detailed with detail fields";
note "difference: $_" for @diffs[ 0 .. ( @diffs > 10 ? 9 : $#diffs ) ];
note 'differences: ' . scalar @diffs;

# Given the results file, when every line is replayed, then status, bits and details agree.
is( scalar @diffs, 0, 'every replayed line equals the Rust core' );

# Given the file, when counted, then the line count equals END.
ok( defined $end, 'END line present' );
is( scalar @{$rows}, $end, 'line count equals END' );

# Given the file, then every function has a line in both precisions.
my @names = grep { defined argument_names($_) } qw(
    laminar blasius prandtl_von_karman_nikuradse von_karman friction_factor_with
    darcy_weisbach one_phase_dp friction_factor colebrook clamond moody alshul_1952
    wood_1966 churchill_1973 eck_1973 jain_1976 swamee_jain_1976 churchill_1977
    chen_1979 round_1980 shacham_1980 barr_1981 zigrang_sylvester_1 zigrang_sylvester_2
    haaland serghides_1 serghides_2 tsal_1989 manadilli_1997 romeo_2002
    sonnad_goudar_2006 rao_kumar_2007 buzzelli_2008 avci_karagoz_2009
    papaevangelo_2010 brkic_2011_1 brkic_2011_2 fang_2011
);
is( scalar @names, 38, 'name list has 38 entries' );

for my $name (@names) {
    for my $prec (qw(f64 f32)) {
        ok( $seen{"$prec/$name"}, "$name has a $prec line" );
    }
}

done_testing;

1;
