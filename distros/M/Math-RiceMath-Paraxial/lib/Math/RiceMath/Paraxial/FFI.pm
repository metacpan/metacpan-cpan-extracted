## no critic (Modules::ProhibitMultiplePackages) -- Authorized file owns these related C types.
package Math::RiceMath::Paraxial::FFI;
use 5.020;
use strict;
use warnings;
use Carp qw(croak);
use FFI::Platypus 2.00;
use FFI::Platypus::Record ();
use FFI::Platypus::Buffer qw(scalar_to_buffer);
use Math::RiceMath::Paraxial::Error;

# Fixed C layouts; keep each record beside its package.
#<<<
package Math::RiceMath::Paraxial::FFI::ray_matrix; FFI::Platypus::Record::record_layout_1(qw(double a double b double c double d));
package Math::RiceMath::Paraxial::FFI::ray_matrix_f32; FFI::Platypus::Record::record_layout_1(qw(float a float b float c float d));
package Math::RiceMath::Paraxial::FFI::ray; FFI::Platypus::Record::record_layout_1(qw(double height double slope));
package Math::RiceMath::Paraxial::FFI::ray_f32; FFI::Platypus::Record::record_layout_1(qw(float height float slope));
package Math::RiceMath::Paraxial::FFI::complex; FFI::Platypus::Record::record_layout_1(qw(double re double im));
package Math::RiceMath::Paraxial::FFI::complex_f32; FFI::Platypus::Record::record_layout_1(qw(float re float im));
package Math::RiceMath::Paraxial::FFI::waist; FFI::Platypus::Record::record_layout_1(qw(double radius double position));
package Math::RiceMath::Paraxial::FFI::waist_f32; FFI::Platypus::Record::record_layout_1(qw(float radius float position));
package Math::RiceMath::Paraxial::FFI::image; FFI::Platypus::Record::record_layout_1(qw(double distance double magnification));
package Math::RiceMath::Paraxial::FFI::image_f32; FFI::Platypus::Record::record_layout_1(qw(float distance float magnification));
package Math::RiceMath::Paraxial::FFI::cardinal_points_result; FFI::Platypus::Record::record_layout_1( qw(double power double front_focal_point double back_focal_point double front_principal_point double back_principal_point double front_nodal_point double back_nodal_point) );
package Math::RiceMath::Paraxial::FFI::cardinal_points_result_f32; FFI::Platypus::Record::record_layout_1( qw(float power float front_focal_point float back_focal_point float front_principal_point float back_principal_point float front_nodal_point float back_nodal_point) );
package Math::RiceMath::Paraxial::FFI::seidel_sums; FFI::Platypus::Record::record_layout_1( qw(double spherical double coma double astigmatism double petzval double distortion));
package Math::RiceMath::Paraxial::FFI::seidel_sums_f32; FFI::Platypus::Record::record_layout_1( qw(float spherical float coma float astigmatism float petzval float distortion));
package Math::RiceMath::Paraxial::FFI::Detail; FFI::Platypus::Record::record_layout_1( qw(sint32 code uint32 set uint64 expected uint64 found uint64 index double expected_value double found_value), 'string(32)' => 'field', 'string(128)' => 'reason' );
#>>>
package Math::RiceMath::Paraxial::FFI;
#<<<
our %FIELDS = ( ray_matrix => [qw(a b c d)],
ray => [qw(height slope)],
complex => [qw(re im)],
waist => [qw(radius position)],
image => [qw(distance magnification)],
cardinal_points_result => [ qw(power front_focal_point back_focal_point front_principal_point back_principal_point front_nodal_point back_nodal_point) ],
seidel_sums => [qw(spherical coma astigmatism petzval distortion)],
);
#>>>
our @TABLE = map { [ split /\s+/xms ] } split /\n/xms, <<'TABLE';
propagation distance:f ray_matrix
thin_lens focal_length:f ray_matrix
curved_mirror curvature:f ray_matrix
curved_interface curvature:f,index_before:f,index_after:f ray_matrix
compose second:ray_matrix,first:ray_matrix ray_matrix
trace_ray m:ray_matrix,ray:ray ray
determinant m:ray_matrix f
rayleigh_range waist_radius:f,wavelength:f,index:f f
beam_radius waist_radius:f,rayleigh_range:f,z:f f
wavefront_curvature rayleigh_range:f,z:f f
gouy_phase rayleigh_range:f,z:f f
divergence_half_angle waist_radius:f,wavelength:f,index:f f
waist_from_beam beam_radius:f,curvature:f,wavelength:f,index:f waist
transform_q m:ray_matrix,q:complex complex
waist_after_system m:ray_matrix,waist:waist,wavelength:f,index_in:f,index_out:f waist
g_parameter length:f,curvature:f f
cavity_waist length:f,curvature_1:f,curvature_2:f,wavelength:f waist
gouy_phase_one_pass length:f,curvature_1:f,curvature_2:f f
thick_lens_matrix curvature_1:f,curvature_2:f,thickness:f,lens_index:f,medium_index:f ray_matrix
thick_lens_focal_length curvature_1:f,curvature_2:f,thickness:f,lens_index:f,medium_index:f f
thin_lens_image focal_length:f,object_distance:f image
cardinal_points m:ray_matrix,index_in:f,index_out:f cardinal_points_result
surface_seidel curvature:f,index_before:f,index_after:f,marginal:ray,chief:ray seidel_sums
grin_medium length:f,gradient:f ray_matrix
real_refract curvature:f,index_before:f,index_after:f,ray:ray ray
real_transfer distance:f,ray:ray ray
abbe_number index_d:f,index_f:f,index_c:f f
partial_dispersion index_short:f,index_long:f,index_f:f,index_c:f f
axial_colour focal_length:f,abbe:f f
secondary_spectrum focal_length:f,partial_1:f,abbe_1:f,partial_2:f,abbe_2:f f
stop_shift_seidel sums:seidel_sums,e:f seidel_sums
thin_lens_seidel power:f,lens_index:f,shape:f,position:f,height:f,lagrange:f seidel_sums
best_form_shape lens_index:f,position:f f
mode_overlap q1:complex,q2:complex f
system_image m:ray_matrix,object_distance:f image
matrix_from_cardinal power:f,front_principal_point:f,back_principal_point:f,index_in:f,index_out:f ray_matrix
round_trip_stability m:ray_matrix f
round_trip_q m:ray_matrix complex
round_trip_gouy m:ray_matrix f
mirror_spot_radii length:f,curvature_1:f,curvature_2:f,wavelength:f f,f
mode_matching_distances waist_in:f,waist_out:f,focal_length:f,wavelength:f,index:f f,f
system_matrix elements:ray_matrix,elements_len:size ray_matrix
TABLE
my $ffi = FFI::Platypus->new( api => 2 );

