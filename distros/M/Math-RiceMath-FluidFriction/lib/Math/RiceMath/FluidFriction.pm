package Math::RiceMath::FluidFriction;

use strict;
use warnings;

use Carp qw(croak);
use Exporter 'import';
use Math::RiceMath::FluidFriction::FFI;

our $VERSION = 'v0.1.2';

# Row: name, C name, argument names; makes the function and its _f32 twin.
my @TABLE = (
    [ colebrook                    => 'colebrook',                    [qw(re ed)] ],
    [ moody                        => 'moody',                        [qw(re ed)] ],
    [ alshul_1952                  => 'alshul_1952',                  [qw(re ed)] ],
    [ wood_1966                    => 'wood_1966',                    [qw(re ed)] ],
    [ churchill_1973               => 'churchill_1973',               [qw(re ed)] ],
    [ eck_1973                     => 'eck_1973',                     [qw(re ed)] ],
    [ jain_1976                    => 'jain_1976',                    [qw(re ed)] ],
    [ swamee_jain_1976             => 'swamee_jain_1976',             [qw(re ed)] ],
    [ churchill_1977               => 'churchill_1977',               [qw(re ed)] ],
    [ chen_1979                    => 'chen_1979',                    [qw(re ed)] ],
    [ round_1980                   => 'round_1980',                   [qw(re ed)] ],
    [ shacham_1980                 => 'shacham_1980',                 [qw(re ed)] ],
    [ barr_1981                    => 'barr_1981',                    [qw(re ed)] ],
    [ zigrang_sylvester_1          => 'zigrang_sylvester_1',          [qw(re ed)] ],
    [ zigrang_sylvester_2          => 'zigrang_sylvester_2',          [qw(re ed)] ],
    [ haaland                      => 'haaland',                      [qw(re ed)] ],
    [ serghides_1                  => 'serghides_1',                  [qw(re ed)] ],
    [ serghides_2                  => 'serghides_2',                  [qw(re ed)] ],
    [ tsal_1989                    => 'tsal_1989',                    [qw(re ed)] ],
    [ manadilli_1997               => 'manadilli_1997',               [qw(re ed)] ],
    [ romeo_2002                   => 'romeo_2002',                   [qw(re ed)] ],
    [ sonnad_goudar_2006           => 'sonnad_goudar_2006',           [qw(re ed)] ],
    [ rao_kumar_2007               => 'rao_kumar_2007',               [qw(re ed)] ],
    [ buzzelli_2008                => 'buzzelli_2008',                [qw(re ed)] ],
    [ avci_karagoz_2009            => 'avci_karagoz_2009',            [qw(re ed)] ],
    [ papaevangelo_2010            => 'papaevangelo_2010',            [qw(re ed)] ],
    [ brkic_2011_1                 => 'brkic_2011_1',                 [qw(re ed)] ],
    [ brkic_2011_2                 => 'brkic_2011_2',                 [qw(re ed)] ],
    [ fang_2011                    => 'fang_2011',                    [qw(re ed)] ],
    [ laminar                      => 'laminar',                      [qw(re)] ],
    [ clamond                      => 'clamond',                      [qw(re ed)] ],
    [ blasius                      => 'blasius',                      [qw(re)] ],
    [ prandtl_von_karman_nikuradse => 'prandtl_von_karman_nikuradse', [qw(re)] ],
    [ von_karman                   => 'von_karman',                   [qw(ed)] ],
    [ friction_factor              => 'friction_factor',              [qw(re ed)] ],
    [ friction_factor_with         => 'friction_factor_with',         [qw(method re ed)] ],
    [ darcy_weisbach               => 'darcy_weisbach',               [qw(fd l d rho v)] ],
    [ one_phase_dp                 => 'one_phase_dp', [qw(m rho mu d roughness l)] ],
);

our @EXPORT_OK   = map { ( $_->[0], "$_->[0]_f32" ) } @TABLE;
our %EXPORT_TAGS = ( all => [@EXPORT_OK] );

