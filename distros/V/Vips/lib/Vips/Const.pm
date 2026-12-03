package Vips::Const;

# Generated from libvips by tools/gen-const.pl and checked by t/const.t;
# documentation at the end.

use strict;
use warnings;
use Exporter 'import';

our $VERSION = '1.00';

use constant {
    # VipsDirection
    VIPS_DIRECTION_HORIZONTAL                => 0,
    VIPS_DIRECTION_VERTICAL                  => 1,
    # VipsBandFormat
    VIPS_FORMAT_UCHAR                        => 0,
    VIPS_FORMAT_CHAR                         => 1,
    VIPS_FORMAT_USHORT                       => 2,
    VIPS_FORMAT_SHORT                        => 3,
    VIPS_FORMAT_UINT                         => 4,
    VIPS_FORMAT_INT                          => 5,
    VIPS_FORMAT_FLOAT                        => 6,
    VIPS_FORMAT_COMPLEX                      => 7,
    VIPS_FORMAT_DOUBLE                       => 8,
    VIPS_FORMAT_DPCOMPLEX                    => 9,
    # VipsInterpretation
    VIPS_INTERPRETATION_MULTIBAND            => 0,
    VIPS_INTERPRETATION_B_W                  => 1,
    VIPS_INTERPRETATION_HISTOGRAM            => 10,
    VIPS_INTERPRETATION_XYZ                  => 12,
    VIPS_INTERPRETATION_LAB                  => 13,
    VIPS_INTERPRETATION_CMYK                 => 15,
    VIPS_INTERPRETATION_LABQ                 => 16,
    VIPS_INTERPRETATION_RGB                  => 17,
    VIPS_INTERPRETATION_CMC                  => 18,
    VIPS_INTERPRETATION_LCH                  => 19,
    VIPS_INTERPRETATION_LABS                 => 21,
    VIPS_INTERPRETATION_SRGB                 => 22,
    VIPS_INTERPRETATION_YXY                  => 23,
    VIPS_INTERPRETATION_FOURIER              => 24,
    VIPS_INTERPRETATION_RGB16                => 25,
    VIPS_INTERPRETATION_GREY16               => 26,
    VIPS_INTERPRETATION_MATRIX               => 27,
    VIPS_INTERPRETATION_SCRGB                => 28,
    VIPS_INTERPRETATION_HSV                  => 29,
    # VipsCoding
    VIPS_CODING_NONE                         => 0,
    VIPS_CODING_LABQ                         => 2,
    VIPS_CODING_RAD                          => 6,
    # VipsKernel
    VIPS_KERNEL_NEAREST                      => 0,
    VIPS_KERNEL_LINEAR                       => 1,
    VIPS_KERNEL_CUBIC                        => 2,
    VIPS_KERNEL_MITCHELL                     => 3,
    VIPS_KERNEL_LANCZOS2                     => 4,
    VIPS_KERNEL_LANCZOS3                     => 5,
    # VipsAngle
    VIPS_ANGLE_D0                            => 0,
    VIPS_ANGLE_D90                           => 1,
    VIPS_ANGLE_D180                          => 2,
    VIPS_ANGLE_D270                          => 3,
    # VipsAngle45
    VIPS_ANGLE45_D0                          => 0,
    VIPS_ANGLE45_D45                         => 1,
    VIPS_ANGLE45_D90                         => 2,
    VIPS_ANGLE45_D135                        => 3,
    VIPS_ANGLE45_D180                        => 4,
    VIPS_ANGLE45_D225                        => 5,
    VIPS_ANGLE45_D270                        => 6,
    VIPS_ANGLE45_D315                        => 7,
    # VipsExtend
    VIPS_EXTEND_BLACK                        => 0,
    VIPS_EXTEND_COPY                         => 1,
    VIPS_EXTEND_REPEAT                       => 2,
    VIPS_EXTEND_MIRROR                       => 3,
    VIPS_EXTEND_WHITE                        => 4,
    VIPS_EXTEND_BACKGROUND                   => 5,
    # VipsAlign
    VIPS_ALIGN_LOW                           => 0,
    VIPS_ALIGN_CENTRE                        => 1,
    VIPS_ALIGN_HIGH                          => 2,
    # VipsCompassDirection
    VIPS_COMPASS_DIRECTION_CENTRE            => 0,
    VIPS_COMPASS_DIRECTION_NORTH             => 1,
    VIPS_COMPASS_DIRECTION_EAST              => 2,
    VIPS_COMPASS_DIRECTION_SOUTH             => 3,
    VIPS_COMPASS_DIRECTION_WEST              => 4,
    VIPS_COMPASS_DIRECTION_NORTH_EAST        => 5,
    VIPS_COMPASS_DIRECTION_SOUTH_EAST        => 6,
    VIPS_COMPASS_DIRECTION_SOUTH_WEST        => 7,
    VIPS_COMPASS_DIRECTION_NORTH_WEST        => 8,
    # VipsInteresting
    VIPS_INTERESTING_NONE                    => 0,
    VIPS_INTERESTING_CENTRE                  => 1,
    VIPS_INTERESTING_ENTROPY                 => 2,
    VIPS_INTERESTING_ATTENTION               => 3,
    VIPS_INTERESTING_LOW                     => 4,
    VIPS_INTERESTING_HIGH                    => 5,
    VIPS_INTERESTING_ALL                     => 6,
    # VipsSize
    VIPS_SIZE_BOTH                           => 0,
    VIPS_SIZE_UP                             => 1,
    VIPS_SIZE_DOWN                           => 2,
    VIPS_SIZE_FORCE                          => 3,
    # VipsOperationMath
    VIPS_OPERATION_MATH_SIN                  => 0,
    VIPS_OPERATION_MATH_COS                  => 1,
    VIPS_OPERATION_MATH_TAN                  => 2,
    VIPS_OPERATION_MATH_ASIN                 => 3,
    VIPS_OPERATION_MATH_ACOS                 => 4,
    VIPS_OPERATION_MATH_ATAN                 => 5,
    VIPS_OPERATION_MATH_LOG                  => 6,
    VIPS_OPERATION_MATH_LOG10                => 7,
    VIPS_OPERATION_MATH_EXP                  => 8,
    VIPS_OPERATION_MATH_EXP10                => 9,
    VIPS_OPERATION_MATH_SINH                 => 10,
    VIPS_OPERATION_MATH_COSH                 => 11,
    VIPS_OPERATION_MATH_TANH                 => 12,
    VIPS_OPERATION_MATH_ASINH                => 13,
    VIPS_OPERATION_MATH_ACOSH                => 14,
    VIPS_OPERATION_MATH_ATANH                => 15,
    # VipsOperationMath2
    VIPS_OPERATION_MATH2_POW                 => 0,
    VIPS_OPERATION_MATH2_WOP                 => 1,
    VIPS_OPERATION_MATH2_ATAN2               => 2,
    # VipsOperationRound
    VIPS_OPERATION_ROUND_RINT                => 0,
    VIPS_OPERATION_ROUND_CEIL                => 1,
    VIPS_OPERATION_ROUND_FLOOR               => 2,
    # VipsOperationRelational
    VIPS_OPERATION_RELATIONAL_EQUAL          => 0,
    VIPS_OPERATION_RELATIONAL_NOTEQ          => 1,
    VIPS_OPERATION_RELATIONAL_LESS           => 2,
    VIPS_OPERATION_RELATIONAL_LESSEQ         => 3,
    VIPS_OPERATION_RELATIONAL_MORE           => 4,
    VIPS_OPERATION_RELATIONAL_MOREEQ         => 5,
    # VipsOperationBoolean
    VIPS_OPERATION_BOOLEAN_AND               => 0,
    VIPS_OPERATION_BOOLEAN_OR                => 1,
    VIPS_OPERATION_BOOLEAN_EOR               => 2,
    VIPS_OPERATION_BOOLEAN_LSHIFT            => 3,
    VIPS_OPERATION_BOOLEAN_RSHIFT            => 4,
    # VipsOperationComplex
    VIPS_OPERATION_COMPLEX_POLAR             => 0,
    VIPS_OPERATION_COMPLEX_RECT              => 1,
    VIPS_OPERATION_COMPLEX_CONJ              => 2,
    # VipsOperationComplexget
    VIPS_OPERATION_COMPLEXGET_REAL           => 0,
    VIPS_OPERATION_COMPLEXGET_IMAG           => 1,
    # VipsOperationMorphology
    VIPS_OPERATION_MORPHOLOGY_ERODE          => 0,
    VIPS_OPERATION_MORPHOLOGY_DILATE         => 1,
    # VipsBlendMode
    VIPS_BLEND_MODE_CLEAR                    => 0,
    VIPS_BLEND_MODE_SOURCE                   => 1,
    VIPS_BLEND_MODE_OVER                     => 2,
    VIPS_BLEND_MODE_IN                       => 3,
    VIPS_BLEND_MODE_OUT                      => 4,
    VIPS_BLEND_MODE_ATOP                     => 5,
    VIPS_BLEND_MODE_DEST                     => 6,
    VIPS_BLEND_MODE_DEST_OVER                => 7,
    VIPS_BLEND_MODE_DEST_IN                  => 8,
    VIPS_BLEND_MODE_DEST_OUT                 => 9,
    VIPS_BLEND_MODE_DEST_ATOP                => 10,
    VIPS_BLEND_MODE_XOR                      => 11,
    VIPS_BLEND_MODE_ADD                      => 12,
    VIPS_BLEND_MODE_SATURATE                 => 13,
    VIPS_BLEND_MODE_MULTIPLY                 => 14,
    VIPS_BLEND_MODE_SCREEN                   => 15,
    VIPS_BLEND_MODE_OVERLAY                  => 16,
    VIPS_BLEND_MODE_DARKEN                   => 17,
    VIPS_BLEND_MODE_LIGHTEN                  => 18,
    VIPS_BLEND_MODE_COLOUR_DODGE             => 19,
    VIPS_BLEND_MODE_COLOUR_BURN              => 20,
    VIPS_BLEND_MODE_HARD_LIGHT               => 21,
    VIPS_BLEND_MODE_SOFT_LIGHT               => 22,
    VIPS_BLEND_MODE_DIFFERENCE               => 23,
    VIPS_BLEND_MODE_EXCLUSION                => 24,
    # VipsPrecision
    VIPS_PRECISION_INTEGER                   => 0,
    VIPS_PRECISION_FLOAT                     => 1,
    VIPS_PRECISION_APPROXIMATE               => 2,
    # VipsAccess
    VIPS_ACCESS_RANDOM                       => 0,
    VIPS_ACCESS_SEQUENTIAL                   => 1,
    VIPS_ACCESS_SEQUENTIAL_UNBUFFERED        => 2,
    # VipsFailOn
    VIPS_FAIL_ON_NONE                        => 0,
    VIPS_FAIL_ON_TRUNCATED                   => 1,
    VIPS_FAIL_ON_WARNING                     => 3,
    # VipsForeignKeep
    VIPS_FOREIGN_KEEP_NONE                   => 0,
    VIPS_FOREIGN_KEEP_EXIF                   => 1,
    VIPS_FOREIGN_KEEP_XMP                    => 2,
    VIPS_FOREIGN_KEEP_IPTC                   => 4,
    VIPS_FOREIGN_KEEP_ICC                    => 8,
    VIPS_FOREIGN_KEEP_OTHER                  => 16,
    VIPS_FOREIGN_KEEP_ALL                    => 31,
    # VipsForeignDzContainer
    VIPS_FOREIGN_DZ_CONTAINER_FS             => 0,
    VIPS_FOREIGN_DZ_CONTAINER_ZIP            => 1,
    VIPS_FOREIGN_DZ_CONTAINER_SZI            => 2,
};