sub library {
    my $selected = Math::RiceMath::Paraxial::find_library();
    eval { $ffi->lib($selected); $ffi->function( 'rm_paraxial_version', [], 'string' )->call; 1 }
        or Math::RiceMath::Paraxial::library_missing($selected);
    return $ffi;
}

sub kind_type {
    my ( $kind, $suffix, $scalar ) = @_;
    return
          $kind eq 'f'    ? $scalar
        : $kind eq 'size' ? 'size_t'
        :                   "record(Math::RiceMath::Paraxial::FFI::$kind$suffix)*";
}

sub binding {
    my ( $row, $suffix ) = @_;
    my ( $name, $parameters, $result ) = @{$row};
    my @inputs  = map { [ split /:/xms ] } split /,/xms, $parameters;
    my @outputs = split /,/xms, $result;
    my $scalar  = $suffix ? 'float' : 'double';
    my @types
        = map { $_->[0] eq 'elements' ? 'opaque' : kind_type( $_->[1], $suffix, $scalar ) } @inputs;
    my $native;
    return sub {
        $native //= library()->function(
            "rm_paraxial_$name$suffix",
            [   @types,
                ( map { $_ eq 'f' ? "$scalar*" : kind_type( $_, $suffix, $scalar ) } @outputs ),
                'record(Math::RiceMath::Paraxial::FFI::Detail)*'
            ],
            'sint32'
        );
        my @args = @_;
        croak "Wrong argument count for $name$suffix"
            if @args != @inputs - ( $name eq 'system_matrix' ? 1 : 0 );
        my ( @converted, $buffer );
        for my $input (@inputs) {
            my ( $parameter, $kind ) = @{$input};
            my $value = shift @args;
            if ( $parameter eq 'elements' ) {

                # C checks the 64-element limit before reading any matrix. Keep a non-null
                # placeholder for rejected lengths and let C supply the complete detail.
                my @values
                    = @{$value} > 64
                    ? ()
                    : map { @{$_}{ @{ $FIELDS{ray_matrix} } } } @{$value};
                $buffer = pack( ( $suffix ? 'f*' : 'd*' ), @values ? @values : ( 0, 0, 0, 0 ) );
                push @converted, ( scalar_to_buffer($buffer) )[0], scalar @{$value};
                last;
            }
            $value = "Math::RiceMath::Paraxial::FFI::$kind$suffix"->new($value)
                if exists $FIELDS{$kind};
            push @converted, $value;
        }
        my @out = map { $_ eq 'f' ? 0 : "Math::RiceMath::Paraxial::FFI::$_$suffix"->new } @outputs;
        my @pointers = map { $outputs[$_] eq 'f' ? \$out[$_] : $out[$_] } 0 .. $#outputs;
        my $detail   = Math::RiceMath::Paraxial::FFI::Detail->new;
        my $status   = $native->call( @converted, @pointers, $detail );
        Math::RiceMath::Paraxial::Error->from_detail( $status, $detail ) if $status;
        return [@out]                                                    if @out > 1;
        return $out[0]                                                   if $outputs[0] eq 'f';
        return { map { $_ => $out[0]->$_ } @{ $FIELDS{ $outputs[0] } } };
    };
}
1;
__END__
=head1 NAME

Math::RiceMath::Paraxial::FFI - Internal C layouts and checked function factory

=cut
