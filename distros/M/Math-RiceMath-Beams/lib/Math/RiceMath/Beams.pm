package Math::RiceMath::Beams;
use 5.020;
use strict;
use warnings;
use Exporter              qw(import);
use Carp                  qw(croak carp);
use FFI::Platypus::Buffer qw(scalar_to_buffer);
use Math::RiceMath::Beams::FFI;
use Scalar::Util qw(blessed looks_like_number);
our $VERSION = 'v0.2.0';
our @EXPORT_OK;
#<<< API rows: name, C symbol, argument names, result record.
my @table = (
    ['reactions', 'rm_beams_reactions', 'beam', 'Reactions'],
    ['at', 'rm_beams_at', 'beam x e i', 'Response'],
    ['extremes', 'rm_beams_extremes', 'beam e i', 'Extremes'],
    ['influence_reaction_a', 'rm_beams_influence_reaction_a', 'span load_x', 'Scalar'],
    ['influence_reaction_b', 'rm_beams_influence_reaction_b', 'span load_x', 'Scalar'],
    ['influence_shear', 'rm_beams_influence_shear', 'span section load_x', 'Scalar'],
    ['influence_moment', 'rm_beams_influence_moment', 'span section load_x', 'Scalar'],
    ['influence_deflection', 'rm_beams_influence_deflection', 'span section load_x e i', 'Scalar'],
    ['influence_slope', 'rm_beams_influence_slope', 'span section load_x e i', 'Scalar'],
    ['moving_max_moment_at', 'rm_beams_moving_max_moment_at', 'span section axles spacings', 'Moving'],
    ['moving_max_moment', 'rm_beams_moving_max_moment', 'span axles spacings', 'Moving'],
    ['search_extremes', 'rm_beams_search_extremes', 'beam e i couples', 'Extremes'],
    ['continuous_span_ends', 'rm_beams_continuous_span_ends', 'spans', 'Ends'],
    ['continuous_at', 'rm_beams_continuous_at', 'spans span x e i', 'Response'],
    ['continuous_extremes', 'rm_beams_continuous_extremes', 'spans e i', 'Extremes'],
);
#>>>

sub _spans_buffer {
    my ( $class, $values ) = @_;
    my $buffer = q{};
    for my $value ( @{$values} ) { my $item = $class->new( %{$value} ); $buffer .= ${$item}; }
    return $buffer;
}
sub _format { my ($precision) = @_; return $precision eq 'float' ? 'f' : 'd'; }

