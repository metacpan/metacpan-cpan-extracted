package Math::RiceMath::FiniteMath::Input;

use strict;
use warnings;
use Math::RiceMath::FiniteMath::Error ();

our $VERSION = 'v0.1.1';

use Exporter 'import';
our @EXPORT_OK = qw(
    check_finite check_rate check_non_negative check_positive check_count
    check_dim check_len check_values value is_finite
);

my $E = 'Math::RiceMath::FiniteMath::Error';

sub is_finite {
    my ($v) = @_;
    return defined $v && $v == $v && abs($v) != 9**9**9;
}

sub _invalid {
    my ( $name, $reason ) = @_;
    return "${E}::InvalidInput"->throw( name => $name, reason => $reason );
}

# Rule I1: v is finite.
sub check_finite {
    my ( $name, $v ) = @_;
    return is_finite($v) ? 1 : _invalid( $name, 'must be finite' );
}

# Rule I2: a rate is finite and greater than -1.
sub check_rate {
    my ( $name, $v ) = @_;
    return is_finite($v) && $v > -1
        ? 1
        : _invalid( $name, 'must be finite and greater than -1' );
}

# Rule I3: v is finite and at least 0.
sub check_non_negative {
    my ( $name, $v ) = @_;
    return is_finite($v) && $v >= 0
        ? 1
        : _invalid( $name, 'must be finite and at least 0' );
}

# Rule I3: v is finite and greater than 0.
sub check_positive {
    my ( $name, $v ) = @_;
    return is_finite($v) && $v > 0
        ? 1
        : _invalid( $name, 'must be finite and greater than 0' );
}

# Rule I4: an integer input is in lo..=hi.
sub check_count {
    my ( $name, $v, $lo, $hi ) = @_;
    return $v >= $lo && $v <= $hi ? 1 : _invalid( $name, 'is outside its range' );
}

# Rule I4: a dimension is at least 1.
sub check_dim {
    my ( $name, $v ) = @_;
    return $v >= 1 ? 1 : _invalid( $name, 'must be at least 1' );
}

# Rule I6: an array ref has the length expected.
sub check_len {
    my ( $name, $s, $expected ) = @_;
    return 1 if @{$s} == $expected;
    return "${E}::LengthMismatch"->throw(
        name     => $name,
        expected => $expected,
        found    => scalar @{$s},
    );
}

# Rules I5 and I1: every value is finite and there are at least `least` values.
sub check_values {
    my ( $name, $s, $least ) = @_;
    return _invalid( $name, 'has too few values' ) if @{$s} < $least;
    return 1                                       if !grep { !is_finite($_) } @{$s};
    return _invalid( $name, 'must hold only finite values' );
}

# Returns v when it is finite, else throws NoValue.
sub value {
    my ($v) = @_;
    return $v if is_finite($v);
    return "${E}::NoValue"->throw( reason => 'the formula gives no finite value for these inputs' );
}

package Math::RiceMath::FiniteMath::When;    ## no critic (Modules::ProhibitMultiplePackages) -- the When class ships with the input checks

use Carp ();

$Math::RiceMath::FiniteMath::When::VERSION = 'v0.1.1';

my %NAME = ( End => 0, Begin => 1 );

sub new {
    my ( $class, $variant ) = @_;
    $variant = 'End' if !defined $variant;
    Carp::croak("unknown When: $variant") if !exists $NAME{$variant};
    return bless { variant => $variant }, $class;
}

sub end     { my ($self) = @_; return $self->new('End') }
sub begin   { my ($self) = @_; return $self->new('Begin') }
sub variant { my ($self) = @_; return $self->{variant} }
sub factor  { my ($self) = @_; return $NAME{ $self->{variant} } }

1;

__END__

=head1 NAME

Math::RiceMath::FiniteMath::Input - input checks and the C<When> class

=head1 SYNOPSIS

    use Math::RiceMath::FiniteMath::Input ();

=head1 DESCRIPTION

Input checks and the C<Math::RiceMath::FiniteMath::When> class. C<When-E<gt>new> defaults to End. C<end> and C<begin> create timing objects. C<variant> gives End or Begin. C<factor> gives 0 or 1, respectively. See L<Math::RiceMath::FiniteMath/FUNCTIONS> for call forms, input limits, results and examples. See L<Math::RiceMath::FiniteMath/ERRORS> for error classes, fields and methods.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>.

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0.

=cut
