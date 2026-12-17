package Math::RiceMath::Gum::Jet;

use strict;
use warnings;
use POSIX qw(pow);
use Math::RiceMath::Gum::Error;
use Math::RiceMath::Gum::Scalar;
use Math::RiceMath::Gum::Combine;
use Exporter 'import';

our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(mixed_derivatives);

my $INF = 9**9**9;
my $S   = 'Math::RiceMath::Gum::Scalar';
my $DIV = $S->can('_divide');

# Powers of s and t of the ten coefficients, and the index of each pair.
my @PS     = ( 0, 1, 0, 2, 1, 0, 3, 2, 1, 0 );
my @PT     = ( 0, 0, 1, 0, 1, 2, 0, 1, 2, 3 );
my %AT     = map { ( "$PS[$_],$PT[$_]" => $_ ) } 0 .. 9;
my @FIELDS = qw(value d_i d_j d_ii d_ij d_jj d_iii d_iij d_ijj d_jjj);

use overload
    '+' => sub {
    _lin( @_, sub { $_[0] + $_[1] } );
    },
    '-' => sub {
    _lin( @_, sub { $_[0] - $_[1] } );
    },
    '*' => sub { my ( $x, $y ) = @_; return $x->_product( _lift($y) ) },
    '/' => sub {
    my ( $x, $y, $swap ) = @_;
    ( $x, $y ) = ( _lift($y), $x ) if $swap;
    return $x->_product( _lift($y)->_reciprocal );
    },
    'neg' => sub {
    $_[0]->new( coefficients => [ map { -$_ } @{ $_[0]{coefficients} } ] );
    },
    fallback => 1;

sub new {
    my ( $class, %arg ) = @_;
    return bless { coefficients => $arg{coefficients} }, ref($class) || $class;
}

sub constant {
    my ( $class, $v ) = @_;
    return $class->new( coefficients => [ $v, (0) x 9 ] );
}

sub value { my ($self) = @_; return $self->{coefficients}[0] }

sub _lift { my ($x) = @_; return ref $x ? $x : Math::RiceMath::Gum::Jet->constant($x) }

sub _div { my ( $x, $y ) = @_; return $DIV->( $x, $y ) }

sub _lin {
    my ( $x, $y, $swap, $op ) = @_;
    ( $x, $y ) = ( _lift($y), $x ) if $swap;
    my $b = _lift($y)->{coefficients};
    my $i = 0;
    return $x->new( coefficients => [ map { $op->( $_, $b->[ $i++ ] ) } @{ $x->{coefficients} } ] );
}

# The product of two polynomials, cut after the third order.
sub _product {
    my ( $x, $y ) = @_;
    my @out = (0) x 10;
    for my $p ( 0 .. 9 ) {
        for my $q ( 0 .. 9 ) {
            my $at = $AT{ ( $PS[$p] + $PS[$q] ) . q{,} . ( $PT[$p] + $PT[$q] ) };
            $out[$at] += $x->{coefficients}[$p] * $y->{coefficients}[$q] if defined $at;
        }
    }
    return $x->new( coefficients => \@out );
}

# g(a) + g'(a) D + g''(a) D^2 / 2 + g'''(a) D^3 / 6 with the arguments g(a), g'(a), g''(a)/2, g'''(a)/6.
sub _compose {
    my ( $self, $v, @g ) = @_;
    my $d      = $self->new( coefficients => [ 0, @{ $self->{coefficients} }[ 1 .. 9 ] ] );
    my $square = $d * $d;
    my $cube   = $square * $d;
    my @out    = ($v);
    for my $k ( 1 .. 9 ) {
        push @out,
              $g[0] * $d->{coefficients}[$k]
            + $g[1] * $square->{coefficients}[$k]
            + $g[2] * $cube->{coefficients}[$k];
    }
    return $self->new( coefficients => \@out );
}

sub _reciprocal {
    my ($self) = @_;
    my $r = _div( 1, $self->value );
    return $self->_compose( $r, -$r * $r, $r * $r * $r, -$r * $r * $r * $r );
}

sub _fn {
    my ( $self, $name ) = @_;
    return $S->new( value => $self->value )->$name->value;
}

sub sqrt {    ## no critic (Subroutines::ProhibitBuiltinHomonyms) -- Rust Scalar method name
    my ($self) = @_;
    my $a      = $self->value;
    my $v      = $self->_fn('sqrt');
    my $first  = _div( 0.5,     $v );
    my $quad   = _div( -$first, 4 * $a );
    return $self->_compose( $v, $first, $quad, _div( -$quad, 2 * $a ) );
}

sub exp {    ## no critic (Subroutines::ProhibitBuiltinHomonyms) -- Rust Scalar method name
    my ($self) = @_;
    my $v = $self->_fn('exp');
    return $self->_compose( $v, $v, $v * 0.5, $v / 6 );
}

sub ln {
    my ($self) = @_;
    my $r = _div( 1, $self->value );
    return $self->_compose( $self->_fn('ln'), $r, -$r * $r * 0.5, $r * $r * $r / 3 );
}