# Independent measured inputs use the C propagation entry points and return the full gradient.
sub _uncertain_inputs {
    my ( $name, $names, $inputs ) = @_;
    my @names  = @{$names};
    my @inputs = @{$inputs};
    my $kind;
    if ( $name eq 'reactions' || $name eq 'at' || $name eq 'extremes' ) {
        my $beam = shift @inputs;
        $kind = $beam->{kind};
        my @constructor = @{ $beam->{args} };
        my @counts      = ( 3, 2, 4, 2, 3, 3, 3, 2, 2, 4, 2, 3, 2, 3, 2, 3, 3 );
        croak 'kind has no uncertain form' if !defined $kind || $kind < 0 || $kind > 16;
        croak 'wrong beam argument count'  if @constructor < $counts[$kind];
        splice @constructor, $counts[$kind] if @constructor > $counts[$kind];
        unshift @inputs, @constructor;
        my $first = $kind >= 6 && $kind <= 10 ? 'length' : 'span';
        @names = (
            $first,
            (     $kind == 0 || $kind == 6 ? ( 'a',  'p' )
                : $kind == 5               ? ( 'ma', 'mb' )
                : ( $kind == 8 ? 'm' : 'w' )
            ),
            @names[ 1 .. $#names ]
        );
    }
    return ( $kind, \@names, \@inputs );
}

sub _uncertain {
    my ( $row,  $precision, @inputs )    = @_;
    my ( $name, $cname,     $arguments ) = @{$row};
    my @names = split /[ ]/xms, $arguments;
    croak "$name expects " . scalar @names . ' arguments' if @inputs != @names;
    my ( $kind, $input_names, $flat_inputs ) = _uncertain_inputs( $name, \@names, \@inputs );
    @names  = @{$input_names};
    @inputs = @{$flat_inputs};
    my ( @values, @deviations );

    for my $input (@inputs) {
        croak 'Uncertain correlations would be lost; use independent measured records'
            if blessed($input);
        if ( ref $input ) {
            croak 'expected measured record with value and std_dev'
                if ref $input ne 'HASH' || !exists $input->{value} || !exists $input->{std_dev};
            croak 'value must be a number'
                if ref $input->{value} || !looks_like_number( $input->{value} );
            croak 'std_dev must be a number'
                if ref $input->{std_dev} || !looks_like_number( $input->{std_dev} );
            croak 'std_dev must be nonnegative' if $input->{std_dev} < 0;
            push @values,     $input->{value};
            push @deviations, $input->{std_dev};
        }
        else { push @values, $input; push @deviations, 0; }
    }
    my $ffi     = Math::RiceMath::Beams::FFI->instance;
    my $format  = _format($precision);
    my $n       = @values;
    my $count   = defined $kind ? 4 : 1;
    my @buffers = (
        pack( "$format*", @values ),
        pack( "$format*", @deviations ),
        "\0" x ( $count * $ffi->sizeof($precision) ),
        "\0" x ( $count * $ffi->sizeof($precision) ),
        "\0" x ( 4 * $count ),
        "\0" x ( $count * $n * $ffi->sizeof($precision) )
    );
    my @pointers = map { ( scalar_to_buffer($_) )[0] } @buffers;
    my $detail   = Math::RiceMath::Beams::FFI::Detail->new;
    my $function = $ffi->function( $cname . ( $precision eq 'float' ? '_f32' : q{} ) . '_propagate',
        [ ( defined $kind ? ('uint32') : () ), ( ('opaque') x 7 ), 'Detail' ], 'sint32' );
    my $status = $function->call(
        ( defined $kind ? ($kind) : () ),
        @pointers[ 0, 1 ],
        undef, @pointers[ 2 .. 5 ], $detail
    );
    croak( Math::RiceMath::Beams::Error->from_detail($detail) ) if $status;
    my @nominal = unpack "$format*", $buffers[0];
    my @sigmas  = unpack "$format*", $buffers[1];
    my $seam    = _seam_name( $name, $kind, \@nominal, \@sigmas );
    $names[0] = $seam if length $seam;
    return _uncertain_output( $format, \@buffers, $kind, $row, \@names );
}

sub _seam_name {
    my ( $name, $kind, $v, $u ) = @_;
    my ( $gap, $sigma, $label );
    if ( $name =~ /\Ainfluence_/xms && @{$v} >= 3 ) {
        ( $gap, $sigma, $label )
            = ( $v->[2] - $v->[1], sqrt( $u->[2]**2 + $u->[1]**2 ), 'load_x - section' );
    }
    elsif ( defined $kind && ( $kind == 0 || $kind == 6 ) && $name eq 'at' ) {
        ( $gap, $sigma, $label ) = ( $v->[3] - $v->[1], sqrt( $u->[3]**2 + $u->[1]**2 ), 'x - a' );
    }
    elsif ( defined $kind && $kind == 0 && $name eq 'extremes' ) {
        ( $gap, $sigma, $label )
            = ( $v->[0] - 2 * $v->[1], sqrt( $u->[0]**2 + 4 * $u->[1]**2 ), 'span - 2 a' );
    }
    else { return q{}; }
    return $sigma > 0 && abs($gap) <= 2 * $sigma ? $label : q{};
}

sub _uncertain_output {
    my ( $format, $buffers, $kind, $row, $names ) = @_;
    my $n       = length( $buffers->[0] ) / ( $format eq 'f' ? 4 : 8 );
    my @buffers = @{$buffers};
    my @names   = @{$names};
    my $count   = defined $kind ? 4 : 1;
    my @v       = unpack "$format*", $buffers[2];
    my @s       = unpack "$format*", $buffers[3];
    my @notes   = unpack 'l*',       $buffers[4];
    my @g       = unpack "$format*", $buffers[5];
    my ( @warnings, %unavailable, %out );
    my $fields = defined $kind ? Math::RiceMath::Beams::FFI->fields( $row->[3] ) : ['value'];

    for my $k ( 0 .. $count - 1 ) {
        my $field = $fields->[$k];
        my $note  = $notes[$k];
        my $input = $names[ ( $note >> 8 ) - 1 ] // 'input';
        if ( ( $note & 255 ) == 2 ) {
            $unavailable{$field} = "jump near $input";
            $out{$field}         = undef;
            next;
        }
        if ( ( $note & 255 ) == 1 ) {
            my $message = "near_limit: $input";
            if ( !grep { $_ eq $message } @warnings ) {
                push @warnings, $message;
                carp $message;
            }
        }
        $out{$field} = {
            value    => $v[$k],
            std_dev  => $s[$k],
            gradient => [ @g[ $k * $n .. ( $k + 1 ) * $n - 1 ] ]
        };
    }
    my $out = defined $kind ? \%out : $out{value};
    $out->{warnings}    = \@warnings;
    $out->{unavailable} = \%unavailable;
    return $out;
}

sub _has_measured {
    my ( $name, $values ) = @_;
    return scalar grep { ref $_ } @{$values} if $name =~ /\Ainfluence_/xms;
    if ( $name eq 'reactions' || $name eq 'at' || $name eq 'extremes' ) {
        my ( $beam, @rest ) = @{$values};
        return scalar grep { ref $_ } ( @{ $beam->{args} }, @rest );
    }
    return 0;
}

sub _call {
    my ( $row, $precision, @values ) = @_;
    my ( $name, $cname, $arguments, $result ) = @{$row};
    my @names = split /[ ]/xms, $arguments;
    croak "$name expects " . scalar @names . ' arguments' if @values != @names;
    my $ffi = Math::RiceMath::Beams::FFI->instance;
    my ( @types, @args, @keep );
    my $count = 1;

    for my $arg (@names) {
        my $value = shift @values;
        if ( $arg =~ /\A(?:axles|spacings|couples|spans)\z/xms ) {
            croak "$arg must be an array reference" if ref $value ne 'ARRAY';
            my $buffer;
            if ( $arg eq 'spans' ) {
                $count = @{$value};
                my $class = "Math::RiceMath::Beams::FFI::Span_$precision";
                $buffer = _spans_buffer( $class, $value );
            }
            else { $buffer = pack( _format($precision) . '*', @{$value} ); }
            push @keep, $buffer;
            my ($pointer) = scalar_to_buffer( $keep[-1] );
            push @types, 'opaque', 'size_t';
            push @args,  $pointer, scalar @{$value};
        }
        elsif ( $arg eq 'beam' ) {
            my $class = "Math::RiceMath::Beams::FFI::Beam_$precision";
            push @types, "Beam_$precision";
            push @args,  $class->new( %{$value} );
        }
        else {
            push @types, ( $arg eq 'span' && $name eq 'continuous_at' ) ? 'size_t' : $precision;
            push @args, $value;
        }
    }
    my $detail = Math::RiceMath::Beams::FFI::Detail->new;
    my $array  = $name eq 'continuous_span_ends' || $name eq 'continuous_extremes';
    my $size
        = $result eq 'Scalar' ? $ffi->sizeof($precision) : $ffi->sizeof("${result}_$precision");
    my $buffer    = "\0" x ( $size * ( $array ? $count + 1 : 1 ) );
    my ($pointer) = scalar_to_buffer($buffer);
    my $function  = $ffi->function( $cname . ( $precision eq 'float' ? '_f32' : q{} ),
        [ @types, 'opaque', 'Detail' ], 'sint32' );
    my $status = $function->call( @args, $pointer, $detail );
    croak( Math::RiceMath::Beams::Error->from_detail($detail) ) if $status;
    return unpack( _format($precision), $buffer )               if $result eq 'Scalar';
    my $fields = Math::RiceMath::Beams::FFI->fields($result);
    my @out;

    for my $index ( 0 .. ( $array ? $count : 1 ) - 1 ) {
        my @numbers = unpack( _format($precision) . '*', substr $buffer, $index * $size, $size );
        my %response;
        @response{ @{$fields} } = @numbers;
        push @out, \%response;
    }
    return $array ? \@out : $out[0];
}

# Loads of one span, packed as C load records.
sub _loads_buffer {
    my ( $precision, $loads ) = @_;
    croak 'loads must be an array reference' if ref $loads ne 'ARRAY';
    Math::RiceMath::Beams::FFI->instance;    # defines the record classes
    my $class  = "Math::RiceMath::Beams::FFI::Beam_$precision";
    my $buffer = q{};
    for my $load ( @{$loads} ) {
        my @args = @{ $load->{args} };
        croak 'a load takes at most 4 args' if @args > 4;
        push @args, (0) x ( 4 - @args );
        my $packed = $class->new( kind => $load->{kind}, args => \@args );
        $buffer .= ${$packed};
    }
    return $buffer;
}

# General stiffness method. A true $at selects stiffness_at, with a span index and a position.
sub _stiffness {
    my ( $at, $precision, @values ) = @_;
    my $name = $at ? 'stiffness_at' : 'stiffness_solve';
    croak "$name expects " . ( $at ? 4 : 2 ) . ' arguments' if @values != ( $at ? 4 : 2 );
    my ( $spans, $supports, @position ) = @values;
    croak 'spans must be an array reference'    if ref $spans ne 'ARRAY';
    croak 'supports must be an array reference' if ref $supports ne 'ARRAY';
    my $ffi = Math::RiceMath::Beams::FFI->instance;
    my ( @loads, @records );

    for my $span ( @{$spans} ) {
        my $loads = $span->{loads} // [];
        push @loads, _loads_buffer( $precision, $loads );
        my ($address) = scalar_to_buffer( $loads[-1] );
        my $packed = "Math::RiceMath::Beams::FFI::Stiffness_$precision"->new(
            length => $span->{length},
            e      => $span->{e},
            i      => $span->{i},
            loads  => $address,
            count  => scalar @{$loads},
        );
        push @records, ${$packed};
    }
    my $input       = join q{}, @records;
    my $codes       = pack 'L*', @{$supports};
    my $result      = $at ? 'Response' : 'Solution';
    my $size        = $ffi->sizeof("${result}_$precision");
    my $count       = $at ? 1 : scalar @{$spans};
    my $output      = "\0" x ( $size * ( $count || 1 ) );
    my ($input_at)  = scalar_to_buffer($input);
    my ($codes_at)  = scalar_to_buffer($codes);
    my ($output_at) = scalar_to_buffer($output);
    my @types       = ( 'opaque', 'size_t', 'opaque', 'size_t' );
    push @types, 'size_t', $precision if $at;
    my $symbol   = "rm_beams_$name" . ( $precision eq 'float' ? '_f32' : q{} );
    my $function = $ffi->function( $symbol, [ @types, 'opaque', 'Detail' ], 'sint32' );
    my $detail   = Math::RiceMath::Beams::FFI::Detail->new;
    my $status   = $function->call(
        $input_at, scalar @{$spans},
        $codes_at, scalar @{$supports},
        @position, $output_at, $detail
    );
    croak( Math::RiceMath::Beams::Error->from_detail($detail) ) if $status;
    my $fields = Math::RiceMath::Beams::FFI->fields($result);
    my @out;

    for my $index ( 0 .. $count - 1 ) {
        my %solution;
        @solution{ @{$fields} } = unpack _format($precision) . '*', substr $output, $index * $size,
            $size;
        push @out, \%solution;
    }
    return $at ? $out[0] : \@out;
}

# Support codes of a loaded beam (C constants RM_BEAMS_SIMPLE_SIMPLE and the next three).
my %support_codes = ( simple_simple => 0, fixed_free => 1, fixed_fixed => 2, fixed_simple => 3 );

# Loaded beam: a hash with length, supports (name or code) and loads. $verb picks the C call.
sub _loaded {
    my ( $verb, $precision, @values ) = @_;
    my $extra = { reactions => 0, at => 3, extremes => 2 }->{$verb};
    croak "loaded_$verb expects " . ( 1 + $extra ) . ' arguments' if @values != 1 + $extra;
    my ( $beam, @rest ) = @values;
    croak 'beam must be a hash reference' if ref $beam ne 'HASH';
    my $supports = $beam->{supports} // 'simple_simple';
    if    ( exists $support_codes{$supports} ) { $supports = $support_codes{$supports}; }
    elsif ( $supports !~ /\A[0-3]\z/xms )      { croak "unknown supports: $supports"; }
    my $loads      = _loads_buffer( $precision, $beam->{loads} );
    my ($loads_at) = scalar_to_buffer($loads);
    my $count      = scalar @{ $beam->{loads} };
    my $length     = $beam->{length};
    croak 'beam needs a length' if !defined $length;
    my $beam_bytes
        = $precision eq 'float'
        ? pack( 'f<L<Q<Q<',   $length, $supports, $loads_at, $count )
        : pack( 'd<L<x4Q<Q<', $length, $supports, $loads_at, $count );
    my ($record_at) = scalar_to_buffer($beam_bytes);
    my $result   = { reactions => 'Reactions', at => 'Response', extremes => 'Extremes' }->{$verb};
    my $ffi      = Math::RiceMath::Beams::FFI->instance;
    my $size     = $ffi->sizeof("${result}_$precision");
    my $buffer   = "\0" x $size;
    my ($out_at) = scalar_to_buffer($buffer);
    my $symbol   = "rm_beams_loaded_$verb" . ( $precision eq 'float' ? '_f32' : q{} );
    my $function
        = $ffi->function( $symbol, [ 'opaque', ($precision) x $extra, 'opaque', 'Detail' ],
        'sint32' );
    my $detail = Math::RiceMath::Beams::FFI::Detail->new;
    my $status = $function->call( $record_at, @rest, $out_at, $detail );
    croak( Math::RiceMath::Beams::Error->from_detail($detail) ) if $status;
    my %fields;
    @fields{ @{ Math::RiceMath::Beams::FFI->fields($result) } } = unpack _format($precision) . '*',
        $buffer;
    return \%fields;
}

for my $precision (qw(double float)) {
    for my $verb (qw(reactions at extremes)) {
        my $name = "loaded_$verb" . ( $precision eq 'float' ? '_f32' : q{} );
        push @EXPORT_OK, $name;
        ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Public functions are installed by name.
        no strict 'refs';
        *{$name} = sub { return _loaded( $verb, $precision, @_ ); };
    }
}

for my $precision (qw(double float)) {
    my $suffix = $precision eq 'float' ? '_f32' : q{};
    for my $at ( 0, 1 ) {
        my $name = ( $at ? 'stiffness_at' : 'stiffness_solve' ) . $suffix;
        push @EXPORT_OK, $name;
        ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Public functions are installed by name.
        no strict 'refs';
        *{$name} = sub { return _stiffness( $at, $precision, @_ ); };
    }
}
for my $row (@table) {
    for my $precision (qw(double float)) {
        my $name = $row->[0] . ( $precision eq 'float' ? '_f32' : q{} );
        push @EXPORT_OK, $name;
        ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Public functions are installed from the API table.
        no strict 'refs';
        *{$name} = sub {
            return _uncertain( $row, $precision, @_ ) if _has_measured( $row->[0], \@_ );
            return _call( $row, $precision, @_ );
        };
    }
}
1;
__END__
=head1 NAME

Math::RiceMath::Beams - beam analysis in Perl: influence lines, moving loads, extreme values and continuous
beams

=head1 VERSION

This document describes version v0.2.0 of Math::RiceMath::Beams.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::Beams qw(influence_moment moving_max_moment_at continuous_at);

    # Lengths in m, forces in kN, e in kN/m^2 and i in m^4.
    printf "influence moment %.6f\n", influence_moment( 6, 3, 2 );
    my $moving = moving_max_moment_at( 20, 5, [ 10, 10 ], [2] );
    printf "moving %.6f at %.6f\n", @{$moving}{qw(value section)};
    my $spans = [ { length => 3, w => 2, p => 0, a => 0 }, { length => 3, w => 2, p => 0, a => 0 } ];
    my $response = continuous_at( $spans, 0, 1.5, 210.0e6, 8.0e-5 );
    printf "continuous moment %.6f\n", $response->{moment};

=head1 DESCRIPTION

Math::RiceMath::Beams calculates the effect of loads on beams. It has influence-line, moving-load,
extreme-value and continuous-beam functions. Each function has a double precision form and a single precision
form (the name ends in C<_f32>).

The module has no beam formulas of its own. It calls the verified Rust core through the C<ricemath-beams-capi>
C shared library, with L<FFI::Platypus>. Prebuilt binaries are at
L<https://github.com/ricemath/ricemath-beams/releases>. You can also set C<RICEMATH_BEAMS_LIB> to the full
path of the library.

=head1 INSTALLATION

C<cpanm> installs the C library through L<Alien::RiceMath>. To use another copy, download the prebuilt
C<ricemath-beams-capi> shared library from
L<https://github.com/ricemath/ricemath-beams/releases>. Set C<RICEMATH_BEAMS_LIB> to its full path, or install
the library where the system loader finds it. Then run:

    cpanm Math::RiceMath::Beams

This module needs Perl 5.20 or later and L<FFI::Platypus> 2.00 or later. The CPAN tarball does not contain the
C library. If the library is missing, a call throws C<Math::RiceMath::Beams::Error::LibraryNotFound>.

=head1 EXPORTS

The module exports nothing by default. Name each function that you need:

    use Math::RiceMath::Beams qw(influence_moment influence_moment_f32);

Every name in C<@EXPORT_OK> is documented in L</FUNCTIONS>.

=head1 FUNCTIONS

All arguments are positional. C<span> is a finite length above 0.
C<section> and C<load_x> are finite positions from 0 through C<span>.
C<e> is the modulus of elasticity. C<i> is the second moment of area.
Both must be finite and above 0. Arrays are array references. Records are hash references.
Invalid domains throw C<Math::RiceMath::Beams::Error::InvalidInput>.
Non-finite results throw C<Math::RiceMath::Beams::Error::NoValue>.
Other error classes and loading faults are in L</ERRORS>.
The following examples assume that the named function has been imported (see L</EXPORTS>).

=head2 reactions

C<reactions($beam)> returns the four support reactions as numeric fields.

=head2 reactions_f32

C<reactions($beam)> returns the four support reactions. The beam hash has C<kind> and
C<args>, using the C beam-kind codes and constructor argument order.

=head2 at

C<at($beam, $x, $e, $i)> returns shear, moment, slope and deflection.

=head2 at_f32

C<at($beam, $x, $e, $i)> returns shear, moment, slope and deflection.

=head2 extremes

C<extremes($beam, $e, $i)> returns the moment and deflection extremes and positions.

=head2 extremes_f32

C<extremes($beam, $e, $i)> returns moment_value, moment_x, deflection_value and deflection_x.
The C library validates the beam, positions and stiffness. The C<_f32> variants use float.

=head2 loaded_reactions

    my $r = loaded_reactions( { length => 8, supports => 'simple_simple', loads => [ { kind => 0, args => [ 3, 10 ] } ] } );

Gives the support reactions of a beam with several loads. The beam is a hash with C<length>, C<supports>
(C<simple_simple>, C<fixed_free>, C<fixed_fixed>, C<fixed_simple>, or the code 0 to 3) and C<loads>. Each load
is a hash with C<kind> and C<args> (at most 4 numbers). The result has C<force_a>, C<force_b>, C<moment_a> and
C<moment_b>. An invalid input throws L<Math::RiceMath::Beams::Error>.

=head2 loaded_reactions_f32

Single precision form of C<loaded_reactions>.

=head2 loaded_at

    my $s = loaded_at( $beam, $x, $e, $i );

Gives C<shear>, C<moment>, C<slope> and C<deflection> at position C<$x> of a loaded beam.

=head2 loaded_at_f32

Single precision form of C<loaded_at>.

=head2 loaded_extremes

    my $m = loaded_extremes( $beam, $e, $i );

Gives C<moment_value>, C<moment_x>, C<deflection_value> and C<deflection_x> of a loaded beam.

=head2 loaded_extremes_f32

Single precision form of C<loaded_extremes>.

=head2 influence_reaction_a

C<influence_reaction_a($span, $load_x)> gives the share of a unit force carried by the left support.
Inputs: Use the common span and position limits.
Returns: A scalar number for one unit force. Multiply it by the force.
Errors: C<InvalidInput> for an invalid span or load position.
Example: C<influence_reaction_a(6, 2)>.

=head2 influence_reaction_a_f32

C<influence_reaction_a_f32($span, $load_x)> is the single precision form of L</influence_reaction_a>.
It has the same inputs, domains, return type and errors. Inputs and results round to C C<float>.
Example: C<influence_reaction_a_f32(6, 2)>.

=head2 influence_reaction_b

C<influence_reaction_b($span, $load_x)> gives the share of a unit force carried by the right support.
Inputs: Use the common limits. Measure load_x from the left support.
Returns: A scalar number for one unit force.
Errors: C<InvalidInput> for an invalid span or load position.
Example: C<influence_reaction_b(6, 2)>.

=head2 influence_reaction_b_f32

C<influence_reaction_b_f32($span, $load_x)> is the single precision form of L</influence_reaction_b>.
It has the same inputs, domains, return type and errors. Inputs and results round to C C<float>.
Example: C<influence_reaction_b_f32(6, 2)>.

=head2 influence_shear

C<influence_shear($span, $section, $load_x)> gives the shear at a section for a unit force.
Inputs: Use the common limits. Give section before load_x.
Returns: A scalar shear for one unit force.
Errors: C<InvalidInput> for an invalid span or position.
Example: C<influence_shear(6, 3, 2)>.

=head2 influence_shear_f32

C<influence_shear_f32($span, $section, $load_x)> is the single precision form of L</influence_shear>.
It has the same inputs, domains, return type and errors. Inputs and results round to C C<float>.
Example: C<influence_shear_f32(6, 3, 2)>.

=head2 influence_moment

C<influence_moment($span, $section, $load_x)> gives the bending moment at a section for a unit force.
Inputs: Use the common limits. Give section before load_x.
Returns: A scalar moment in length units for one unit force.
Errors: C<InvalidInput> for an invalid span or position.
Example: C<influence_moment(6, 3, 2)>.

=head2 influence_moment_f32

C<influence_moment_f32($span, $section, $load_x)> is the single precision form of L</influence_moment>.
It has the same inputs, domains, return type and errors. Inputs and results round to C C<float>.
Example: C<influence_moment_f32(6, 3, 2)>.

=head2 influence_deflection

C<influence_deflection($span, $section, $load_x, $e, $i)> gives the deflection at a section for a unit force.
Inputs: Use the common limits for span, positions, e and i.
Returns: A scalar deflection in length units. A downward force gives a negative value.
Errors: C<InvalidInput> for an invalid span, position, e or i.
Example: C<influence_deflection(6, 3, 2, 210.0e6, 8.0e-5)>.

=head2 influence_deflection_f32

C<influence_deflection_f32($span, $section, $load_x, $e, $i)> is the single precision form of L</influence_deflection>.
It has the same inputs, domains, return type and errors. Inputs and results round to C C<float>.
Example: C<influence_deflection_f32(6, 3, 2, 210.0e6, 8.0e-5)>.

=head2 influence_slope

C<influence_slope($span, $section, $load_x, $e, $i)> gives the slope at a section for a unit force.
Inputs: Use the common limits for span, positions, e and i.
Returns: A scalar slope in radians. Counterclockwise is positive.
Errors: C<InvalidInput> for an invalid span, position, e or i.
Example: C<influence_slope(6, 3, 2, 210.0e6, 8.0e-5)>.

=head2 influence_slope_f32

C<influence_slope_f32($span, $section, $load_x, $e, $i)> is the single precision form of L</influence_slope>.
It has the same inputs, domains, return type and errors. Inputs and results round to C C<float>.
Example: C<influence_slope_f32(6, 3, 2, 210.0e6, 8.0e-5)>.

=head2 moving_max_moment_at

C<moving_max_moment_at($span, $section, $axles, $spacings)> gives the largest moment at a section as a train crosses a simple span.
Inputs: Use the common limits. Axles are finite forces, front first, each at least 0.
Supply at least one axle. Spacings are finite distances above 0, one fewer than axles.
Returns: A hash reference with value (moment), section and front (first axle position).
Errors: C<InvalidInput> for invalid inputs; LengthMismatch for the wrong spacing count.
Example: C<moving_max_moment_at(20, 5, [10, 10], [2])>.

=head2 moving_max_moment_at_f32

C<moving_max_moment_at_f32($span, $section, $axles, $spacings)> is the single precision form of L</moving_max_moment_at>.
It has the same inputs, domains, return type and errors. Inputs and results round to C C<float>.
Example: C<moving_max_moment_at_f32(20, 5, [10, 10], [2])>.

=head2 moving_max_moment

C<moving_max_moment($span, $axles, $spacings)> gives the largest moment anywhere on the span as a train crosses it.
Inputs: Use the span, axle and spacing rules in L</moving_max_moment_at>.
Returns: A hash reference with value, section and front, as in L</moving_max_moment_at>.
Errors: C<InvalidInput> for invalid inputs; LengthMismatch for the wrong spacing count.
Example: C<moving_max_moment(20, [10, 10], [2])>.

=head2 moving_max_moment_f32

C<moving_max_moment_f32($span, $axles, $spacings)> is the single precision form of L</moving_max_moment>.
It has the same inputs, domains, return type and errors. Inputs and results round to C C<float>.
Example: C<moving_max_moment_f32(20, [10, 10], [2])>.

=head2 search_extremes

C<search_extremes($beam, $e, $i, $couples)> finds the largest moment and deflection, each with its position.
Inputs: Use the common e and i limits. Beam is a hash with integer kind and args.
The args array has four constructor numbers. Pad unused entries with 0.
See the L<kind table|https://github.com/ricemath/ricemath-beams/blob/HEAD/docs/c-api.md#beam-kinds>.
Couples lists every couple position, finite and within the beam. Use [] for none.
Returns: A hash reference with moment_value, moment_x, deflection_value and deflection_x.
Values keep their signs. The bounded search can miss two peaks very close together.
Errors: C<InvalidInput> for invalid beam data, e, i or couple positions; NoValue for overflow.
Example: C<search_extremes({kind => 1, args => [6, 10, 0, 0]}, 210.0e6, 8.0e-5, [])>.

=head2 search_extremes_f32

C<search_extremes_f32($beam, $e, $i, $couples)> is the single precision form of L</search_extremes>.
It has the same inputs, domains, return type and errors. Inputs and results round to C C<float>.
Example: C<search_extremes_f32({kind => 1, args => [6, 10, 0, 0]}, 210.0e6, 8.0e-5, [])>.

=head2 continuous_span_ends

C<continuous_span_ends($spans)> gives moments and shear forces at the ends of each continuous span.
Inputs: Spans is a non-empty array of hashes with length, w, p and a.
Each length is finite and above 0. All loads are finite. Position a is within its span.
Load w is force per unit length. Load p is a point force at a; use 0 for none.
Both outer supports are simple. The method uses the three-moment equation.
Returns: An array reference of hashes in span order. Keys are moment_left, moment_right,
shear_left and shear_right.
Errors: C<InvalidInput> for empty or invalid spans; NoValue for a non-finite result.
Example: C<continuous_span_ends([{length => 3, w => 2, p => 0, a => 0}])>.

=head2 continuous_span_ends_f32

C<continuous_span_ends_f32($spans)> is the single precision form of L</continuous_span_ends>.
It has the same inputs, domains, return type and errors. Inputs and results round to C C<float>.
Example: C<continuous_span_ends_f32([{length => 3, w => 2, p => 0, a => 0}])>.

=head2 continuous_at

C<continuous_at($spans, $span, $x, $e, $i)> gives shear, moment, slope and deflection at a position in a continuous span.
Inputs: Use the span records in L</continuous_span_ends> and the common e and i limits.
Here span is an integer index from 0 through the span count minus 1.
Position x is finite and from 0 through the length of that span.
Returns: A hash reference with shear, moment, slope and deflection.
Errors: C<InvalidInput> for invalid spans, index, x, e or i; NoValue for overflow.
Example: C<continuous_at([{length => 3, w => 2, p => 0, a => 0}], 0, 1.5, 210.0e6, 8.0e-5)>.

=head2 continuous_at_f32

C<continuous_at_f32($spans, $span, $x, $e, $i)> is the single precision form of L</continuous_at>.
It has the same inputs, domains, return type and errors. Inputs and results round to C C<float>.
Example: C<continuous_at_f32([{length => 3, w => 2, p => 0, a => 0}], 0, 1.5, 210.0e6, 8.0e-5)>.

=head2 continuous_extremes

C<continuous_extremes($spans, $e, $i)> gives the largest moment and deflection of each continuous span.
Inputs: Use the span records in L</continuous_span_ends> and the common e and i limits.
Supply from 1 through 16 spans.
Returns: An array reference of hashes in span order. Each has moment_value, moment_x,
deflection_value and deflection_x. Each position is measured within its span.
Errors: C<InvalidInput> for invalid spans, more than 16 spans, e or i; NoValue for overflow.
Example: C<continuous_extremes([{length => 4, w => 3, p => 0, a => 0}], 210.0e6, 8.0e-5)>.

=head2 continuous_extremes_f32

C<continuous_extremes_f32($spans, $e, $i)> is the single precision form of L</continuous_extremes>.
It has the same inputs, domains, return type and errors. Inputs and results round to C C<float>.
Example: C<continuous_extremes_f32([{length => 4, w => 3, p => 0, a => 0}], 210.0e6, 8.0e-5)>.

=head2 stiffness_solve

C<stiffness_solve($spans, $supports)> solves a continuous beam by the general stiffness method, for 1 to 16
spans. A span is a hash with C<length>, C<e>, C<i> and C<loads> (an array of C<< {kind, args} >>; kind 0 is a
point force C<a, p>, 1 a couple C<a, m>, 2 a distributed load C<a1, a2, w1, w2>). C<supports> has one code for
each node, one more than the spans: 0 free, 1 pinned, 2 fixed. Returns one hash for each span with C<force_a>,
C<force_b>, C<moment_a>, C<moment_b>, C<deflection_a>, C<slope_a>, C<deflection_b> and C<slope_b>.

Example: C<stiffness_solve([{length => 4, e => 1, i => 1}], [2, 0])>.

=head2 stiffness_solve_f32

C<stiffness_solve_f32($spans, $supports)> is the single precision form of L</stiffness_solve>.

Example: C<stiffness_solve_f32([{length => 4, e => 1, i => 1}], [2, 0])>.

=head2 stiffness_at

C<stiffness_at($spans, $supports, $span, $x)> gives C<shear>, C<moment>, C<slope> and C<deflection> at C<x>
from the left node of the zero-based C<span>. The other arguments are those of L</stiffness_solve>.

Example: C<stiffness_at([{length => 4, e => 1, i => 1}], [1, 1], 0, 2)>.

=head2 stiffness_at_f32

C<stiffness_at_f32($spans, $supports, $span, $x)> is the single precision form of L</stiffness_at>.

Example: C<stiffness_at_f32([{length => 4, e => 1, i => 1}], [1, 1], 0, 2)>.

=head1 ERRORS

Failed C calls throw objects under C<Math::RiceMath::Beams::Error>. All classes inherit from that base class.
Objects stringify to their messages. Catch a call with C<eval>. Save C<$@> at once, then check its class with
C<isa>. A wrong argument count or a value that is not an array reference raises an ordinary Perl error.

=over 4

=item C<Math::RiceMath::Beams::Error::InvalidInput>

An input is outside its domain.

=item C<Math::RiceMath::Beams::Error::LengthMismatch>

A list has the wrong length.

=item C<Math::RiceMath::Beams::Error::NoValue>

A result is not finite.

=item C<Math::RiceMath::Beams::Error::NullPointer>, C<Math::RiceMath::Beams::Error::Panic>, C<Math::RiceMath::Beams::Error::UnknownError>

Faults in the C layer.

=item C<Math::RiceMath::Beams::Error::LibraryNotFound>

The C library was not found. The message names the path tried. Detail accessors return C<undef>.

=item C<Math::RiceMath::Beams::Error::Ok>

Represents zero C status. Successful calls return results and do not throw this class.

=back

Methods are C<status> (full C code), C<kind>, C<kind_name>, C<field> (input name), C<reason>, and C<position>
(zero-based C argument index, or -1 when absent). C<expected>, C<found>, C<index>, C<expected_value> and
C<found_value> return C<undef> unless the C detail sets them. Zero is kept. Each method reads the field of the
same name.

=head1 NUMBER TYPES AND ACCURACY

Numbers are Perl numbers. There is no arbitrary precision arithmetic. Integers, numeric strings and floats use
the same FFI numeric conversion. A string does not preserve extra decimal digits. Use values the C type can
represent. The span index in C<continuous_at> passes as C<size_t>. Other inputs use C<double>, or C<float> for
C<_f32>. Single precision rounds both inputs and results. Use consistent units. Positions start at the left
end. Loads down are positive. Reactions up and sagging moments are positive. Deflection up is positive. Slope
is in radians, positive counterclockwise. Shear and moment use the right-side value.

Results have the same bits as Rust results. Tests compare values, status codes and error details with a native
Rust run in both precisions. Rust validation uses 80-digit reference calculations, exact rational statics and
coarse finite differences. The reference data has 5,489 double precision rows and 5,374 single precision rows.
The largest measured errors are 1.135 and 1.123, respectively, in units of machine epsilon times the result
scale. These measurements are not global limits.

=head1 SEE ALSO

L<Math::RiceMath::Beams::Error>, L<Math::RiceMath::Beams::FFI>, L<Math::RiceMath>, L<FFI::Platypus>.
L<https://github.com/ricemath/ricemath-beams/blob/HEAD/docs/perl.md> L<https://ricemath.com/>

=head1 SUPPORT

Report faults and ask questions at L<https://github.com/ricemath/ricemath-beams/issues>. The documentation is
at L<https://metacpan.org/pod/Math::RiceMath::Beams>.

=head1 AUTHOR

Kevin J. Rice <info@ricemath.com>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Kevin J. Rice. L<https://justanyone.com> This library is licensed under MIT OR Apache-2.0.

=cut
