package Math::RiceMath::Gum::Budget;
use strict;
use warnings;
use Math::RiceMath::Gum::Welch;
use Math::RiceMath::Gum::Coverage;
use Math::RiceMath::Gum::Dual;
use Math::RiceMath::Gum::Summary;
my $F_SENSITIVITY_COEFFICIENTS = Math::RiceMath::Gum::Dual->can('sensitivity_coefficients');
my $F_COMBINED_STANDARD_UNCERTAINTY_CORRELATED
    = Math::RiceMath::Gum::Combine->can('combined_standard_uncertainty_correlated');
my $F_COMBINED_STANDARD_UNCERTAINTY
    = Math::RiceMath::Gum::Combine->can('combined_standard_uncertainty');
my $F_EFFECTIVE_DEGREES_OF_FREEDOM
    = Math::RiceMath::Gum::Welch->can('effective_degrees_of_freedom');
my $F_COVERAGE_FACTOR = Math::RiceMath::Gum::Coverage->can('coverage_factor');
our $VERSION = 'v0.1.1';
my ( $NU, $PROB, $WIDTH ) = (
    Math::RiceMath::Gum::Welch->can('_nu'),
    Math::RiceMath::Gum::Summary->can('_prob'),
    Math::RiceMath::Gum::Welch->can('_width')
);
my ( $R, $BAD, $VAL, $CU, $LEN, $FINITE, $ALL )
    = map { Math::RiceMath::Gum::Combine->can($_) }
    qw(_round _bad _value _check_c_u _check_len _finite _all_finite);
sub new { my ( $class, %arg ) = @_; return bless {%arg}, $class }

sub uncertainty_budget {    ## no critic (Subroutines::ProhibitManyArgs) -- Rust signature
    my ( $model, $x, $u, $nu, $r, $p, $work, $c ) = @_;
    my $y = $F_SENSITIVITY_COEFFICIENTS->( $model, $x, $work, $c );
    $CU->( $c, $u );
    $NU->( $nu, scalar @{$x} );
    $PROB->($p);
    my $finite = grep { $FINITE->($_) } @{$nu};
    $BAD->( 'nu', 'correlated inputs require infinite degrees of freedom' )
        if defined $r && $finite;
    my $uc
        = defined $r
        ? $F_COMBINED_STANDARD_UNCERTAINTY_CORRELATED->( $c, $u, $r )
        : $F_COMBINED_STANDARD_UNCERTAINTY->( $c, $u );
    my $df = $finite ? $F_EFFECTIVE_DEGREES_OF_FREEDOM->( $c, $u, $nu ) : 9**9**9;
    my $k  = $F_COVERAGE_FACTOR->( $p, $df );
    return __PACKAGE__->new(
        y                             => $y,
        combined_standard_uncertainty => $uc,
        effective_degrees_of_freedom  => $df,
        coverage_factor               => $k,
        expanded_uncertainty          => $VAL->( $R->( $k * $uc ) )
    );
}

sub _check {
    my ( $c, $u, $out ) = @_;
    my $n = $CU->( $c, $u );
    $LEN->( 'out', $out, $n );
    return $F_COMBINED_STANDARD_UNCERTAINTY->( $c, $u );
}

sub uncertainty_contributions {
    my ( $c, $u, $out ) = @_;
    my $uc = _check( $c, $u, $out );
    @{$out} = map { $R->( abs( $c->[$_] ) * $u->[$_] ) } 0 .. $#{$c};
    return $uc;
}

sub contribution_shares {
    my ( $c, $u, $out ) = @_;
    my $uc = _check( $c, $u, $out );
    Math::RiceMath::Gum::Error::NoValue->throw('zero uncertainty has no shares') if $uc <= 0;
    my @t = map { $R->( abs( $c->[$_] ) * $u->[$_] ) } 0 .. $#{$c};
    my $m = 0;
    for (@t) { $m = $_ if $_ > $m }
    my $s = 0;
    @{$out} = map { $R->( $R->( $_ / $m ) * $R->( $_ / $m ) ) } @t;
    for ( @{$out} ) { $s = $R->( $s + $_ ) }
    @{$out} = map { $R->( $_ / $s ) } @{$out};
    return $uc;
}

sub relative_uncertainty_power_model {
    my ( $p, $x, $u ) = @_;
    $BAD->( 'p', 'must not be empty' ) if !@{$p};
    $ALL->( 'p', $p );
    $LEN->( 'x', $x, scalar @{$p} );
    $ALL->( 'x', $x );
    $BAD->( 'x', 'must be nonzero' ) if grep { abs($_) <= 0 } @{$x};
    $LEN->( 'u', $u, scalar @{$p} );
    $WIDTH->( $_, 'u' ) for @{$u};
    my @t = map { $VAL->( abs( $R->( $R->( $p->[$_] * $u->[$_] ) / $x->[$_] ) ) ) } 0 .. $#{$p};
    my $m = 0;
    for (@t) { $m = $_ if $_ > $m }
    return 0 if $m <= 0;
    my $s = 0;
    for (@t) { my $w = $R->( $_ / $m ); $s = $R->( $s + $R->( $w * $w ) ) }
    return $VAL->( $m * $R->( sqrt($s) ) );
}
1;
__END__

=head1 NAME

Math::RiceMath::Gum::Budget - complete first-order budget and contributions

=head1 DESCRIPTION

C<new(%fields)> constructs a C<Budget> with Rust field names; see L<Math::RiceMath::Gum>.

=cut
