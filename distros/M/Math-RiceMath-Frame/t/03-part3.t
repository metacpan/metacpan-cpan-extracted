package main;
use 5.020;
use strict;
use warnings;
use autodie qw(open close);
use Test2::V0;
use File::Spec;
use FindBin qw($Bin);
use Math::RiceMath::Frame;

sub check_environment {
    plan( skip_all => 'repository results required' )
        if !-e File::Spec->catfile( $Bin, '..', '..', '.git' )
        && !length( $ENV{RICEMATH_FRAME_RESULTS} // q{} );
    return;
}
check_environment();

my %functions = (
    11 => 'fef_linear',
    12 => 'fef_axial_uniform',
    13 => 'fef_axial_point',
    14 => 'fef_thermal',
    15 => 'section_forces',
    16 => 'section_deflection',
    21 => 'truss_solve',
    22 => 'bar_forces',
    23 => 'frame_solve',
    24 => 'member_end_forces',
    25 => 'section_forces_point',
    26 => 'section_forces_linear',
    27 => 'section_forces_couple',
    28 => 'section_deflection_point',
    29 => 'section_deflection_couple',
    30 => 'section_deflection_linear',
    33 => 'frame_solve_with_axial',
    34 => 'frame_solve_p_delta',
    35 => 'frame_solve_prescribed',
    41 => 'truss_solve_imposed',
    42 => 'bar_forces_imposed',
);
my %seen;
my %arrays = ( q => 6, d => 6, load => 4 );

sub model {
    my ( $raw, $truss ) = @_;
    my @keys = ( 'nodes', $truss ? 'bars' : 'members', 'supports', 'loads' );
    push @keys, 'member_loads' if !$truss;
    my @counts = splice @{$raw}, 0, scalar @keys;
    my @widths = ( 2, $truss ? 4 : 6, 7, 4, 7 );
    my %model;
    for my $j ( 0 .. $#keys ) {
        $model{ $keys[$j] } = [ map { [ splice @{$raw}, 0, $widths[$j] ] } 1 .. $counts[$j] ];
    }
    return \%model;
}

sub inputs {
    my ( $base, $raw ) = @_;
    my @args;
    my $truss = $base =~ /(?:truss|bar_forces)/msx;
    if ( $base =~ /(?:solve|forces)/msx && $base !~ /\Asection/msx ) {
        my $m  = model( $raw, $truss );
        my $n  = @{ $m->{nodes} } * ( $truss ? 2 : 3 );
        my $ne = @{ $m->{ $truss ? 'bars' : 'members' } };
        push @args, $m;
        push @args, splice @{$raw}, 0, 2 if $base eq 'frame_solve_p_delta';
        if ( $base =~ /imposed/msx ) {
            my $count = shift @{$raw};
            push @args, [ splice @{$raw}, 0, $count ];
        }
        push @args, [ splice @{$raw}, 0, $ne ] if $base eq 'frame_solve_with_axial';
        push @args, [ (0) x $ne ]              if $base eq 'frame_solve_p_delta';
        push @args, [ splice @{$raw}, 0, $n ]  if $base =~ /(?:prescribed|truss_solve_imposed)/msx;
        if ( $base =~ /solve/msx ) {
            push @args, [ (0) x ( $n * ( $n + 1 ) ) ], [ (0) x $n ], [ (0) x $n ];
        }
        else {
            push @args, [ splice @{$raw}, 0, $n ], [ (0) x ( $ne * ( $truss ? 1 : 6 ) ) ];
        }
    }
    else {
        for my $arg ( @{ Math::RiceMath::Frame::FFI::arguments($base) } ) {
            push @args, $arrays{$arg} ? [ splice @{$raw}, 0, $arrays{$arg} ] : shift @{$raw};
        }
    }
    return @args;
}

# Given the gate's one run of Rust core functions, when Perl calls both precisions,
# then each function returns identical bits for at least two distinct valid inputs.
# The native records are generated at test time; no fixture values are hand written.
open my $records, '<', $ENV{RICEMATH_FRAME_RESULTS};
my @records = <$records>;
close $records;
for my $line (@records) {
    chomp $line;
    my ( $tag, $type, $id, $source, $args, $bits, $status ) = split /\t/msx, $line;
    next if $tag ne 'R' || $status || !$functions{$id};
    my $base = $functions{$id};
    my $name = $base . ( $type eq 'f32' ? '_f32' : q{} );
    next if $seen{"$name:$args"}++;
    my @raw   = map { unpack 'd>', pack 'H*', $_ } split /,/msx, $args;
    my @input = inputs( $base, \@raw );
    my $call  = Math::RiceMath::Frame->can($name);
    ok( $call, "$name exported" );
    next if !$call;
    my $result = $call->(@input);
    my @actual = ref $result eq 'ARRAY' ? @{$result} : ();

    if ( $base =~ /solve/msx ) {
        @actual = ( @{ $input[-2] }, @{ $input[-1] } );
        push @actual, @{ $input[3] }, $result if $base eq 'frame_solve_p_delta';
    }
    elsif ( $base =~ /\A(?:bar_forces|member_end_forces)/msx ) {
        @actual = @{ $input[-1] };
    }
    my @expected = map { unpack 'd>', pack 'H*', $_ } split /,/msx, $bits;
    my $format   = $type eq 'f32' ? 'f*' : 'd*';
    is( unpack( 'H*', pack $format, @actual ),
        unpack( 'H*', pack $format, @expected ),
        "$name $source Rust bits"
    );
    $seen{$name}++;
}
for my $base ( sort values %functions ) {
    for my $suffix ( q{}, '_f32' ) {
        cmp_ok( $seen{ $base . $suffix } // 0, '>=', 2, "$base$suffix two distinct inputs" );
    }
}

# Given invalid arguments in each module, when called, then C detail fields survive.
for my $case (
    [ fef_linear     => [ 1, 2, 0, 1, 0 ],           'l', 4, 'must be finite and greater than 0' ],
    [ fef_thermal    => [ 0, 1, 1, 1, 1, 1, 1 ],     'e', 0, 'must be finite and greater than 0' ],
    [ section_forces => [ [ (0) x 6 ], 0, 0, 0, 0 ], 'l', 3, 'must be finite and greater than 0' ],
    [   frame_solve => [ { nodes => [ [ 9**9**9, 0 ] ], members => [] }, [], [], [] ],
        'nodes', 0, 'every coordinate must be finite'
    ],
    [   truss_solve => [ { nodes => [ [ 9**9**9, 0 ] ], bars => [] }, [], [], [] ],
        'nodes', 0, 'every coordinate must be finite'
    ],
    )
{
    my ( $base, $args, $field, $position, $reason ) = @{$case};
    for my $suffix ( q{}, '_f32' ) {
        my $error = dies { Math::RiceMath::Frame->can( $base . $suffix )->( @{$args} ) };
        isa_ok( $error, ['Math::RiceMath::Frame::Error::InvalidInput'] );
        is( $error->status,    1 + 256 * ( $position + 1 ), 'C status' );
        is( $error->kind,      1,                           'C kind' );
        is( $error->kind_name, 'invalid_input',             'C kind name' );
        is( $error->field,     $field,                      'core field' );
        is( $error->position,  $position,                   'C position' );
        is( $error->reason,    $reason,                     'core reason' );
        is( [ map { $error->$_ } qw(expected found index expected_value found_value) ],
            [ (undef) x 5 ],
            'unset detail numbers'
        );
    }
}

# Given boundary buffers and model records, when rejected, then errors precede unsafe access.
for my $suffix ( q{}, '_f32' ) {
    my $solve = Math::RiceMath::Frame->can( 'frame_solve' . $suffix );
    my $m     = { nodes => [ [ 0, 0 ] ] };
    my $short = dies { $solve->( $m, [], [ (0) x 3 ], [ (0) x 3 ] ) };
    isa_ok( $short, ['Math::RiceMath::Frame::Error::InvalidInput'] );
    is( [ $short->field, $short->position, $short->reason ],
        [ 'work',        1,                'must hold at least n * (n + 1) values' ],
        'short work detail'
    );
    my $unstable = dies { $solve->( $m, [ (0) x 12 ], [ (0) x 3 ], [ (0) x 3 ] ) };
    isa_ok( $unstable, ['Math::RiceMath::Frame::Error::Unstable'] );
    is( $unstable->index,           0,      'zero global pivot is present' );
    is( $unstable->position,        undef,  'unstable has no argument position' );
    is( $solve->( {}, [], [], [] ), undef,  'empty model and slices succeed' );
    is( $short->field,              'work', 'another call preserves the prior error' );
    like(
        dies { $solve->( { nodes => [ [0] ] }, [], [], [] ) },
        qr/nodes[ ]records[ ]must[ ]have[ ]2[ ]values/msx,
        'short record rejected'
    );
    my $forces = Math::RiceMath::Frame->can( 'member_end_forces' . $suffix );
    like(
        dies { $forces->( {}, [], [0] ) },
        qr/out[ ]must[ ]hold[ ]complete/msx,
        'incomplete member vector rejected'
    );
}

# Given every export, when POD is read, then each public name is documented.
open my $pod, '<', File::Spec->catfile( $Bin, qw(.. lib Math RiceMath Frame.pm) );
my $text = do { local $/ = undef; <$pod> };
close $pod;
$text =~ s/\A.*?__END__//msx;
like( $text, qr/\b\Q$_\E\b/msx, "$_ documented" ) for @Math::RiceMath::Frame::EXPORT_OK;
done_testing;
1;
