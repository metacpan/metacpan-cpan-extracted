package Math::RiceMath::Gum::Scalar;

use strict;
use warnings;
use POSIX qw(copysign pow);

my $INF = 9**9**9;
my $NAN = $INF - $INF;

our $VERSION = 'v0.1.2';

use overload
    '+' => sub {
    _bin( @_, sub { $_[0] + $_[1] } );
    },
    '-' => sub {
    _bin( @_, sub { $_[0] - $_[1] } );
    },
    '*' => sub {
    _bin( @_, sub { $_[0] * $_[1] } );
    },
    '/' => sub {
    _bin( @_, \&_divide );
    },
    'neg'    => sub { $_[0]->new( value => -$_[0]->{value} ) },
    fallback => 1;

sub new {
    my ( $class, %arg ) = @_;
    return bless { value => $arg{value} }, ref($class) || $class;
}

sub constant { my ( $class, $v ) = @_; return $class->new( value => $v ) }
sub value { my ($self) = @_; return $self->{value} }

sub sqrt {    ## no critic (Subroutines::ProhibitBuiltinHomonyms) -- Rust Scalar method name
    my ($self) = @_;
    return $self->new( value => $self->{value} < 0 ? $NAN : CORE::sqrt $self->{value} );
}

sub exp {    ## no critic (Subroutines::ProhibitBuiltinHomonyms) -- Rust Scalar method name
    my ($self) = @_;
    return $self->new( value => CORE::exp $self->{value} );
}

sub ln {
    my ($self) = @_;
    return $self->new(
          value => $self->{value} < 0 ? $NAN
        : $self->{value} == 0 ? -$INF
        :                       CORE::log $self->{value}
    );
}

sub sin {    ## no critic (Subroutines::ProhibitBuiltinHomonyms) -- Rust Scalar method name
    my ($self) = @_;
    return $self->new( value => CORE::sin $self->{value} );
}

sub cos {    ## no critic (Subroutines::ProhibitBuiltinHomonyms) -- Rust Scalar method name
    my ($self) = @_;
    return $self->new( value => CORE::cos $self->{value} );
}
sub powi { my ( $s, $n ) = @_; return $s->new( value => pow( $s->{value}, $n ) ) }

sub _divide {
    my ( $x, $y ) = @_;
    return $x / $y if $y != 0;
    return $NAN    if $x == 0 || $x != $x;
    return copysign( $INF, $x ) * copysign( 1, $y );
}

sub _bin {
    my ( $a, $b, $swap, $op ) = @_;
    my $bv = ref $b ? $b->{value} : $b;
    my ( $x, $y ) = $swap ? ( $bv, $a->{value} ) : ( $a->{value}, $bv );
    return $a->new( value => $op->( $x, $y ) );
}

package Math::RiceMath::Gum::Model;    ## no critic (Modules::ProhibitMultiplePackages) -- one file per Rust module

sub new {
    my ( $class, %arg ) = @_;
    return bless { 'eval' => $arg{'eval'} }, $class;
}

## no critic (ErrorHandling::RequireCheckingReturnValueOfEval) -- model method is not builtin eval
sub eval {    ## no critic (Subroutines::ProhibitBuiltinHomonyms) -- Rust Model method name
    my ( $self, $x ) = @_;
    return $self->{eval}->($x);
}

1;

__END__

=head1 NAME

Math::RiceMath::Gum::Scalar - the number class and the measurement model

=head1 SYNOPSIS

    use Math::RiceMath::Gum::Scalar;
    my $p = Math::RiceMath::Gum::Model->new( eval => sub { $_[0][0]->powi(2) / $_[0][1] } );
    my $y = $p->eval( [ map { Math::RiceMath::Gum::Scalar->constant($_) } 2, 4 ] );
    print $y->value;    # 1

=head1 DESCRIPTION

C<Scalar> holds one plain value (field C<value>) and has the operations of the
Rust trait: C<constant>, C<value>, C<sqrt>, C<exp>, C<ln>, C<sin>, C<cos>, C<powi>
and the operators C<+ - * /> and unary minus. C<Model> holds the code
reference C<eval> of a model C<Y = f(X1, ..., XN)>.

=head1 METHODS

=head2 new

Makes an object from named fields.

=head2 constant

A constant of the given value.

=head2 value

The value.

=head2 sqrt

The square root.

=head2 exp

C<e> raised to the power of the value.

=head2 ln

The natural logarithm.

=head2 sin

The sine.

=head2 cos

The cosine.

=head2 powi

The value raised to an integer power.

=head2 eval

(C<Model>) Calls the model with an array reference of inputs.

=cut