our %EXPORT_TAGS = (
    direction => [qw(
        VIPS_DIRECTION_HORIZONTAL
        VIPS_DIRECTION_VERTICAL
    )],
    format => [qw(
        VIPS_FORMAT_UCHAR
        VIPS_FORMAT_CHAR
        VIPS_FORMAT_USHORT
        VIPS_FORMAT_SHORT
        VIPS_FORMAT_UINT
        VIPS_FORMAT_INT
        VIPS_FORMAT_FLOAT
        VIPS_FORMAT_COMPLEX
        VIPS_FORMAT_DOUBLE
        VIPS_FORMAT_DPCOMPLEX
    )],
    interpretation => [qw(
        VIPS_INTERPRETATION_MULTIBAND
        VIPS_INTERPRETATION_B_W
        VIPS_INTERPRETATION_HISTOGRAM
        VIPS_INTERPRETATION_XYZ
        VIPS_INTERPRETATION_LAB
        VIPS_INTERPRETATION_CMYK
        VIPS_INTERPRETATION_LABQ
        VIPS_INTERPRETATION_RGB
        VIPS_INTERPRETATION_CMC
        VIPS_INTERPRETATION_LCH
        VIPS_INTERPRETATION_LABS
        VIPS_INTERPRETATION_SRGB
        VIPS_INTERPRETATION_YXY
        VIPS_INTERPRETATION_FOURIER
        VIPS_INTERPRETATION_RGB16
        VIPS_INTERPRETATION_GREY16
        VIPS_INTERPRETATION_MATRIX
        VIPS_INTERPRETATION_SCRGB
        VIPS_INTERPRETATION_HSV
    )],
    coding => [qw(
        VIPS_CODING_NONE
        VIPS_CODING_LABQ
        VIPS_CODING_RAD
    )],
    kernel => [qw(
        VIPS_KERNEL_NEAREST
        VIPS_KERNEL_LINEAR
        VIPS_KERNEL_CUBIC
        VIPS_KERNEL_MITCHELL
        VIPS_KERNEL_LANCZOS2
        VIPS_KERNEL_LANCZOS3
    )],
    angle => [qw(
        VIPS_ANGLE_D0
        VIPS_ANGLE_D90
        VIPS_ANGLE_D180
        VIPS_ANGLE_D270
    )],
    angle45 => [qw(
        VIPS_ANGLE45_D0
        VIPS_ANGLE45_D45
        VIPS_ANGLE45_D90
        VIPS_ANGLE45_D135
        VIPS_ANGLE45_D180
        VIPS_ANGLE45_D225
        VIPS_ANGLE45_D270
        VIPS_ANGLE45_D315
    )],
    extend => [qw(
        VIPS_EXTEND_BLACK
        VIPS_EXTEND_COPY
        VIPS_EXTEND_REPEAT
        VIPS_EXTEND_MIRROR
        VIPS_EXTEND_WHITE
        VIPS_EXTEND_BACKGROUND
    )],
    align => [qw(
        VIPS_ALIGN_LOW
        VIPS_ALIGN_CENTRE
        VIPS_ALIGN_HIGH
    )],
    compass_direction => [qw(
        VIPS_COMPASS_DIRECTION_CENTRE
        VIPS_COMPASS_DIRECTION_NORTH
        VIPS_COMPASS_DIRECTION_EAST
        VIPS_COMPASS_DIRECTION_SOUTH
        VIPS_COMPASS_DIRECTION_WEST
        VIPS_COMPASS_DIRECTION_NORTH_EAST
        VIPS_COMPASS_DIRECTION_SOUTH_EAST
        VIPS_COMPASS_DIRECTION_SOUTH_WEST
        VIPS_COMPASS_DIRECTION_NORTH_WEST
    )],
    interesting => [qw(
        VIPS_INTERESTING_NONE
        VIPS_INTERESTING_CENTRE
        VIPS_INTERESTING_ENTROPY
        VIPS_INTERESTING_ATTENTION
        VIPS_INTERESTING_LOW
        VIPS_INTERESTING_HIGH
        VIPS_INTERESTING_ALL
    )],
    size => [qw(
        VIPS_SIZE_BOTH
        VIPS_SIZE_UP
        VIPS_SIZE_DOWN
        VIPS_SIZE_FORCE
    )],
    operation_math => [qw(
        VIPS_OPERATION_MATH_SIN
        VIPS_OPERATION_MATH_COS
        VIPS_OPERATION_MATH_TAN
        VIPS_OPERATION_MATH_ASIN
        VIPS_OPERATION_MATH_ACOS
        VIPS_OPERATION_MATH_ATAN
        VIPS_OPERATION_MATH_LOG
        VIPS_OPERATION_MATH_LOG10
        VIPS_OPERATION_MATH_EXP
        VIPS_OPERATION_MATH_EXP10
        VIPS_OPERATION_MATH_SINH
        VIPS_OPERATION_MATH_COSH
        VIPS_OPERATION_MATH_TANH
        VIPS_OPERATION_MATH_ASINH
        VIPS_OPERATION_MATH_ACOSH
        VIPS_OPERATION_MATH_ATANH
    )],
    operation_math2 => [qw(
        VIPS_OPERATION_MATH2_POW
        VIPS_OPERATION_MATH2_WOP
        VIPS_OPERATION_MATH2_ATAN2
    )],
    operation_round => [qw(
        VIPS_OPERATION_ROUND_RINT
        VIPS_OPERATION_ROUND_CEIL
        VIPS_OPERATION_ROUND_FLOOR
    )],
    operation_relational => [qw(
        VIPS_OPERATION_RELATIONAL_EQUAL
        VIPS_OPERATION_RELATIONAL_NOTEQ
        VIPS_OPERATION_RELATIONAL_LESS
        VIPS_OPERATION_RELATIONAL_LESSEQ
        VIPS_OPERATION_RELATIONAL_MORE
        VIPS_OPERATION_RELATIONAL_MOREEQ
    )],
    operation_boolean => [qw(
        VIPS_OPERATION_BOOLEAN_AND
        VIPS_OPERATION_BOOLEAN_OR
        VIPS_OPERATION_BOOLEAN_EOR
        VIPS_OPERATION_BOOLEAN_LSHIFT
        VIPS_OPERATION_BOOLEAN_RSHIFT
    )],
    operation_complex => [qw(
        VIPS_OPERATION_COMPLEX_POLAR
        VIPS_OPERATION_COMPLEX_RECT
        VIPS_OPERATION_COMPLEX_CONJ
    )],
    operation_complexget => [qw(
        VIPS_OPERATION_COMPLEXGET_REAL
        VIPS_OPERATION_COMPLEXGET_IMAG
    )],
    operation_morphology => [qw(
        VIPS_OPERATION_MORPHOLOGY_ERODE
        VIPS_OPERATION_MORPHOLOGY_DILATE
    )],
    blend_mode => [qw(
        VIPS_BLEND_MODE_CLEAR
        VIPS_BLEND_MODE_SOURCE
        VIPS_BLEND_MODE_OVER
        VIPS_BLEND_MODE_IN
        VIPS_BLEND_MODE_OUT
        VIPS_BLEND_MODE_ATOP
        VIPS_BLEND_MODE_DEST
        VIPS_BLEND_MODE_DEST_OVER
        VIPS_BLEND_MODE_DEST_IN
        VIPS_BLEND_MODE_DEST_OUT
        VIPS_BLEND_MODE_DEST_ATOP
        VIPS_BLEND_MODE_XOR
        VIPS_BLEND_MODE_ADD
        VIPS_BLEND_MODE_SATURATE
        VIPS_BLEND_MODE_MULTIPLY
        VIPS_BLEND_MODE_SCREEN
        VIPS_BLEND_MODE_OVERLAY
        VIPS_BLEND_MODE_DARKEN
        VIPS_BLEND_MODE_LIGHTEN
        VIPS_BLEND_MODE_COLOUR_DODGE
        VIPS_BLEND_MODE_COLOUR_BURN
        VIPS_BLEND_MODE_HARD_LIGHT
        VIPS_BLEND_MODE_SOFT_LIGHT
        VIPS_BLEND_MODE_DIFFERENCE
        VIPS_BLEND_MODE_EXCLUSION
    )],
    precision => [qw(
        VIPS_PRECISION_INTEGER
        VIPS_PRECISION_FLOAT
        VIPS_PRECISION_APPROXIMATE
    )],
    access => [qw(
        VIPS_ACCESS_RANDOM
        VIPS_ACCESS_SEQUENTIAL
        VIPS_ACCESS_SEQUENTIAL_UNBUFFERED
    )],
    fail_on => [qw(
        VIPS_FAIL_ON_NONE
        VIPS_FAIL_ON_TRUNCATED
        VIPS_FAIL_ON_WARNING
    )],
    foreign_keep => [qw(
        VIPS_FOREIGN_KEEP_NONE
        VIPS_FOREIGN_KEEP_EXIF
        VIPS_FOREIGN_KEEP_XMP
        VIPS_FOREIGN_KEEP_IPTC
        VIPS_FOREIGN_KEEP_ICC
        VIPS_FOREIGN_KEEP_OTHER
        VIPS_FOREIGN_KEEP_ALL
    )],
    foreign_dz_container => [qw(
        VIPS_FOREIGN_DZ_CONTAINER_FS
        VIPS_FOREIGN_DZ_CONTAINER_ZIP
        VIPS_FOREIGN_DZ_CONTAINER_SZI
    )],
);