sub sin {    ## no critic (Subroutines::ProhibitBuiltinHomonyms) -- Rust Scalar method name
    my ($self) = @_;
    my ( $s, $c ) = ( $self->_fn('sin'), $self->_fn('cos') );
    return $self->_compose( $s, $c, -$s * 0.5, -$c / 6 );
}

sub cos {    ## no critic (Subroutines::ProhibitBuiltinHomonyms) -- Rust Scalar method name
    my ($self) = @_;
    my ( $s, $c ) = ( $self->_fn('sin'), $self->_fn('cos') );
    return $self->_compose( $c, -$s, -$c * 0.5, $s / 6 );
}

sub powi {
    my ( $self, $n ) = @_;
    return $self->constant(1) if $n == 0;
    my $a          = $self->value;
    my $derivative = sub {
        my ($order) = @_;
        return 0 if $n >= 0 && $n < $order;
        my $factor = 1;
        $factor *= $n - $_ for 0 .. $order - 1;
        return $factor * pow( $a, $n - $order );
    };
    return $self->_compose(
        pow( $a, $n ),
        $derivative->(1),
        $derivative->(2) * 0.5,
        $derivative->(3) / 6
    );
}

sub _finite { my ($v) = @_; return $v == $v && abs($v) != $INF }

sub _bad {
    my ( $name, $why ) = @_;
    return Math::RiceMath::Gum::Error::InvalidInput->throw( $name, $why );
}

sub _check_inputs {
    my ( $x, $i, $j, $work ) = @_;
    _bad( 'x', 'must hold at least one value' ) if !@{$x};
    for my $v ( @{$x} ) { _bad( 'x', 'each value must be finite' ) if !_finite($v) }
    _bad( 'i',    'must be less than the input length' ) if $i < 0 || $i >= @{$x};
    _bad( 'j',    'must be less than the input length' ) if $j < 0 || $j >= @{$x};
    _bad( 'work', 'has the wrong length' )               if @{$work} != @{$x};
    return 1;
}

sub mixed_derivatives {
    my ( $model, $x, $i, $j, $work ) = @_;
    _check_inputs( $x, $i, $j, $work );
    for my $k ( 0 .. $#{$x} ) {
        my $jet = $work->[$k] = Math::RiceMath::Gum::Jet->constant( $x->[$k] );
        $jet->{coefficients}[1] = 1 if $k == $i;
        $jet->{coefficients}[2] = 1 if $k == $j;
    }
    my @factor = ( 1, 1, 1, 2, 1, 2, 6, 2, 2, 6 );
    my %out;
    my $c = $model->eval($work)->{coefficients};
    for my $k ( 0 .. 9 ) {
        my $v = $c->[$k] * $factor[$k];
        $v = unpack( 'f', pack( 'f', $v ) ) if $Math::RiceMath::Gum::Combine::PRECISION == 32;
        Math::RiceMath::Gum::Error::NoValue->throw('a derivative field is not finite')
            if !_finite($v);
        $out{ $FIELDS[$k] } = $v;
    }
    return Math::RiceMath::Gum::Derivatives->new(%out);
}

package Math::RiceMath::Gum::Derivatives;    ## no critic (Modules::ProhibitMultiplePackages) -- Rust type of the module

sub new {
    my ( $class, %arg ) = @_;
    return bless {%arg}, $class;
}

1;

__END__

=head1 NAME

Math::RiceMath::Gum::Jet - jets and the partial derivatives of a model up to order three

=head1 SYNOPSIS

    use Math::RiceMath::Gum::Jet qw(mixed_derivatives);
    my $d = mixed_derivatives( $model, [1.5], 0, 0, [0] );
    print $d->{d_ii};

=head1 DESCRIPTION

C<Jet> holds the ten Taylor coefficients (field C<coefficients>) of a model in
two directions. C<Derivatives> holds the fields C<value>, C<d_i>, C<d_j>,
C<d_ii>, C<d_ij>, C<d_jj>, C<d_iii>, C<d_iij>, C<d_ijj> and C<d_jjj>.

=head1 FUNCTIONS

=head2 mixed_derivatives( $model, $x, $i, $j, $work )

Evaluates the model once in jets and returns a C<Derivatives> object.
C<$work> is an array reference of the length of C<$x>. Throws C<InvalidInput>
for bad arguments and C<NoValue> for a field that is not finite.

=head1 METHODS

=head2 new

Makes a jet from C<coefficients>.

=head2 constant

A jet with only the first coefficient.

=head2 value

The first coefficient.

=head2 sqrt

The square root, by the Taylor expansion.

=head2 exp

The exponential, by the Taylor expansion.

=head2 ln

The natural logarithm, by the Taylor expansion.

=head2 sin

The sine, by the Taylor expansion.

=head2 cos

The cosine, by the Taylor expansion.

=head2 powi

The integer power, by the Taylor expansion.

=cut
