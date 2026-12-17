package main;
use 5.020;
use strict;
use warnings;
use autodie qw(open close);
use Test2::V0;
use File::Spec;
use FindBin               qw($Bin);
use Math::RiceMath::Frame qw(fef_uniform);

plan( skip_all => 'repository results required' )
    if !-e File::Spec->catfile( $Bin, '..', '..', '.git' )
    && !length( $ENV{RICEMATH_FRAME_RESULTS} // q{} );

# Given no optional FFI dependency, module loading still permits syntax and POD checks.
{
    open my $child, '-|', $^X, "-I$Bin/../lib", '-e',
        'BEGIN { unshift @INC, sub { die qq{native dependency requested\n} if $_[1] eq q{FFI/Platypus.pm}; return; } } use Math::RiceMath::Frame; print Math::RiceMath::Frame->can(q{fef_uniform}) ? q{loaded} : q{missing}; eval { Math::RiceMath::Frame::fef_uniform(1,1) }; print qq{\n}, $@;';
    my $message = do { local $/ = undef; <$child> };
    close $child;
    like(
        $message,
        qr/\Aloaded\nnative[ ]dependency[ ]requested/msx,
        'native dependency is loaded only on invocation'
    );
}

# Given native Rust bit records, when both precisions run, then results retain every bit.
# The gate produces these records in one run of the Rust functions, not the C wrapper.
my @names = qw(frame_local_stiffness frame_global_stiffness truss_global_stiffness
    released_local_stiffness released_fixed_end local_load projected_load fef_uniform
    fef_partial_uniform fef_point fef_couple fef_linear fef_axial_uniform fef_axial_point
    fef_thermal section_forces section_deflection ldlt_solve work_len truss_check frame_check
    truss_solve bar_forces frame_solve member_end_forces section_forces_point
    section_forces_linear section_forces_couple section_deflection_point section_deflection_couple
    section_deflection_linear frame_local_geometric_stiffness frame_global_geometric_stiffness
    frame_solve_with_axial frame_solve_p_delta frame_solve_prescribed check_slices
    timoshenko_local_stiffness timoshenko_global_stiffness spring_local_stiffness spring_fixed_end);
my %arrays = ( start => 2, end => 2, fef => 6 );
my %seen;
my %part2 = map { ( $_ => 1 ) } ( 0 .. 10, 17, 18, 31, 32, 36 .. 40 );

sub replay {
    open my $records, '<', $ENV{RICEMATH_FRAME_RESULTS};

    my @records = <$records>;
    close $records;
    for my $line (@records) {
        chomp $line;
        my ( $tag, $type, $id, $source, $args, $bits, $status ) = split /\t/msx, $line;
        next if $tag ne 'R' || $status || !$part2{$id} || $id == 17 || $id == 18 || $id == 36;
        my $name = $names[$id] . ( $type eq 'f32' ? '_f32' : q{} );
        next if !Math::RiceMath::Frame->can($name) || $seen{"$name:$args"}++;
        my @raw = map { unpack 'd>', pack 'H*', $_ } split /,/msx, $args;
        my @input;
        for my $arg ( @{ Math::RiceMath::Frame::FFI::arguments($name) } ) {
            push @input, $arrays{$arg} ? [ splice @raw, 0, $arrays{$arg} ] : shift @raw;
        }
        my $result   = Math::RiceMath::Frame->can($name)->(@input);
        my $format   = $type eq 'f32' ? 'f*' : 'd*';
        my @expected = map { unpack 'd>', pack 'H*', $_ } split /,/msx, $bits;
        is( unpack( 'H*', pack $format, @{$result} ),
            unpack( 'H*', pack $format, @expected ),
            "$name $source Rust bits"
        );
        $seen{$name}++;
        if ( $id == 32 ) {

            # A power-of-two axial load scales these native bits exactly.
            $input[0] *= 2;
            my $scaled = Math::RiceMath::Frame->can($name)->(@input);
            is( unpack( 'H*', pack $format, @{$scaled} ),
                unpack( 'H*', pack $format, map { 2 * $_ } @expected ),
                'second geometric input bits'
            );
            $seen{$name}++;
        }

    }
    return;
}
replay();
for my $name ( map { ( $_, $_ . '_f32' ) } @names[ 0 .. 10, 17, 18, 31, 32, 36 .. 40 ] ) {
    next if $name =~ /(?:ldlt_solve|work_len|check_slices)/msx;
    cmp_ok( $seen{$name}, '>=', 2, "$name has two distinct valid inputs" );
}

# Given model buffers and LDLT systems, both precisions return core results.
for my $suffix ( q{}, '_f32' ) {
    my $solve = Math::RiceMath::Frame->can("ldlt_solve$suffix");
    is( $solve->( [], [] ), { a => [], b => [] }, 'empty system' );
    for my $scale ( 1, 2 ) {

        # Exact LDLT factor and solution; doubling the right-hand side doubles the solution.
        is( $solve->( [ 4, 0, 2, 3 ], [ 4 * $scale, 8 * $scale ] ),
            { a => [ 4, 2, 0.5, 2 ], b => [ -0.5 * $scale, 3 * $scale ] },
            'LDLT factor and solution'
        );
        is( Math::RiceMath::Frame->can("work_len$suffix")->($scale),
            $scale * ( $scale + 1 ),
            'work count'
        );
        is( Math::RiceMath::Frame->can("check_slices$suffix")->(
                $scale,
                [ (0) x ( $scale * ( $scale + 1 ) ) ],
                [ (0) x $scale ],
                [ (0) x $scale ]
            ),
            $scale,
            'slice check'
        );
    }
}

# Given invalid inputs in each module, when called, then the C detail becomes a typed error.
for my $case (
    [ frame_local_stiffness    => [ 0, 1, 1, 1 ],               'InvalidInput', 'e',       0 ],
    [ fef_uniform              => [ 1, 0 ],                     'InvalidInput', 'l',       1 ],
    [ ldlt_solve               => [ [0], [1] ],                 'Unstable',     q{},       undef ],
    [ check_slices             => [ 1, [], [0], [0] ],          'InvalidInput', 'work',    1 ],
    [ local_load               => [ 1, 1, [ 0, 0 ], [ 0, 0 ] ], 'InvalidInput', 'end',     3 ],
    [ released_local_stiffness => [ 1, 1, 1, 1, 4 ],            'InvalidInput', 'release', 4 ],
    )
{
    my ( $name, $args, $class, $field, $position ) = @{$case};
    for my $suffix ( q{}, '_f32' ) {
        my $error = dies { Math::RiceMath::Frame->can( $name . $suffix )->( @{$args} ) };
        isa_ok( $error, ["Math::RiceMath::Frame::Error::$class"] );
        is( $error->field,    $field,    'core field preserved' );
        is( $error->position, $position, 'zero based C argument' );
        ok( defined $error->reason, 'core reason preserved' );
        is( $error->index, $class eq 'Unstable' ? 0 : undef, 'set distinguishes zero from absent' );
        ok( length "$error", 'error stringifies' );
        is( $error->kind_name, $class eq 'Unstable' ? 'unstable' : 'invalid_input', 'C kind name' );
        is( $error->status,    $class eq 'Unstable' ? 2 : 1 + 256 * ( $position + 1 ), 'C status' );
    }
}

# Given a checkout with a missing override, a fresh process reports it and can use the fallback.
if ( -e File::Spec->catfile( $Bin, '..', '..', '.git' ) ) {
    local $ENV{RICEMATH_FRAME_LIB} = '/missing/ricemath-frame-library';
    open my $child, '-|', $^X, "-I$Bin/../lib", '-MMath::RiceMath::Frame', '-e',
        'eval {Math::RiceMath::Frame::fef_uniform(1,1)}; print ref($@), qq{\n}, $@; delete $ENV{RICEMATH_FRAME_LIB}; print Math::RiceMath::Frame::work_len(0);';
    my $message = do { local $/ = undef; <$child> };
    close $child;
    like( $message, qr/LibraryNotFound.*releases/msx,    'search paths' );
    like( $message, qr/\Q$ENV{RICEMATH_FRAME_LIB}\E/msx, 'override named' );
    like( $message, qr/0\z/msx, 'repository fallback loads after missing override' );
}

# Given public exports, when POD is read, then each name has documentation.
open my $pod, '<', File::Spec->catfile( $Bin, qw(.. lib Math RiceMath Frame.pm) );
my $text = do { local $/ = undef; <$pod> };
close $pod;
$text =~ s/\A.*?__END__//msx;
for my $name (@Math::RiceMath::Frame::EXPORT_OK) {
    like( $text, qr/\b\Q$name\E\b/msx, "$name documented" );
}
is( fef_uniform( 0, 1 ), [ 0, 0, 0, 0, 0, 0 ], 'Exporter imports public functions' );
done_testing;
1;
