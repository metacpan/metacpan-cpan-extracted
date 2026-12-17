package Math::RiceMath::Algebras::Scalar;
use 5.020;
use strict;
use warnings;
use Exporter qw(import);
use Math::BigInt;
use POSIX                           ();
use Math::RiceMath::Algebras::Error qw(invalid fit);
our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(scalar_type);
my $I64_MIN  = Math::BigInt->new('-9223372036854775808');
my $I64_MAX  = Math::BigInt->new('9223372036854775807');
my $PI       = 4 * atan2 1, 1;
my %CONSTANT = (
    i64 => { mantissa_digits => 63 },
    f32 => {
        half            => 0.5,
        two             => 2.0,
        epsilon         => 2**-23,
        mantissa_digits => 24,
        max             => ( 2 - 2**-23 ) * 2**127,
        min_positive    => 2**-126,
        pi              => unpack( 'f', pack 'f', $PI ),
    },
    f64 => {
        half            => 0.5,
        two             => 2.0,
        epsilon         => 2**-52,
        mantissa_digits => 53,
        max             => 1.7976931348623157e308,
        min_positive    => 2.2250738585072014e-308,
        pi              => $PI,
    },
);
my %ELEMENTARY = (
    abs   => sub { return abs $_[0] },
    sqrt  => sub { return sqrt $_[0] },
    exp   => sub { return exp $_[0] },
    ln    => sub { return log $_[0] },
    sin   => sub { return sin $_[0] },
    cos   => sub { return cos $_[0] },
    atan  => sub { return atan2 $_[0], 1 },
    atan2 => sub { return atan2 $_[0], $_[1] },
    powf  => sub { return $_[0]**$_[1] },
    ( map { ( $_ => POSIX->can($_) ) } qw(hypot tan sinh cosh tanh atanh) ),
    exp_m1 => sub { return POSIX::expm1( $_[0] ) },
    ln_1p  => sub { return POSIX::log1p( $_[0] ) },
    scale2 => sub { return POSIX::ldexp( $_[0], $_[1] ) },
);
my %BIG   = ( add => 'badd', sub => 'bsub', mul => 'bmul' );
my %FLOAT = (
    add => sub { return $_[0] + $_[1] },
    sub => sub { return $_[0] - $_[1] },
    mul => sub { return $_[0] * $_[1] },
);
sub scalar_type { my ($kind) = @_; return __PACKAGE__->new( kind => $kind ) }

sub new {
    my ( $class, %fields ) = @_;
    my $kind = $fields{kind};
    invalid( 'kind', 'the kind must be i64, f32 or f64' )->throw
        if !defined $kind || !$CONSTANT{$kind};
    my $int = $kind eq 'i64';
    return bless { kind => $kind, zero => $int ? 0 : 0.0, one => $int ? 1 : 1.0 }, $class;
}
sub kind { my ($self) = @_; return $self->{kind} }
sub zero { my ($self) = @_; return $self->{zero} }
sub one  { my ($self) = @_; return $self->{one} }

sub constant {
    my ( $self, $name ) = @_;
    return $CONSTANT{ $self->{kind} }{$name}
        // invalid( 'name', 'there is no such constant for this kind' )->throw;
}

sub from_f64 {
    my ( $self, $v ) = @_;
    return $self->{kind} eq 'f32' ? unpack( 'f', pack 'f', $v ) : 0.0 + $v;
}
sub to_f64      { my ( $self, $v ) = @_; return 0.0 + $v }
sub is_finite   { my ( $self, $v ) = @_; return ( $v - $v ) == 0       ? 1  : 0 }
sub is_valid    { my ( $self, $v ) = @_; return $self->{kind} eq 'i64' ? 1  : $self->is_finite($v) }
sub from_sign   { my ( $self, $v ) = @_; return $self->{kind} eq 'i64' ? $v : 0.0 + $v }
sub _int_result { my ($v) = @_; return ( $v < $I64_MIN || $v > $I64_MAX ) ? undef : 0 + $v->bstr }

sub _checked {
    my ( $self, $op, $a, $b ) = @_;
    my $big = $BIG{$op};
    return _int_result( Math::BigInt->new("$a")->$big( Math::BigInt->new("$b") ) )
        if $self->{kind} eq 'i64';
    my $r = $self->from_f64( $FLOAT{$op}->( $a, $b ) );
    return $self->is_finite($r) ? $r : undef;
}
sub checked_add { my ( $self, $a, $o ) = @_; return $self->_checked( 'add', $a, $o ) }
sub checked_sub { my ( $self, $a, $o ) = @_; return $self->_checked( 'sub', $a, $o ) }
sub checked_mul { my ( $self, $a, $o ) = @_; return $self->_checked( 'mul', $a, $o ) }

sub checked_neg {
    my ( $self, $v ) = @_;
    return $self->{kind} eq 'i64' ? _int_result( Math::BigInt->new("$v")->bneg ) : -$v;
}
sub add      { my ( $self, $a, $o ) = @_; return fit( $self->checked_add( $a, $o ) ) }
sub sub_     { my ( $self, $a, $o ) = @_; return fit( $self->checked_sub( $a, $o ) ) }
sub mul      { my ( $self, $a, $o ) = @_; return fit( $self->checked_mul( $a, $o ) ) }
sub exponent { my ( $self, $v ) = @_; return ( POSIX::frexp($v) )[1] - 1 }

sub elementary {
    my ( $self, $name, @args ) = @_;
    my $code = $ELEMENTARY{$name}
        // invalid( 'name', 'there is no such elementary function' )->throw;
    return $self->from_f64( $code->(@args) );
}
1;
__END__

=head1 NAME

Math::RiceMath::Algebras::Scalar - the coefficient types i64, f32 and f64

=head1 SYNOPSIS

    use Math::RiceMath::Algebras::Scalar qw(scalar_type); my $t = scalar_type("i64");
    print $t->mul( 6, 7 ), "\n";

=head1 DESCRIPTION

C<scalar_type> and C<new> construct a hash-based scalar type; C<kind>, C<zero>, C<one> and C<constant> read its properties. Invalid kinds throw C<InvalidInput>. C<from_f64>, C<to_f64>, C<from_sign>, C<is_finite>, C<is_valid>, C<exponent> and C<elementary> provide the conversions and floating operations of Rust's traits. C<checked_add>, C<checked_sub>, C<checked_mul> and C<checked_neg> return a value or C<undef> on overflow. C<add>, C<sub_> and C<mul> throw C<NoValue> instead.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>.

=head1 LICENSE

Copyright Kevin J. Rice. Licensed under MIT OR Apache-2.0, at your option.

=cut
