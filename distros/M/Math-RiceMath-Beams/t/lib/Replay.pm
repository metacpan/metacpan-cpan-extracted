package Replay;
use 5.020;
use strict;
use warnings;
use Carp                  qw(croak);
use Exporter              qw(import);
use FFI::Platypus::Buffer qw(scalar_to_buffer);
use Scalar::Util          qw(blessed);
use Math::RiceMath::Beams ();
use Math::RiceMath::Beams::FFI;
our @EXPORT_OK = qw(read_results replay_row to_hex from_hex);

# Bit helpers: every number travels as the 16 hex digits of its f64 bits.
sub from_hex { my ($text) = @_; return unpack 'd>', pack 'H16', $text; }
sub to_hex { my ($value) = @_; return sprintf '%016x', unpack 'Q<', pack 'd<', $value; }

sub _list {
    my ($text) = @_;
    return $text eq q{-} ? () : map { from_hex($_) } split /,/xms, $text;
}

# Read the file: returns the R rows (array refs of fields) and the END count (undef if absent).
sub read_results {
    my ($path) = @_;
    open my $in, '<', $path or croak "Cannot open $path: $!";
    my @lines = <$in>;
    close $in or croak "Cannot close $path: $!";
    my ( @rows, $end );
    for my $line (@lines) {
        chomp $line;
        next if $line eq q{};
        if ( $line =~ /\AEND[ ](\d+)\z/xms ) { $end = $1; next; }
        my @f = split /\t/xms, $line, -1;
        croak "bad line: $line" if $f[0] ne 'R' || @f != 9;
        push @rows, \@f;
    }
    return ( \@rows, $end );
}

# Function name to the public sub and the places of its integer arguments (counts and indexes).
# Names without a public sub are beam rows (a kind number) or loaded-beam rows.
my @kinds = qw(simple_point simple_uniform simple_partial_uniform simple_triangular simple_couple
    simple_end_moments cantilever_point cantilever_uniform cantilever_end_couple
    cantilever_partial_uniform cantilever_triangular fixed_point fixed_uniform propped_point
    propped_uniform overhang_point overhang_uniform);
