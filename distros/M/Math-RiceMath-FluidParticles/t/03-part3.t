#!/usr/bin/perl
use strict;
use warnings;

use Carp qw(croak);
use Test2::V0;
use Math::RiceMath::FluidParticles ();

# The expected bits are the results of the Rust core that the gate writes with the example
# fixture_results (one run of the Rust functions over the generated fixtures); no value is typed here.
my $results = $ENV{RICEMATH_FLUID_PARTICLES_RESULTS};
skip_all 'RICEMATH_FLUID_PARTICLES_RESULTS is not set' if !defined $results || !-r $results;

my $pkg = 'Math::RiceMath::FluidParticles';
my @law = qw(stokes oseen schiller_naumann clift_gauvin haider_levenspiel morrison cheng
    khan_richardson swamee_ojha rouse haider_levenspiel_shape ganser);

# Functions that have rows in the Rust results, for each module.
my %module = (
    hindered => [
        qw(richardson_zaki_exponent garside_al_dibouni_exponent rowe_exponent
            hindered_settling_velocity expanded_bed_voidage)
    ],
    numbers    => [qw(particle_reynolds_number packed_bed_reynolds_number archimedes_number)],
    packed_bed => [
        qw(ergun_pressure_gradient kta_pressure_gradient kozeny_carman_pressure_gradient
            ergun_superficial_velocity)
    ],
    terminal   => [qw(stokes_terminal_velocity terminal_reynolds_number terminal_velocity)],
    drag_shape => [qw(haider_levenspiel_shape_drag_coefficient ganser_drag_coefficient)],
    law        => [qw(drag_coefficient settling_velocity)],
    transient  => [qw(stokes_relaxation_time stokes_transient_velocity stokes_transient_distance)],
);

# Functions that the Rust results do not cover yet: they are checked for the error path only.
my @no_rows = qw(francis_wall_factor haberman_sayre_wall_factor munroe_wall_factor
    di_felice_wall_factor dimensionless_diameter dimensionless_velocity stokes_number
    ferguson_church_dimensionless_velocity hadamard_rybczynski_factor
    hadamard_rybczynski_drag_coefficient hadamard_rybczynski_terminal_velocity
    holzer_sommerfeld_drag_coefficient tran_cong_drag_coefficient);

my ( %good, %bad );
read_results();

sub read_results {
    open my $fh, '<', $results or croak "$results: $!";
    my @lines = <$fh>;
    close $fh or croak "$results: $!";
    for my $line (@lines) {
        chomp $line;
        my ( $tag, $prec, $name, undef, $enc, $status, $result, $field ) = split /\t/xms, $line;
        next if !defined $tag || $tag ne 'R';
        my $row = {
            args   => [ map { unpack 'd>', pack 'H16', $_ } split /,/xms, $enc ],
            status => $status,
            result => $result,
            field  => $field
        };
        if   ( $status == 0 ) { push @{ $good{$prec}{$name} }, $row }
        else                  { push @{ $bad{$prec}{$name} },  $row }
    }
    return;
}

sub bits { return unpack 'H16', pack 'd>', shift }

# Calls the function of a result row. A row of a law function starts with the law code and the
# sphericity; a row of a callback function ends with the maximum Reynolds number.
sub run_row {
    my ( $name, $prec, $row ) = @_;
    my $code = $pkg->can( $prec eq 'f32' ? "${name}_f32" : $name ) or croak "no $name";
    my @arg  = @{ $row->{args} };
    return $code->(@arg) if $name !~ /^(?:drag_coefficient|settling_velocity|terminal_)/xms;
    my ( $number, $shape ) = splice @arg, 0, 2;
    my $law = $number >= 10 ? [ $law[$number], $shape ] : $law[$number];
    return $code->( $law, @arg ) if $name !~ /^terminal_/xms;
    my $maximum = pop @arg;
    my $drag    = $pkg->can( $prec eq 'f32' ? 'drag_coefficient_f32' : 'drag_coefficient' );
    return $code->( @arg, $maximum, sub { $drag->( $law, shift ) } );
}