# libvips enum / flags GType => export tag; the constants of a tag are named
# VIPS_<TAG>_<VALUE>. Used by the operation documentation generator.
our %ENUM_TYPES = (
    VipsDirection            => 'direction',
    VipsBandFormat           => 'format',
    VipsInterpretation       => 'interpretation',
    VipsCoding               => 'coding',
    VipsKernel               => 'kernel',
    VipsAngle                => 'angle',
    VipsAngle45              => 'angle45',
    VipsExtend               => 'extend',
    VipsAlign                => 'align',
    VipsCompassDirection     => 'compass_direction',
    VipsInteresting          => 'interesting',
    VipsSize                 => 'size',
    VipsOperationMath        => 'operation_math',
    VipsOperationMath2       => 'operation_math2',
    VipsOperationRound       => 'operation_round',
    VipsOperationRelational  => 'operation_relational',
    VipsOperationBoolean     => 'operation_boolean',
    VipsOperationComplex     => 'operation_complex',
    VipsOperationComplexget  => 'operation_complexget',
    VipsOperationMorphology  => 'operation_morphology',
    VipsBlendMode            => 'blend_mode',
    VipsPrecision            => 'precision',
    VipsAccess               => 'access',
    VipsFailOn               => 'fail_on',
    VipsForeignKeep          => 'foreign_keep',
    VipsForeignDzContainer   => 'foreign_dz_container',
);

