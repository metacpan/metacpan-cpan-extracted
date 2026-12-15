package Math::RiceMath::Gum::Dual;

use strict;
use warnings;
use POSIX qw(pow);
use Math::RiceMath::Gum::Error;
use Math::RiceMath::Gum::Scalar;
use Math::RiceMath::Gum::Combine;
use Exporter 'import';

our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(sensitivity_coefficients);

my $INF = 9**9**9;
my $S   = 'Math::RiceMath::Gum::Scalar';
my $DIV = $S->can('_divide');

use overload
    '+' => sub {
    _bin( @_, sub { $_[0] + $_[1] } );
    },
    '-' => sub {
    _bin( @_, sub { $_[0] - $_[1] } );
    },
    '*'      => \&_mul,
    '/'      => \&_div,
    'neg'    => sub { $_[0]->new( value => -$_[0]{value}, derivative => -$_[0]{derivative} ) },
    fallback => 1;

sub new {
    my ( $class, %arg ) = @_;
    return bless { value => $arg{value}, derivative => $arg{derivative} }, ref($class) || $class;
}

sub constant { my ( $class, $v ) = @_; return $class->new( value => $v, derivative => 0 ) }
sub value { my ($self) = @_; return $self->{value} }

sub _lift { my ($x) = @_; return ref $x ? $x : Math::RiceMath::Gum::Dual->constant($x) }

# $swap puts the operands in source order; $op acts on values, then on derivatives.
sub _bin {
    my ( $x, $y, $swap, $op ) = @_;
    ( $x, $y ) = ( _lift($y), $x ) if $swap;
    $y = _lift($y);
    return $x->new(
        value      => $op->( $x->{value},      $y->{value} ),
        derivative => $op->( $x->{derivative}, $y->{derivative} )
    );
}

sub _mul {
    my ( $x, $y ) = @_;
    $y = _lift($y);
    return $x->new(
        value      => $x->{value} * $y->{value},
        derivative => $x->{derivative} * $y->{value} + $x->{value} * $y->{derivative}
    );
}

sub _div {
    my ( $x, $y, $swap ) = @_;
    ( $x, $y ) = ( _lift($y), $x ) if $swap;
    $y = _lift($y);
    my $v = $DIV->( $x->{value}, $y->{value} );
    return $x->new(
        value      => $v,
        derivative => $DIV->( $x->{derivative} - $v * $y->{derivative}, $y->{value} )
    );
}

# Applies a Scalar function to the value, so a bad argument gives NaN or an infinity.
sub _fn {
    my ( $self, $name ) = @_;
    return $S->new( value => $self->{value} )->$name->value;
}

sub _chain { my ( $self, $v, $d ) = @_; return $self->new( value => $v, derivative => $d ) }

sub sqrt {    ## no critic (Subroutines::ProhibitBuiltinHomonyms) -- Rust Scalar method name
    my ($self) = @_;
    my $v = $self->_fn('sqrt');
    return $self->_chain( $v, $DIV->( $self->{derivative}, 2 * $v ) );
}

sub exp {    ## no critic (Subroutines::ProhibitBuiltinHomonyms) -- Rust Scalar method name
    my ($self) = @_;
    my $v = $self->_fn('exp');
    return $self->_chain( $v, $v * $self->{derivative} );
}

sub ln {
    my ($self) = @_;
    return $self->_chain( $self->_fn('ln'), $DIV->( $self->{derivative}, $self->{value} ) );
}

sub sin {    ## no critic (Subroutines::ProhibitBuiltinHomonyms) -- Rust Scalar method name
    my ($self) = @_;
    return $self->_chain( $self->_fn('sin'), $self->_fn('cos') * $self->{derivative} );
}

sub cos {    ## no critic (Subroutines::ProhibitBuiltinHomonyms) -- Rust Scalar method name
    my ($self) = @_;
    return $self->_chain( $self->_fn('cos'), -$self->_fn('sin') * $self->{derivative} );
}

sub powi {
    my ( $self, $n ) = @_;
    my $d = $n == 0 ? 0 : $n * pow( $self->{value}, $n - 1 ) * $self->{derivative};
    return $self->_chain( pow( $self->{value}, $n ), $d );
}

sub _finite { my ($v) = @_; return $v == $v && abs($v) != $INF }

sub _bad {
    my ( $name, $why ) = @_;
    return Math::RiceMath::Gum::Error::InvalidInput->throw( $name, $why );
}

sub _value {
    my ($v) = @_;
    $v = unpack( 'f', pack( 'f', $v ) ) if $Math::RiceMath::Gum::Combine::PRECISION == 32;
    return $v if _finite($v);
    return Math::RiceMath::Gum::Error::NoValue->throw(
        'the result is not a finite value of the type');
}

sub sensitivity_coefficients {
    my ( $model, $x, $work, $c ) = @_;
    _bad( 'x', 'must hold at least one value' ) if !@{$x};
    for my $v ( @{$x} ) { _bad( 'x', 'each value must be finite' ) if !_finite($v) }
    _bad( 'work', 'has the wrong length' ) if @{$work} != @{$x};
    _bad( 'c',    'has the wrong length' ) if @{$c} != @{$x};
    my $y = 0;
    for my $i ( 0 .. $#{$x} ) {
        for my $j ( 0 .. $#{$x} ) {
            $work->[$j] = __PACKAGE__->new( value => $x->[$j], derivative => $i == $j ? 1 : 0 );
        }
        my $result = $model->eval($work);
        $y = _value( $result->{value} );
        $c->[$i] = _value( $result->{derivative} );
    }
    return $y;
}

1;

__END__

=head1 NAME

Math::RiceMath::Gum::Dual - dual numbers and the sensitivity coefficients of a model

=head1 SYNOPSIS

    use Math::RiceMath::Gum::Dual qw(sensitivity_coefficients);
    my $y = sensitivity_coefficients( $model, [3], [0], [0] );

=head1 DESCRIPTION

C<Dual> holds a value and its first derivative (fields C<value> and
C<derivative>). It has the operations of C<Math::RiceMath::Gum::Scalar>.

=head1 FUNCTIONS

=head2 sensitivity_coefficients( $model, $x, $work, $c )

Returns the model value at C<$x> and writes the exact first derivative for each
input into C<$c>. C<$work> and C<$c> are array references of the length of C<$x>.
Throws C<InvalidInput> for bad arguments and C<NoValue> for a value or a
coefficient that is not finite.

=head1 METHODS

=head2 new

Makes a dual from C<value> and C<derivative>.

=head2 constant

A dual with derivative 0.

=head2 value

The value part.

=head2 sqrt

The square root, by the chain rule.

=head2 exp

The exponential, by the chain rule.

=head2 ln

The natural logarithm, by the chain rule.

=head2 sin

The sine, by the chain rule.

=head2 cos

The cosine, by the chain rule.

=head2 powi

The integer power, by the chain rule.

=cut
