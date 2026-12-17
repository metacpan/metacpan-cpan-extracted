package main;

use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use Math::RiceMath::FluidFriction;

# Expected bits come from one run of the Rust core example fixture_results.
# The gate supplies that run; f32 comparisons round via pack 'f>'.
my $results = $ENV{RICEMATH_FLUID_FRICTION_RESULTS};
if ( !defined $results || !-f $results ) {
    skip_all('RICEMATH_FLUID_FRICTION_RESULTS is not set');
}
my $FULL = 'Math::RiceMath::FluidFriction';
my %PACK = ( f64 => 'd>', f32 => 'f>' );
my %ARGS = (
    sonnad_goudar_2006           => [qw(re ed)],
    rao_kumar_2007               => [qw(re ed)],
    buzzelli_2008                => [qw(re ed)],
    avci_karagoz_2009            => [qw(re ed)],
    papaevangelo_2010            => [qw(re ed)],
    brkic_2011_1                 => [qw(re ed)],
    brkic_2011_2                 => [qw(re ed)],
    fang_2011                    => [qw(re ed)],
    laminar                      => [qw(re)],
    clamond                      => [qw(re ed)],
    blasius                      => [qw(re)],
    prandtl_von_karman_nikuradse => [qw(re)],
    von_karman                   => [qw(ed)],
    friction_factor              => [qw(re ed)],
    friction_factor_with         => [qw(method re ed)],
    darcy_weisbach               => [qw(fd l d rho v)],
    one_phase_dp                 => [qw(m rho mu d roughness l)],
);

sub from_bits {
    my ( $prec, $bits ) = @_;
    return unpack $PACK{$prec}, pack 'H*', $bits;
}

sub read_rows {
    open my $fh, '<', $results or croak "results: $!";
    my @lines = <$fh>;
    close $fh or croak "results: $!";
    my %rows;
    for my $line (@lines) {
        my ( $prec, $name, $row ) = parse_row($line);
        next if !defined $row;
        my $bucket = $rows{"$prec/$name"} //= [];
        push @{$bucket}, $row if @{$bucket} < 2;
    }
    return %rows;
}

sub parse_row {
    my ($line) = @_;
    chomp $line;
    my ( $kind, $prec, @fields ) = split /\t/xms, $line;
    return if !exists $PACK{$prec};
    my ( $name, @input );
    my $value  = pop @fields;
    my $status = pop @fields;
    return if $status != 0;

    if ( $kind eq 'F' || $kind eq 'W' ) {
        my ( $method, $re, $ed ) = @fields;
        $name = $kind eq 'W' ? 'friction_factor_with' : $method;
        return if !exists $ARGS{$name};
        return if $kind eq 'W' && $method ne 'clamond';
        my %bits = ( re => $re, ed => $ed );
        @input
            = $kind eq 'W'
            ? ( 2, from_bits( $prec, $re ), from_bits( $prec, $ed ) )
            : map { from_bits( $prec, $bits{$_} ) } @{ $ARGS{$name} };
    }
    elsif ( $kind eq 'P' || $kind eq 'Q' ) {
        $name  = $kind eq 'P' ? 'one_phase_dp' : 'darcy_weisbach';
        @input = map { from_bits( $prec, $_ ) } @fields;
    }
    else {
        return;
    }
    return ( $prec, $name, { input => \@input, value => $value } );
}

my %rows = read_rows();

# Given the native Rust run, when every new entry is called, then its bits agree.
sub check_values {
    for my $name ( sort keys %ARGS ) {
        for my $prec ( sort keys %PACK ) {
            my $export = $name . ( $prec eq 'f32' ? '_f32' : q{} );
            my $code   = $FULL->can($export);
            ok( $code, "$export exists" ) or next;
            my $samples = $rows{"$prec/$name"} || [];
            is( scalar @{$samples}, 2, "$export has two Rust results" );
            for my $row ( @{$samples} ) {
                my $got = $code->( @{ $row->{input} } );
                is( unpack( 'H*', pack $PACK{$prec}, $got ), $row->{value}, "$export Rust bits" );
            }
            like( dies { $code->() }, qr/expects/xms, "$export checks arity" );
        }
    }

    return;
}