{
    my %seen;
    our @EXPORT_OK = grep { !$seen{$_}++ } map { @$_ } values %EXPORT_TAGS;
    $EXPORT_TAGS{all} = [ @EXPORT_OK ];
}

1;

__END__

=head1 NAME

Vips::Const - integer constants for libvips enums and flags

=head1 SYNOPSIS

    use Vips::Const qw(:kernel :direction :format);

    $image->resize(0.5, kernel => VIPS_KERNEL_LANCZOS3);
    $image->flip(VIPS_DIRECTION_HORIZONTAL);
    print "8-bit\n" if $image->format == VIPS_FORMAT_UCHAR;

    use Vips::Const qw(:all);    # every constant

=head1 DESCRIPTION

Pass these constants wherever an operation expects an enum or flags value.
Strings (libvips nicks such as C<'lanczos3'>) are not accepted.

Enum values returned by libvips (C<< $image->format >>,
C<< $image->interpretation >>, ...) are plain integers and can be compared
with these constants. Flags are combined with C<|>.

Names follow the libvips C API in upper case: C<VIPS_INTERPRETATION_sRGB>
is C<VIPS_INTERPRETATION_SRGB> here. Nothing is exported by default; import
constants by name or by tag. L<Vips::Operations> shows which enum each
operation argument takes.

