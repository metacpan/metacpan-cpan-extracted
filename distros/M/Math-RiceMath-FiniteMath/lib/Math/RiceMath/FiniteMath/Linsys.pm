package Math::RiceMath::FiniteMath::Linsys;
use strict;
use warnings;
use Math::RiceMath::FiniteMath::Error ();
use Math::RiceMath::FiniteMath::Input qw(check_dim check_len check_values value);
use Exporter "import";
our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(determinant solve inverse);

my $EPSILON = 2**-52;

# Returns n*n; n*n must fit in the 64-bit usize of the Rust code.
sub _dimension {
    my ($n) = @_;
    check_dim( "n", $n );
    Math::RiceMath::FiniteMath::Error::InvalidInput->throw(
        name   => "n",
        reason => "matrix size overflows usize"
    ) if $n >= 2**32;
    return $n * $n;
}

# Row operations act on the augmented rows [matrix | right-hand sides] of width w.
sub _eliminate {
    my ( $n, $w, $m, $singular_check ) = @_;
    my $max = 0;
    for my $i ( 0 .. $n - 1 ) {
        for my $v ( @{$m}[ $i * $w .. $i * $w + $n - 1 ] ) { $max = abs $v if abs $v > $max }
    }
    my $threshold = ( $n * $EPSILON ) * $max;
    my $det       = 1;
    for my $k ( 0 .. $n - 1 ) {
        my $pivot = $k;
        for my $i ( $k + 1 .. $n - 1 ) {
            $pivot = $i if abs( $m->[ $i * $w + $k ] ) > abs( $m->[ $pivot * $w + $k ] );
        }
        my $p = $m->[ $pivot * $w + $k ];
        Math::RiceMath::FiniteMath::Error::Singular->throw
            if $singular_check && abs $p <= $threshold;
        return 0 if $p == 0;
        if ( $pivot != $k ) {
            @{$m}[ $k * $w .. $k * $w + $w - 1, $pivot * $w .. $pivot * $w + $w - 1 ]
                = @{$m}[ $pivot * $w .. $pivot * $w + $w - 1, $k * $w .. $k * $w + $w - 1 ];
            $det = -$det;
        }
        $det = $det * $p if !$singular_check;
        for my $i ( $k + 1 .. $n - 1 ) {
            my $factor = $m->[ $i * $w + $k ] / $p;
            $m->[ $i * $w + $k ] = 0;
            for my $j ( $k + 1 .. $w - 1 ) {
                $m->[ $i * $w + $j ]
                    = value( $m->[ $i * $w + $j ] - $factor * $m->[ $k * $w + $j ] );
            }
        }
    }
    return $det;
}

sub _back_substitute {
    my ( $n, $w, $m, $out ) = @_;
    my $cols = $w - $n;
    for my $i ( reverse 0 .. $n - 1 ) {
        for my $j ( $n .. $w - 1 ) {
            my $v = $m->[ $i * $w + $j ];
            for my $k ( $i + 1 .. $n - 1 ) { $v = $v - $m->[ $i * $w + $k ] * $m->[ $k * $w + $j ] }
            $m->[ $i * $w + $j ] = value( $v / $m->[ $i * $w + $i ] );
            $out->[ $i * $cols + $j - $n ] = $m->[ $i * $w + $j ];
        }
    }
    return;
}

sub _augment {
    my ( $n, $a, $rhs ) = @_;
    my $cols = $n ? @{$rhs} / $n : 0;
    return [
        map {
            (   @{$a}[ $_ * $n .. $_ * $n + $n - 1 ],
                @{$rhs}[ $_ * $cols .. $_ * $cols + $cols - 1 ]
            )
        } 0 .. $n - 1
    ];
}

sub determinant {
    my ( $n, $a, $work ) = @_;
    my $size = _dimension($n);
    check_len( @{$_} ) for [ "a", $a, $size ], [ "work", $work, $size ];
    check_values( "a", $a, $size );
    @{$work} = @{$a};
    return value( _eliminate( $n, $n, $work, 0 ) );
}

sub solve {
    my ( $n, $a, $b, $x, $work ) = @_;
    my $size = _dimension($n);
    check_len( @{$_} )
        for [ "a", $a, $size ], [ "work", $work, $size ], [ "b", $b, $n ], [ "x", $x, $n ];
    check_values( "a", $a, $size );
    check_values( "b", $b, $n );
    @{$work} = @{$a};
    @{$x}    = @{$b};
    my $m = _augment( $n, $a, $b );
    _eliminate( $n, $n + 1, $m, 1 );
    _back_substitute( $n, $n + 1, $m, $x );
    return;
}

sub inverse {
    my ( $n, $a, $out, $work ) = @_;
    my $size = _dimension($n);
    check_len( @{$_} ) for [ "a", $a, $size ], [ "out", $out, $size ], [ "work", $work, $size ];
    check_values( "a", $a, $size );
    @{$work} = @{$a};
    my @id = (0) x $size;
    $id[ $_ * $n + $_ ] = 1 for 0 .. $n - 1;
    my $m = _augment( $n, $a, \@id );
    _eliminate( $n, 2 * $n, $m, 1 );
    _back_substitute( $n, 2 * $n, $m, $out );
    return;
}
1;
__END__

=head1 NAME

Math::RiceMath::FiniteMath::Linsys - determinant, linear solve and inverse

=head1 SYNOPSIS

    use Math::RiceMath::FiniteMath::Linsys ();

=head1 DESCRIPTION

Determinants, linear systems and inverse matrices. See L<Math::RiceMath::FiniteMath/FUNCTIONS> for call forms, input limits, results and examples. See L<Math::RiceMath::FiniteMath/ERRORS> for error classes, fields and methods.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>.

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0.

=cut