check_values();

# Given invalid inputs in each module, then class and C detail fields survive.
my @errors = (
    [ sonnad_goudar_2006   => [ 0, 0 ],                 257,  'invalid_input',  'InvalidInput' ],
    [ papaevangelo_2010    => [ 1e5, -1 ],              513,  'invalid_input',  'InvalidInput' ],
    [ laminar              => [ 0],                     257,  'invalid_input',  'InvalidInput' ],
    [ von_karman           => [-1],                     257,  'invalid_input',  'InvalidInput' ],
    [ friction_factor      => [ 0, 0 ],                 257,  'invalid_input',  'InvalidInput' ],
    [ friction_factor_with => [ 2, 0, 0 ],              513,  'invalid_input',  'InvalidInput' ],
    [ friction_factor_with => [ 2, 1e5, -1 ],           769,  'invalid_input',  'InvalidInput' ],
    [ friction_factor_with => [ -1, 1e5, 0 ],           6,    'unknown_method', 'UnknownMethod' ],
    [ darcy_weisbach       => [ 0.02, 1, 0, 1000, 1 ],  769,  'invalid_input',  'InvalidInput' ],
    [ one_phase_dp   => [ 1, 1000, 0.001, 0.1, -1, 1 ], 1281, 'invalid_input',  'InvalidInput' ],
    [ darcy_weisbach => [ 0.02, 1, 0.1, 1000, 0 ],      2,    'no_value',       'NoValue' ],
);
for my $case (@errors) {
    my ( $name, $input, $status, $kind_name, $class ) = @{$case};
    for my $suffix ( q{}, '_f32' ) {
        my $code = $FULL->can("$name$suffix");
        next if !$code;
        my $err = dies { $code->( @{$input} ) };
        isa_ok( $err, ["${FULL}::Error::$class"], "$name$suffix error class" );
        next if !ref $err;
        is( $err->status,    $status,              "$name$suffix status" );
        is( $err->kind,      $status & 0xFF,       "$name$suffix kind" );
        is( $err->kind_name, $kind_name,           "$name$suffix kind name" );
        is( $err->position,  ( $status >> 8 ) - 1, "$name$suffix input position" );
    }
}

# Dispatcher boundary and integer method handling in both precisions.
for my $suffix ( q{}, '_f32' ) {
    my $dispatch = $FULL->can("friction_factor$suffix");
    my $with     = $FULL->can("friction_factor_with$suffix");
    my $laminar  = $FULL->can("laminar$suffix");
    my $clamond  = $FULL->can("clamond$suffix");
    my $fang     = $FULL->can("fang_2011$suffix");
    next if !$dispatch || !$with || !$laminar || !$clamond || !$fang;
    is( $dispatch->( 2039, 0 ),   $laminar->(2039),      'below transition is laminar' );
    is( $dispatch->( 2040, 0 ),   $clamond->( 2040, 0 ), 'at transition is Clamond' );
    is( $with->( 33, 2039, 0 ),   $laminar->(2039), 'method 33 selects laminar below transition' );
    is( $with->( 33, 1e5, 1e-4 ), $fang->( 1e5, 1e-4 ), 'method 33 selects Fang above transition' );
}

# Given EXPORT_OK, then every name has POD, including single-precision twins.
open my $pm, '<', $INC{'Math/RiceMath/FluidFriction.pm'} or croak "pm: $!";
my $text = do { local $/ = undef; <$pm> };
close $pm or croak "pm: $!";
for my $export (@Math::RiceMath::FluidFriction::EXPORT_OK) {
    ok( $text =~ m{^=head2\s+\Q$export\E\(|C<\Q$export\E>}xms, "$export has POD" );
}

done_testing;

1;