The values are fixed by the libvips ABI, so the module is the same whatever
libvips Vips is built with. A constant for a value that the installed
libvips doesn't know yet is rejected by the operation that receives it.

=head1 EXPORT TAGS

=over 4

=item :direction

C<VipsDirection>: VIPS_DIRECTION_HORIZONTAL, VIPS_DIRECTION_VERTICAL.

=item :format

C<VipsBandFormat>: VIPS_FORMAT_UCHAR, VIPS_FORMAT_CHAR, VIPS_FORMAT_USHORT,
VIPS_FORMAT_SHORT, VIPS_FORMAT_UINT, VIPS_FORMAT_INT, VIPS_FORMAT_FLOAT,
VIPS_FORMAT_COMPLEX, VIPS_FORMAT_DOUBLE, VIPS_FORMAT_DPCOMPLEX.

=item :interpretation

C<VipsInterpretation>: VIPS_INTERPRETATION_MULTIBAND,
VIPS_INTERPRETATION_B_W, VIPS_INTERPRETATION_HISTOGRAM,
VIPS_INTERPRETATION_XYZ, VIPS_INTERPRETATION_LAB, VIPS_INTERPRETATION_CMYK,
VIPS_INTERPRETATION_LABQ, VIPS_INTERPRETATION_RGB, VIPS_INTERPRETATION_CMC,
VIPS_INTERPRETATION_LCH, VIPS_INTERPRETATION_LABS,
VIPS_INTERPRETATION_SRGB, VIPS_INTERPRETATION_YXY,
VIPS_INTERPRETATION_FOURIER, VIPS_INTERPRETATION_RGB16,
VIPS_INTERPRETATION_GREY16, VIPS_INTERPRETATION_MATRIX,
VIPS_INTERPRETATION_SCRGB, VIPS_INTERPRETATION_HSV.

