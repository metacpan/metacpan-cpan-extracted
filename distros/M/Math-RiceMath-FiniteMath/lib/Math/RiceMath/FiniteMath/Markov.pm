package Math::RiceMath::FiniteMath::Markov;
use strict;
use warnings;
use Math::RiceMath::FiniteMath::Input
    qw(check_dim check_len check_values check_non_negative check_count is_finite value);
use Math::RiceMath::FiniteMath::Matrix ();
use Math::RiceMath::FiniteMath::Linsys qw(solve);
use Exporter 'import';
our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(is_row_stochastic distribution_after stationary_distribution);

sub _dimension {
    my ($n) = @_;
    check_dim( 'n', $n );
    return Math::RiceMath::FiniteMath::Matrix::matrix_length( 'n', $n, $n );
}

sub is_row_stochastic {
    my ( $n, $p, $tol ) = @_;
    my $size = _dimension($n);
    check_len( 'p', $p, $size );
    check_values( 'p', $p, $size );
    check_non_negative( 'tol', $tol );
    for my $i ( 0 .. $n - 1 ) {
        my $sum = 0.0;
        for my $v ( @{$p}[ $i * $n .. $i * $n + $n - 1 ] ) {
            return 0 if $v < 0;
            $sum = $sum + $v;
        }
        return 0 if !is_finite($sum) || abs( $sum - 1 ) > $tol;
    }
    return 1;
}

sub distribution_after {    ## no critic (Subroutines::ProhibitManyArgs) -- matches the Rust matrix signature
    my ( $n, $p, $start, $steps, $out, $work ) = @_;
    my $size = _dimension($n);
    check_len( @{$_} )
        for [ 'p', $p, $size ], [ 'start', $start, $n ], [ 'out', $out, $n ],
        [ 'work', $work, $n ];
    check_values( 'p',     $p,     $size );
    check_values( 'start', $start, $n );
    check_count( 'steps', $steps, 0, 4_294_967_295 );
    @{$out} = @{$start};
    for ( 1 .. $steps ) {
        Math::RiceMath::FiniteMath::Matrix::matrix_product( 1, $n, $n, $out, $p, $work );
        @{$out} = @{$work};
    }
    return;
}

sub stationary_distribution {
    my ( $n, $p, $out, $work ) = @_;
    my $size = _dimension($n);
    my $wl   = Math::RiceMath::FiniteMath::Matrix::matrix_length( 'n', 2, $size, $n );
    check_len( @{$_} ) for [ 'p', $p, $size ], [ 'out', $out, $n ], [ 'work', $work, $wl ];
    check_values( 'p', $p, $size );
    my @a;
    for my $i ( 0 .. $n - 1 ) {
        for my $j ( 0 .. $n - 1 ) {
            push @a, $i == $n - 1 ? 1 : value( $p->[ $j * $n + $i ] - ( $i == $j ? 1 : 0 ) );
        }
    }
    my @rhs     = ( (0) x ( $n - 1 ), 1 );
    my @scratch = (0) x $size;
    solve( $n, \@a, \@rhs, $out, \@scratch );
    @{$work} = ( @a, @rhs, @scratch );
    return;
}
1;
__END__

=head1 NAME

Math::RiceMath::FiniteMath::Markov - finite Markov chains

=head1 SYNOPSIS

    use Math::RiceMath::FiniteMath::Markov ();

=head1 DESCRIPTION

Stochastic matrix checks, state distributions and stationary distributions. See L<Math::RiceMath::FiniteMath/FUNCTIONS> for call forms, input limits, results and examples. See L<Math::RiceMath::FiniteMath/ERRORS> for error classes, fields and methods.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>.

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0.

=cut