# The C function is bound at the first call, so loading the module needs no library.
sub _make_function {
    my ( $name, $c_name, $args, $type, $suffix ) = @_;
    my $count = scalar @{$args};
    my $bound;
    return sub {
        if ( @_ != $count ) {
            croak "$name$suffix expects $count arguments (@{$args})";
        }
        $bound //= Math::RiceMath::FluidFriction::FFI::value_function( "$c_name$suffix", $args,
            $type );
        my $out    = 0;
        my $status = $bound->call( @_, \$out );
        if ( $status != 0 ) {
            Math::RiceMath::FluidFriction::FFI::throw_status($status);
        }
        return $out;
    };
}

for my $row (@TABLE) {
    my ( $name, $c_name, $args ) = @{$row};
    for my $variant ( [ q{}, 'double' ], [ '_f32', 'float' ] ) {
        my ( $suffix, $type ) = @{$variant};
        ## no critic (TestingAndDebugging::ProhibitNoStrict) -- subs are made from the table
        no strict 'refs';
        *{ __PACKAGE__ . "::$name$suffix" }
            = _make_function( $name, $c_name, $args, $type, $suffix );
    }
}

1;

__END__

=head1 NAME

Math::RiceMath::FluidFriction - Pipe friction factors and pressure loss

=head1 VERSION

Version v0.1.2.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::FluidFriction qw(laminar colebrook one_phase_dp);
    printf "laminar: %.8f\n", laminar(1000);
    printf "colebrook: %.8f\n", colebrook(1e5, 1e-4);
    printf "pressure drop (Pa): %.8f\n", one_phase_dp(10, 1000, 1e-5, 0.1, 0, 1);

=head1 DESCRIPTION

Calculate Darcy friction factors and pressure loss for single-phase flow in round pipes. This module calls the verified Rust core through the C<ricemath-fluid-friction-capi> C shared library with
L<FFI::Platypus>. It includes laminar flow, Colebrook, Clamond, pipe limits and 28 explicit correlations. The first calculation loads the native library.

=head1 INSTALLATION

Use Perl 5.20 or newer and L<FFI::Platypus> 2.00 or newer. Download the prebuilt C shared library for your platform from L<https://github.com/ricemath/ricemath-fluid-friction/releases>. Install it in
a system library directory. Or set C<RICEMATH_FLUID_FRICTION_LIB> to its full path before the first call. Then install the Perl module:

    cpanm Math::RiceMath::FluidFriction

The CPAN install does not build the C library. The loader checks the environment override, optional C<Alien::RiceMath>, the distribution share directory, optional C<FFI::CheckLib>, system directories,
and C<target/release/>, in that order. See L<Math::RiceMath::FluidFriction::FFI>.

=head1 EXPORTS

Nothing is exported by default. Functions in C<@EXPORT_OK> are optional exports. Name the functions in the import list, or use the C<:all> tag:

    use Math::RiceMath::FluidFriction qw(colebrook haaland_f32);
    # Or: use Math::RiceMath::FluidFriction qw(:all);

=head1 FUNCTIONS

Import each function before you use its example below. Calls return one positive finite Perl number, or throw an error. Friction factors have no unit. Pressure loss is in Pa. Unsuffixed names use
double precision. C<_f32> names use single precision. See L</NUMBER TYPES AND ACCURACY>.

For every call below, C<re> is finite and greater than zero. C<ed> is roughness divided by diameter, finite and nonnegative. Both have no unit. Published formula ranges are not checked. Invalid inputs
throw C<InvalidInput>. Results that are not positive and finite throw C<NoValue>. A missing library throws C<LibraryNotFound>. Wrong argument counts call C<croak> with plain text. See L</ERRORS> for
native status errors. Single-precision variants use their base function's inputs, units and errors, after conversion to single precision.

=head2 colebrook