=item :coding

C<VipsCoding>: VIPS_CODING_NONE, VIPS_CODING_LABQ, VIPS_CODING_RAD.

=item :kernel

C<VipsKernel>: VIPS_KERNEL_NEAREST, VIPS_KERNEL_LINEAR, VIPS_KERNEL_CUBIC,
VIPS_KERNEL_MITCHELL, VIPS_KERNEL_LANCZOS2, VIPS_KERNEL_LANCZOS3.

=item :angle

C<VipsAngle>: VIPS_ANGLE_D0, VIPS_ANGLE_D90, VIPS_ANGLE_D180,
VIPS_ANGLE_D270.

=item :angle45

C<VipsAngle45>: VIPS_ANGLE45_D0, VIPS_ANGLE45_D45, VIPS_ANGLE45_D90,
VIPS_ANGLE45_D135, VIPS_ANGLE45_D180, VIPS_ANGLE45_D225, VIPS_ANGLE45_D270,
VIPS_ANGLE45_D315.

=item :extend

C<VipsExtend>: VIPS_EXTEND_BLACK, VIPS_EXTEND_COPY, VIPS_EXTEND_REPEAT,
VIPS_EXTEND_MIRROR, VIPS_EXTEND_WHITE, VIPS_EXTEND_BACKGROUND.