my @kind_args = ( 3, 2, 4, 2, 3, 3, 3, 2, 2, 4, 2, 3, 2, 3, 2, 3, 3 );
my %beam;
@beam{@kinds} = ( 0 .. $#kinds );
my %public = (
    influence_reaction_a => { sub => 'influence_reaction_a', ints => [] },
    influence_reaction_b => { sub => 'influence_reaction_b', ints => [] },
    influence_shear      => { sub => 'influence_shear',      ints => [] },
    influence_moment     => { sub => 'influence_moment',     ints => [] },
    moving_max_moment_at => { sub => 'moving_max_moment_at', ints => [ 2, 3 ] },
    moving_max_moment    => { sub => 'moving_max_moment',    ints => [ 1, 2 ] },
    continuous_span_ends => { sub => 'continuous_span_ends', ints => [0] },
    continuous_at        => { sub => 'continuous_at',        ints => [ 0, -1 ] },
);
sub function_names { return ( @kinds, 'loaded_beam', 'loaded_beam_supports', sort keys %public ); }

sub _whole {
    my ($value) = @_;
    croak "not a whole number: $value" if $value < 0 || $value != int $value;
    return int $value;
}

# Run a public sub; returns (status, list of result numbers, field name).
sub _public {
    my ( $info, $precision, @a ) = @_;
    my $name = $info->{sub} . ( $precision eq 'f32' ? '_f32' : q{} );
    my $code = Math::RiceMath::Beams->can($name) or croak "no sub $name";
    my @call;
    if ( $info->{sub} =~ /\Amoving/xms ) {
        my $head = $info->{sub} eq 'moving_max_moment_at' ? 2 : 1;
        my ( $n, $ns ) = ( _whole( $a[$head] ), _whole( $a[ $head + 1 ] ) );
        my @rest = @a[ $head + 2 .. $#a ];
        @call = ( @a[ 0 .. $head - 1 ], [ splice @rest, 0, $n ], [ splice @rest, 0, $ns ] );
    }
    elsif ( $info->{sub} =~ /\Acontinuous/xms ) {
        my $n    = _whole( $a[0] );
        my @rest = @a[ 1 .. $#a ];
        my @spans;
        for ( 1 .. $n ) {
            my %span;
            @span{qw(length w p a)} = splice @rest, 0, 4;
            push @spans, \%span;
        }
        @call
            = ( \@spans, $info->{sub} eq 'continuous_at' ? ( _whole( shift @rest ), @rest ) : () );
    }
    else { @call = @a; }
    my $got = eval { $code->(@call) };
    if ( my $error = $@ ) {
        croak $error if !blessed $error || !$error->can('status');
        return ( $error->kind, [], $error->field );
    }
    my @out = ($got);
    if ( $info->{sub} =~ /\Amoving/xms )   { @out = @{$got}{qw(value section front)}; }
    if ( $info->{sub} eq 'continuous_at' ) { @out = @{$got}{qw(shear moment slope deflection)}; }
    if ( $info->{sub} eq 'continuous_span_ends' ) {
        @out = map { @{$_}{qw(moment_left moment_right shear_left shear_right)} } @{$got};
    }
    return ( 0, \@out, q{-} );
}

# Direct C call for beam and loaded-beam rows. Results come back as f64 bits.
sub _direct {
    my ( $name, $what, $precision, @a ) = @_;
    my $ffi = Math::RiceMath::Beams::FFI->instance;
    my ( $f, $t ) = $precision eq 'f32' ? ( 'f<', 'float' ) : ( 'd<', 'double' );
    my $suffix = $precision eq 'f32' ? '_f32' : q{};
    my ( @keep, $beam, $prefix );
    my $loaded = $name =~ /\Aloaded/xms;
    if ($loaded) {
        my $supports = $name eq 'loaded_beam_supports' ? _whole( shift @a ) : 0;
        my $length   = shift @a;
        my $n        = _whole( shift @a );
        my $loads    = q{};
        for ( 1 .. $n ) {
            my $kind = _whole( shift @a );
            my @v    = splice @a, 0, 4;
            $loads
                .= $precision eq 'f32' ? pack( 'L<f<4', $kind, @v ) : pack( 'L<x4d<4', $kind, @v );
        }
        push @keep, $loads;
        my ($pointer) = scalar_to_buffer( $keep[-1] );
        $beam
            = $precision eq 'f32'
            ? pack( 'f<L<Q<Q<',   $length, $supports, $pointer, $n )
            : pack( 'd<L<x4Q<Q<', $length, $supports, $pointer, $n );
        $prefix = 'rm_beams_loaded_';
    }
    else {
        my $count = $kind_args[ $beam{$name} ];
        my @v     = splice @a, 0, $count;
        push @v, 0 while @v < 4;
        $beam
            = $precision eq 'f32'
            ? pack( 'L<f<4',   $beam{$name}, @v )
            : pack( 'L<x4d<4', $beam{$name}, @v );
        $prefix = 'rm_beams_';
    }
    push @keep, $beam;
    my ($beam_pointer) = scalar_to_buffer( $keep[-1] );
    my $detail         = Math::RiceMath::Beams::FFI::Detail->new;
    my $words          = $what eq 'at' ? 3 : $what eq 'extremes' ? 2 : 0;
    my @extra          = splice @a, 0, $words;
    my $verb           = $what eq 'new' ? 'reactions' : $what;
    my $out            = "\0" x 32;
    my ($out_pointer)  = scalar_to_buffer($out);
    my $function       = $ffi->function( "$prefix$verb$suffix",
        [ 'opaque', ( ($t) x $words ), 'opaque', 'Detail' ], 'sint32' );
    my $status = $function->call( $beam_pointer, @extra, $out_pointer, $detail );
    return ( $status & 255, [], ( $detail->field =~ s/\0.*\z//xmsr ) ) if $status;
    return ( 0,             [], q{-} )                                 if $what eq 'new';
    return ( 0,             [ unpack "$f\[4]", $out ], q{-} );
}

# Replay one R row; returns (status, results text, field name).
sub replay_row {
    my ($row) = @_;
    my ( undef, $precision, $name, $what, undef, $args ) = @{$row};
    my @a = _list($args);
    my ( $status, $out, $field );
    if ( $public{$name} ) { ( $status, $out, $field ) = _public( $public{$name}, $precision, @a ); }
    elsif ( exists $beam{$name} || $name =~ /\Aloaded_beam/xms ) {
        ( $status, $out, $field ) = _direct( $name, $what, $precision, @a );
    }
    else { croak "unknown function $name"; }

    # The native replay uses a dash for an absent error field.
    $field = q{-} if $field eq q{};
    my $text = @{$out} ? join( q{,}, map { to_hex($_) } @{$out} ) : q{-};
    return ( $status, $text, $field );
}
1;
__END__
=head1 NAME

Replay - fixture replay helpers for the Perl tests

=cut