C<colebrook> returns the friction factor for swirling flow in a pipe with a rough wall, from the standard Colebrook equation. Example and call: C<my $result = colebrook(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0> and C<ed E<gt>= 0>. The shared input and error rules above apply.

=head2 colebrook_f32

C<colebrook_f32> is the single-precision form of L</colebrook>. Example and call: C<my $result = colebrook_f32(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</colebrook>.

=head2 moody

C<moody> returns the friction factor for swirling flow in a rough pipe, with the formula of Moody (1947). Example and call: C<my $result = moody(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0> and C<ed E<gt>= 0>. The shared input and error rules above apply.

=head2 moody_f32

C<moody_f32> is the single-precision form of L</moody>. Example and call: C<my $result = moody_f32(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</moody>.

=head2 alshul_1952

C<alshul_1952> returns the friction factor for swirling flow in a rough pipe, with the formula of Alshul (1952). Example and call: C<my $result = alshul_1952(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0> and C<ed E<gt>= 0>. The shared input and error rules above apply.

=head2 alshul_1952_f32

C<alshul_1952_f32> is the single-precision form of L</alshul_1952>. Example and call: C<my $result = alshul_1952_f32(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</alshul_1952>.

=head2 wood_1966

C<wood_1966> returns the friction factor for swirling flow in a rough pipe, with the formula of Wood (1966). Example and call: C<my $result = wood_1966(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0> and C<ed E<gt>= 0>. The shared input and error rules above apply.

=head2 wood_1966_f32

C<wood_1966_f32> is the single-precision form of L</wood_1966>. Example and call: C<my $result = wood_1966_f32(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</wood_1966>.

=head2 churchill_1973

C<churchill_1973> returns the friction factor for swirling flow in a rough pipe, with the formula of Churchill (1973). Example and call: C<my $result = churchill_1973(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0> and C<ed E<gt>= 0>. The shared input and error rules above apply.

=head2 churchill_1973_f32

C<churchill_1973_f32> is the single-precision form of L</churchill_1973>. Example and call: C<my $result = churchill_1973_f32(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</churchill_1973>.

=head2 eck_1973

C<eck_1973> returns the friction factor for swirling flow in a rough pipe, with the formula of Eck (1973). Example and call: C<my $result = eck_1973(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0> and C<ed E<gt>= 0>. The shared input and error rules above apply.

=head2 eck_1973_f32

C<eck_1973_f32> is the single-precision form of L</eck_1973>. Example and call: C<my $result = eck_1973_f32(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</eck_1973>.

=head2 jain_1976

C<jain_1976> returns the friction factor for swirling flow in a rough pipe, with the formula of Jain (1976). Example and call: C<my $result = jain_1976(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0> and C<ed E<gt>= 0>. The shared input and error rules above apply.

=head2 jain_1976_f32

C<jain_1976_f32> is the single-precision form of L</jain_1976>. Example and call: C<my $result = jain_1976_f32(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</jain_1976>.

=head2 swamee_jain_1976

C<swamee_jain_1976> returns the friction factor for swirling flow in a rough pipe, with the formula of Swamee and Jain (1976). Example and call: C<my $result = swamee_jain_1976(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0> and C<ed E<gt>= 0>. The shared input and error rules above apply.

=head2 swamee_jain_1976_f32

C<swamee_jain_1976_f32> is the single-precision form of L</swamee_jain_1976>. Example and call: C<my $result = swamee_jain_1976_f32(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</swamee_jain_1976>.

=head2 churchill_1977

C<churchill_1977> returns the friction factor for swirling flow in a rough pipe, with the formula of Churchill (1977). Example and call: C<my $result = churchill_1977(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0> and C<ed E<gt>= 0>. The shared input and error rules above apply.

=head2 churchill_1977_f32

C<churchill_1977_f32> is the single-precision form of L</churchill_1977>. Example and call: C<my $result = churchill_1977_f32(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</churchill_1977>.

=head2 chen_1979

C<chen_1979> returns the friction factor for swirling flow in a rough pipe, with the formula of Chen (1979). Example and call: C<my $result = chen_1979(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0> and C<ed E<gt>= 0>. The shared input and error rules above apply.

=head2 chen_1979_f32

C<chen_1979_f32> is the single-precision form of L</chen_1979>. Example and call: C<my $result = chen_1979_f32(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</chen_1979>.

=head2 round_1980

C<round_1980> returns the friction factor for swirling flow in a rough pipe, with the formula of Round (1980). Example and call: C<my $result = round_1980(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0> and C<ed E<gt>= 0>. The shared input and error rules above apply.

=head2 round_1980_f32

C<round_1980_f32> is the single-precision form of L</round_1980>. Example and call: C<my $result = round_1980_f32(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</round_1980>.

=head2 shacham_1980

C<shacham_1980> returns the friction factor for swirling flow in a rough pipe, with the formula of Shacham (1980). Example and call: C<my $result = shacham_1980(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0> and C<ed E<gt>= 0>. The shared input and error rules above apply.

=head2 shacham_1980_f32

C<shacham_1980_f32> is the single-precision form of L</shacham_1980>. Example and call: C<my $result = shacham_1980_f32(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</shacham_1980>.

=head2 barr_1981

C<barr_1981> returns the friction factor for swirling flow in a rough pipe, with the formula of Barr (1981). Example and call: C<my $result = barr_1981(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0> and C<ed E<gt>= 0>. The shared input and error rules above apply.

=head2 barr_1981_f32

C<barr_1981_f32> is the single-precision form of L</barr_1981>. Example and call: C<my $result = barr_1981_f32(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</barr_1981>.

=head2 zigrang_sylvester_1

C<zigrang_sylvester_1> returns the friction factor for swirling flow in a rough pipe, with the formula of Zigrang and Sylvester (1982), first formula. Example and call: C<my $result = zigrang_sylvester_1(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0> and C<ed E<gt>= 0>. The shared input and error rules above apply.

=head2 zigrang_sylvester_1_f32

C<zigrang_sylvester_1_f32> is the single-precision form of L</zigrang_sylvester_1>. Example and call: C<my $result = zigrang_sylvester_1_f32(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</zigrang_sylvester_1>.

=head2 zigrang_sylvester_2

C<zigrang_sylvester_2> returns the friction factor for swirling flow in a rough pipe, with the formula of Zigrang and Sylvester (1982), second formula. Example and call: C<my $result = zigrang_sylvester_2(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0> and C<ed E<gt>= 0>. The shared input and error rules above apply.

=head2 zigrang_sylvester_2_f32

C<zigrang_sylvester_2_f32> is the single-precision form of L</zigrang_sylvester_2>. Example and call: C<my $result = zigrang_sylvester_2_f32(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</zigrang_sylvester_2>.

=head2 haaland

C<haaland> returns the friction factor for swirling flow in a rough pipe, with the formula of Haaland (1983). Example and call: C<my $result = haaland(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0> and C<ed E<gt>= 0>. The shared input and error rules above apply.

=head2 haaland_f32

C<haaland_f32> is the single-precision form of L</haaland>. Example and call: C<my $result = haaland_f32(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</haaland>.

=head2 serghides_1

C<serghides_1> returns the friction factor for swirling flow in a rough pipe, with the formula of Serghides (1984), first formula. Example and call: C<my $result = serghides_1(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0> and C<ed E<gt>= 0>. The shared input and error rules above apply.

=head2 serghides_1_f32

C<serghides_1_f32> is the single-precision form of L</serghides_1>. Example and call: C<my $result = serghides_1_f32(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</serghides_1>.

=head2 serghides_2

C<serghides_2> returns the friction factor for swirling flow in a rough pipe, with the formula of Serghides (1984), second formula. Example and call: C<my $result = serghides_2(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0> and C<ed E<gt>= 0>. The shared input and error rules above apply.

=head2 serghides_2_f32

C<serghides_2_f32> is the single-precision form of L</serghides_2>. Example and call: C<my $result = serghides_2_f32(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</serghides_2>.

=head2 tsal_1989

C<tsal_1989> returns the friction factor for swirling flow in a rough pipe, with the formula of Tsal (1989). Example and call: C<my $result = tsal_1989(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0> and C<ed E<gt>= 0>. The shared input and error rules above apply.

=head2 tsal_1989_f32

C<tsal_1989_f32> is the single-precision form of L</tsal_1989>. Example and call: C<my $result = tsal_1989_f32(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</tsal_1989>.

=head2 manadilli_1997

C<manadilli_1997> returns the friction factor for swirling flow in a rough pipe, with the formula of Manadilli (1997). Example and call: C<my $result = manadilli_1997(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0> and C<ed E<gt>= 0>. The shared input and error rules above apply.

=head2 manadilli_1997_f32

C<manadilli_1997_f32> is the single-precision form of L</manadilli_1997>. Example and call: C<my $result = manadilli_1997_f32(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</manadilli_1997>.

=head2 romeo_2002

C<romeo_2002> returns the friction factor for swirling flow in a rough pipe, with the formula of Romeo (2002). Example and call: C<my $result = romeo_2002(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0> and C<ed E<gt>= 0>. The shared input and error rules above apply.

=head2 romeo_2002_f32

C<romeo_2002_f32> is the single-precision form of L</romeo_2002>. Example and call: C<my $result = romeo_2002_f32(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</romeo_2002>.

=head2 sonnad_goudar_2006

C<sonnad_goudar_2006> returns the friction factor for swirling flow in a rough pipe, with the formula of Sonnad and Goudar (2006). Example and call: C<my $result = sonnad_goudar_2006(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0> and C<ed E<gt>= 0>. The shared input and error rules above apply.

=head2 sonnad_goudar_2006_f32

C<sonnad_goudar_2006_f32> is the single-precision form of L</sonnad_goudar_2006>. Example and call: C<my $result = sonnad_goudar_2006_f32(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</sonnad_goudar_2006>.

=head2 rao_kumar_2007

C<rao_kumar_2007> returns the friction factor for swirling flow in a rough pipe, with the formula of Rao and Kumar (2007). Example and call: C<my $result = rao_kumar_2007(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0> and C<ed E<gt>= 0>. The shared input and error rules above apply.

=head2 rao_kumar_2007_f32

C<rao_kumar_2007_f32> is the single-precision form of L</rao_kumar_2007>. Example and call: C<my $result = rao_kumar_2007_f32(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</rao_kumar_2007>.

=head2 buzzelli_2008

C<buzzelli_2008> returns the friction factor for swirling flow in a rough pipe, with the formula of Buzzelli (2008). Example and call: C<my $result = buzzelli_2008(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0> and C<ed E<gt>= 0>. The shared input and error rules above apply.

=head2 buzzelli_2008_f32

C<buzzelli_2008_f32> is the single-precision form of L</buzzelli_2008>. Example and call: C<my $result = buzzelli_2008_f32(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</buzzelli_2008>.

=head2 avci_karagoz_2009

C<avci_karagoz_2009> returns the friction factor for swirling flow in a rough pipe, with the formula of Avci and Karagoz (2009). Example and call: C<my $result = avci_karagoz_2009(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0> and C<ed E<gt>= 0>. The shared input and error rules above apply.

=head2 avci_karagoz_2009_f32

C<avci_karagoz_2009_f32> is the single-precision form of L</avci_karagoz_2009>. Example and call: C<my $result = avci_karagoz_2009_f32(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</avci_karagoz_2009>.

=head2 papaevangelo_2010

C<papaevangelo_2010> returns the friction factor for swirling flow in a rough pipe, with the formula of Papaevangelo (2010). Example and call: C<my $result = papaevangelo_2010(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0> and C<ed E<gt>= 0>. The shared input and error rules above apply.

=head2 papaevangelo_2010_f32

C<papaevangelo_2010_f32> is the single-precision form of L</papaevangelo_2010>. Example and call: C<my $result = papaevangelo_2010_f32(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</papaevangelo_2010>.

=head2 brkic_2011_1

C<brkic_2011_1> returns the friction factor for swirling flow in a rough pipe, with the formula of Brkic (2011), first formula. Example and call: C<my $result = brkic_2011_1(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0> and C<ed E<gt>= 0>. The shared input and error rules above apply.

=head2 brkic_2011_1_f32

C<brkic_2011_1_f32> is the single-precision form of L</brkic_2011_1>. Example and call: C<my $result = brkic_2011_1_f32(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</brkic_2011_1>.

=head2 brkic_2011_2

C<brkic_2011_2> returns the friction factor for swirling flow in a rough pipe, with the formula of Brkic (2011), second formula. Example and call: C<my $result = brkic_2011_2(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0> and C<ed E<gt>= 0>. The shared input and error rules above apply.

=head2 brkic_2011_2_f32

C<brkic_2011_2_f32> is the single-precision form of L</brkic_2011_2>. Example and call: C<my $result = brkic_2011_2_f32(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</brkic_2011_2>.

=head2 fang_2011

C<fang_2011> returns the friction factor for swirling flow in a rough pipe, with the formula of Fang (2011). Example and call: C<my $result = fang_2011(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0> and C<ed E<gt>= 0>. The shared input and error rules above apply.

=head2 fang_2011_f32

C<fang_2011_f32> is the single-precision form of L</fang_2011>. Example and call: C<my $result = fang_2011_f32(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</fang_2011>.

=head2 laminar

C<laminar> returns the friction factor for slow, smooth flow. Returns C<64 / re>. Example and call: C<my $result = laminar(1000.0);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0>. The shared input and error rules above apply.

=head2 laminar_f32

C<laminar_f32> is the single-precision form of L</laminar>. Example and call: C<my $result = laminar_f32(1000.0);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</laminar>.

=head2 clamond

C<clamond> returns the friction factor for swirling flow. Example and call: C<my $result = clamond(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0> and C<ed E<gt>= 0>. The shared input and error rules above apply.

=head2 clamond_f32

C<clamond_f32> is the single-precision form of L</clamond>. Example and call: C<my $result = clamond_f32(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</clamond>.

=head2 blasius

C<blasius> returns the friction factor for swirling flow in a smooth pipe, with a simple formula. Example and call: C<my $result = blasius(100000.0);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0>. The shared input and error rules above apply.

=head2 blasius_f32

C<blasius_f32> is the single-precision form of L</blasius>. Example and call: C<my $result = blasius_f32(100000.0);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</blasius>.

=head2 prandtl_von_karman_nikuradse

C<prandtl_von_karman_nikuradse> returns the friction factor for swirling flow in a perfectly smooth pipe, from a well known equation. Example and call: C<my $result = prandtl_von_karman_nikuradse(100000.0);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0>. The shared input and error rules above apply.

=head2 prandtl_von_karman_nikuradse_f32

C<prandtl_von_karman_nikuradse_f32> is the single-precision form of L</prandtl_von_karman_nikuradse>. Example and call: C<my $result = prandtl_von_karman_nikuradse_f32(100000.0);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</prandtl_von_karman_nikuradse>.

=head2 von_karman

C<von_karman> returns the friction factor for a very rough pipe when the flow is extremely fast. Example and call: C<my $result = von_karman(0.0001);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<ed E<gt>= 0>. C<ed = 0> gives C<NoValue>. The shared input and error rules above apply.

=head2 von_karman_f32

C<von_karman_f32> is the single-precision form of L</von_karman>. Example and call: C<my $result = von_karman_f32(0.0001);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</von_karman>.

=head2 friction_factor

C<friction_factor> returns the friction factor when you do not care which formula is used. Uses laminar below C<re = 2040>, else Clamond. Example and call: C<my $result = friction_factor(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a double-precision Perl number. Requires finite C<re E<gt> 0> and C<ed E<gt>= 0>. The shared input and error rules above apply.

=head2 friction_factor_f32

C<friction_factor_f32> is the single-precision form of L</friction_factor>. Example and call: C<my $result = friction_factor_f32(100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</friction_factor>.

=head2 friction_factor_with

C<friction_factor_with> returns the friction factor with the method that you pick. Example and call: C<my $result = friction_factor_with(2, 100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a double-precision Perl number. C<method> is an integer from 0 to 33; other IDs throw C<UnknownMethod>. Requires finite C<re E<gt> 0> and C<ed E<gt>= 0>. Below C<re = 2040>, valid methods use laminar flow. IDs 0, 1, 2 and 33 select laminar, Colebrook, Clamond and Fang. The shared input and error rules above apply.

=head2 friction_factor_with_f32

C<friction_factor_with_f32> is the single-precision form of L</friction_factor_with>. Example and call: C<my $result = friction_factor_with_f32(2, 100000.0, 0.0001);>. Returns the dimensionless Darcy factor as a Perl number. Inputs, limits and errors are those of L</friction_factor_with>.

=head2 darcy_weisbach

C<darcy_weisbach> returns how much pressure the fluid loses along a pipe, when you already know the friction factor and the speed. Example and call: C<my $result = darcy_weisbach(0.02, 100.0, 0.1, 1000.0, 2.0);>. Returns pressure loss in Pa as a double-precision Perl number. Requires finite positive C<fd> (Darcy factor), C<l> (length, m), C<d> (diameter, m), and C<rho> (density, kg/m^3). C<v> (speed, m/s) must be finite and nonnegative. Zero speed gives C<NoValue>. The shared input and error rules above apply.

=head2 darcy_weisbach_f32

C<darcy_weisbach_f32> is the single-precision form of L</darcy_weisbach>. Example and call: C<my $result = darcy_weisbach_f32(0.02, 100.0, 0.1, 1000.0, 2.0);>. Returns pressure loss in Pa as a Perl number. Inputs, limits and errors are those of L</darcy_weisbach>.

=head2 one_phase_dp

C<one_phase_dp> returns how much pressure a single liquid or gas loses along a round pipe, when you know how much flows and what the fluid is. Example and call: C<my $result = one_phase_dp(10.0, 1000.0, 1e-5, 0.1, 0.0, 1.0);>. Returns pressure loss in Pa as a double-precision Perl number. Requires finite positive C<m> (mass flow, kg/s), C<rho> (density, kg/m^3), C<mu> (dynamic viscosity, Pa s), C<d> (diameter, m), and C<l> (length, m). C<roughness> (absolute roughness, m) must be finite and nonnegative. Non-finite derived values give C<NoValue>. The shared input and error rules above apply.

=head2 one_phase_dp_f32

C<one_phase_dp_f32> is the single-precision form of L</one_phase_dp>. Example and call: C<my $result = one_phase_dp_f32(10.0, 1000.0, 1e-5, 0.1, 0.0, 1.0);>. Returns pressure loss in Pa as a Perl number. Inputs, limits and errors are those of L</one_phase_dp>.

=head1 ERRORS

Catch errors with C<eval>. Save C<$@> at once and test its class with C<< ->isa >>. All classes below inherit from L<Math::RiceMath::FluidFriction::Error>. The prefix is
C<Math::RiceMath::FluidFriction::Error::>:

C<InvalidInput>: An input is not finite or is outside its limits. Native kind 1. C<NoValue>: The formula gives no positive finite result. Native kind 2. C<NullPointer>: The native library received a
null output pointer. Native kind 3. C<Panic>: The native library caught a panic at its boundary. Native kind 4. C<UnknownError>: The native library returned an unknown error. Native kind 5.
C<UnknownMethod>: The method number is not known. Native kind 6. C<LibraryNotFound>: The selected file does not exist, or no library was found. It has a C<reason> and no native status.

Accessors are C<status> (full native status), C<kind> (low byte), C<kind_name> and C<position> (zero-based input index, or -1 when unknown). Absent fields are undef. Native calculation errors have no
C<field> or C<reason>. C<message> supplies the text used by string conversion. The base class provides C<new(%fields)>, C<throw(%fields)> and C<class_for($kind_name)> (matching subclass, or the base
class).

=head1 NUMBER TYPES AND ACCURACY

Inputs and results are Perl numbers. Unsuffixed functions use C<f64>. Use a Perl build with at least 64-bit floating point numbers to preserve every result bit. C<_f32> functions round inputs to
C<f32>, calculate in C<f32>, and return a Perl number. The C<method> argument is an integer in both variants, passed as a signed 32-bit value. There is no separate exact-integer or decimal-string API.
FFI converts arguments to the native number type; strings do not preserve decimal precision. Use numeric values within the documented domains.

The Perl results have the same bits as the Rust results. The validation report compares 4,484 double-precision inputs and 4,482 single-precision inputs with 60-digit mpmath answers. The largest
measured relative errors are 13.56 machine epsilons for C<f64> Colebrook (about 3.0e-15) and 9.95 for C<f32> Clamond. Machine epsilon is about 2.2e-16 for C<f64> and 1.2e-7 for C<f32>. These are
measurements for the test inputs, not bounds for all possible inputs. Correlations approximate Colebrook only within their own ranges. See
L<https://github.com/ricemath/ricemath-fluid-friction/blob/HEAD/docs/validation-report.json>.

=head1 SEE ALSO

L<Math::RiceMath::FluidFriction::Error>, L<Math::RiceMath::FluidFriction::FFI>, L<Math::RiceMath>, L<FFI::Platypus>, L<https://github.com/ricemath/ricemath-fluid-friction/blob/HEAD/docs/perl.md>,
L<https://ricemath.com/>.

=head1 SUPPORT

Report faults at L<https://github.com/ricemath/ricemath-fluid-friction/issues>. Read the module page at L<https://metacpan.org/pod/Math::RiceMath::FluidFriction>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0, at your option. Author home page: L<https://justanyone.com>.

=cut