=item :align

C<VipsAlign>: VIPS_ALIGN_LOW, VIPS_ALIGN_CENTRE, VIPS_ALIGN_HIGH.

=item :compass_direction

C<VipsCompassDirection>: VIPS_COMPASS_DIRECTION_CENTRE,
VIPS_COMPASS_DIRECTION_NORTH, VIPS_COMPASS_DIRECTION_EAST,
VIPS_COMPASS_DIRECTION_SOUTH, VIPS_COMPASS_DIRECTION_WEST,
VIPS_COMPASS_DIRECTION_NORTH_EAST, VIPS_COMPASS_DIRECTION_SOUTH_EAST,
VIPS_COMPASS_DIRECTION_SOUTH_WEST, VIPS_COMPASS_DIRECTION_NORTH_WEST.

=item :interesting

C<VipsInteresting>: VIPS_INTERESTING_NONE, VIPS_INTERESTING_CENTRE,
VIPS_INTERESTING_ENTROPY, VIPS_INTERESTING_ATTENTION, VIPS_INTERESTING_LOW,
VIPS_INTERESTING_HIGH, VIPS_INTERESTING_ALL.

=item :size

C<VipsSize>: VIPS_SIZE_BOTH, VIPS_SIZE_UP, VIPS_SIZE_DOWN, VIPS_SIZE_FORCE.

=item :operation_math

C<VipsOperationMath>: VIPS_OPERATION_MATH_SIN, VIPS_OPERATION_MATH_COS,
VIPS_OPERATION_MATH_TAN, VIPS_OPERATION_MATH_ASIN,
VIPS_OPERATION_MATH_ACOS, VIPS_OPERATION_MATH_ATAN,
VIPS_OPERATION_MATH_LOG, VIPS_OPERATION_MATH_LOG10,
VIPS_OPERATION_MATH_EXP, VIPS_OPERATION_MATH_EXP10,
VIPS_OPERATION_MATH_SINH, VIPS_OPERATION_MATH_COSH,
VIPS_OPERATION_MATH_TANH, VIPS_OPERATION_MATH_ASINH,
VIPS_OPERATION_MATH_ACOSH, VIPS_OPERATION_MATH_ATANH.

=item :operation_math2

C<VipsOperationMath2>: VIPS_OPERATION_MATH2_POW, VIPS_OPERATION_MATH2_WOP,
VIPS_OPERATION_MATH2_ATAN2.

=item :operation_round

C<VipsOperationRound>: VIPS_OPERATION_ROUND_RINT,
VIPS_OPERATION_ROUND_CEIL, VIPS_OPERATION_ROUND_FLOOR.