for my $mod ( sort keys %module ) {
    for my $base ( @{ $module{$mod} } ) {
        for my $prec (qw(f64 f32)) {
            my $name = $prec eq 'f32' ? "${base}_f32" : $base;
            ok( $pkg->can($name), "$name exists" ) or next;
            my @rows = @{ $good{$prec}{$base} // [] };
            ok( @rows >= 2, "$name has two valid fixture rows" );
            for my $row ( @rows[ 0 .. 1 ] ) {
                next if !$row;
                is( bits( run_row( $base, $prec, $row ) ),
                    $row->{result}, "$name: Rust bits for @{ $row->{args} }" );
            }
        }
    }
}

# One error case for each module: the class, and the fields of the C detail.
my %class = ( 1 => 'InvalidInput', 2 => 'OutOfRange', 3 => 'NoValue' );
for my $mod ( sort keys %module ) {
    my ($base) = @{ $module{$mod} };
    my ($row)  = grep { ( $_->{status} & 255 ) <= 3 } @{ $bad{f64}{$base} // [] };
    ok( $row, "$mod: an error row for $base" ) or next;
    my $kind = $row->{status} & 255;
    my $err  = dies { run_row( $base, 'f64', $row ) };
    my $want = "Math::RiceMath::FluidParticles::Error::$class{$kind}";
    isa_ok( $err, [ $want, 'Math::RiceMath::FluidParticles::Error' ], "$mod: class" );
    is( $err->status, $row->{status},                              "$mod: status" );
    is( $err->kind,   $kind,                                       "$mod: kind" );
    is( $err->field,  $row->{field} eq q{-} ? q{} : $row->{field}, "$mod: field of the C detail" );
    is( $err->position, ( $row->{status} >> 8 ) - 1,               "$mod: position" );
    like( $err->reason, qr/\S/xms, "$mod: reason" );
}

# A NaN input is refused through the C detail, in both precisions.
my %arity = (
    francis_wall_factor                    => 1,
    haberman_sayre_wall_factor             => 1,
    munroe_wall_factor                     => 1,
    di_felice_wall_factor                  => 2,
    dimensionless_diameter                 => 5,
    dimensionless_velocity                 => 5,
    stokes_number                          => 5,
    ferguson_church_dimensionless_velocity => 3,
    hadamard_rybczynski_factor             => 1,
    hadamard_rybczynski_drag_coefficient   => 2,
    hadamard_rybczynski_terminal_velocity  => 6,
    holzer_sommerfeld_drag_coefficient     => 3,
    tran_cong_drag_coefficient             => 3,
);
for my $base (@no_rows) {
    for my $name ( $base, "${base}_f32" ) {
        my $code = $pkg->can($name) or do { fail("$name exists"); next };
        my $err  = dies { $code->( ( 'NaN' + 0 ) x $arity{$base} ) };
        isa_ok( $err, ['Math::RiceMath::FluidParticles::Error'], "$name: NaN is refused" );
        like( $err->field, qr/\S/xms, "$name: the C detail names the field" );
    }
}

# A callback that dies: the exception comes back unchanged, and the library gets NaN.
my $boom = { why => 'drag died' };
my $got  = dies {
    $pkg->can('terminal_reynolds_number')->(
        1.0, 1.0,
        sub {
            die $boom;    ## no critic (ErrorHandling::RequireCarping) -- test the original exception across the callback boundary
        }
    );
};
is( $got, $boom, 'a die in the callback is thrown again unchanged' );
my $nan_err = dies {
    $pkg->can('terminal_reynolds_number')->( 1.0, 1.0, sub { return 'NaN' + 0 } )
};
isa_ok( $nan_err, ['Math::RiceMath::FluidParticles::Error'],
    'a NaN from the callback is an error' );

# Every exported name has POD.
open my $pm, '<', $INC{'Math/RiceMath/FluidParticles.pm'} or croak "pod: $!";
my $text = do { local $/ = undef; <$pm> };
close $pm or croak "pod: $!";
my @heads  = $text =~ /^=head2[^\S\n]+(.*?)(?=\n\n)/gsxm;
my @export = @Math::RiceMath::FluidParticles::EXPORT_OK;
ok( @export >= 98, 'names are exported' );
for my $name (@export) {
    ok( ( scalar grep {/(?<![\w])\Q$name\E(?![\w])/xms} @heads ), "POD for $name" );
}

done_testing;