=item :operation_relational

C<VipsOperationRelational>: VIPS_OPERATION_RELATIONAL_EQUAL,
VIPS_OPERATION_RELATIONAL_NOTEQ, VIPS_OPERATION_RELATIONAL_LESS,
VIPS_OPERATION_RELATIONAL_LESSEQ, VIPS_OPERATION_RELATIONAL_MORE,
VIPS_OPERATION_RELATIONAL_MOREEQ.

=item :operation_boolean

C<VipsOperationBoolean>: VIPS_OPERATION_BOOLEAN_AND,
VIPS_OPERATION_BOOLEAN_OR, VIPS_OPERATION_BOOLEAN_EOR,
VIPS_OPERATION_BOOLEAN_LSHIFT, VIPS_OPERATION_BOOLEAN_RSHIFT.

=item :operation_complex

C<VipsOperationComplex>: VIPS_OPERATION_COMPLEX_POLAR,
VIPS_OPERATION_COMPLEX_RECT, VIPS_OPERATION_COMPLEX_CONJ.

=item :operation_complexget

C<VipsOperationComplexget>: VIPS_OPERATION_COMPLEXGET_REAL,
VIPS_OPERATION_COMPLEXGET_IMAG.

=item :operation_morphology

C<VipsOperationMorphology>: VIPS_OPERATION_MORPHOLOGY_ERODE,
VIPS_OPERATION_MORPHOLOGY_DILATE.

=item :blend_mode

C<VipsBlendMode>: VIPS_BLEND_MODE_CLEAR, VIPS_BLEND_MODE_SOURCE,
VIPS_BLEND_MODE_OVER, VIPS_BLEND_MODE_IN, VIPS_BLEND_MODE_OUT,
VIPS_BLEND_MODE_ATOP, VIPS_BLEND_MODE_DEST, VIPS_BLEND_MODE_DEST_OVER,
VIPS_BLEND_MODE_DEST_IN, VIPS_BLEND_MODE_DEST_OUT,
VIPS_BLEND_MODE_DEST_ATOP, VIPS_BLEND_MODE_XOR, VIPS_BLEND_MODE_ADD,
VIPS_BLEND_MODE_SATURATE, VIPS_BLEND_MODE_MULTIPLY, VIPS_BLEND_MODE_SCREEN,
VIPS_BLEND_MODE_OVERLAY, VIPS_BLEND_MODE_DARKEN, VIPS_BLEND_MODE_LIGHTEN,
VIPS_BLEND_MODE_COLOUR_DODGE, VIPS_BLEND_MODE_COLOUR_BURN,
VIPS_BLEND_MODE_HARD_LIGHT, VIPS_BLEND_MODE_SOFT_LIGHT,
VIPS_BLEND_MODE_DIFFERENCE, VIPS_BLEND_MODE_EXCLUSION.

=item :precision

C<VipsPrecision>: VIPS_PRECISION_INTEGER, VIPS_PRECISION_FLOAT,
VIPS_PRECISION_APPROXIMATE.

=item :access

C<VipsAccess>: VIPS_ACCESS_RANDOM, VIPS_ACCESS_SEQUENTIAL,
VIPS_ACCESS_SEQUENTIAL_UNBUFFERED.

=item :fail_on

C<VipsFailOn>: VIPS_FAIL_ON_NONE, VIPS_FAIL_ON_TRUNCATED,
VIPS_FAIL_ON_WARNING.

=item :foreign_keep

C<VipsForeignKeep>: VIPS_FOREIGN_KEEP_NONE, VIPS_FOREIGN_KEEP_EXIF,
VIPS_FOREIGN_KEEP_XMP, VIPS_FOREIGN_KEEP_IPTC, VIPS_FOREIGN_KEEP_ICC,
VIPS_FOREIGN_KEEP_OTHER, VIPS_FOREIGN_KEEP_ALL.

=item :foreign_dz_container

C<VipsForeignDzContainer>: VIPS_FOREIGN_DZ_CONTAINER_FS,
VIPS_FOREIGN_DZ_CONTAINER_ZIP, VIPS_FOREIGN_DZ_CONTAINER_SZI.

=item :all

All of the above.

=back

=head1 SEE ALSO

L<Vips>, L<Vips::Image>, L<Vips::Operations>.

=cut
