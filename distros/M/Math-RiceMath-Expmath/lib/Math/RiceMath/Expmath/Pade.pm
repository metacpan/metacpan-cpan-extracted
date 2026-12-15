package Math::RiceMath::Expmath::Pade;
use 5.020;
use strict;
use warnings;
use Exporter qw(import);
use POSIX    qw(isfinite exp log);
use Math::RiceMath::Expmath::Error;
our @EXPORT_OK = qw(pade pade_eval series_reciprocal series_exp series_log);

# Perl can retain integer arithmetic; round each intermediate operation to a double.
sub _double { my ($value) = @_; return unpack 'd', pack 'd', $value; }

sub _invalid {
    my ( $name, $reason ) = @_;
    return Math::RiceMath::Expmath::Error::InvalidInput->throw( name => $name, reason => $reason );
}

sub _no_value {
    my ($reason) = @_;
    return Math::RiceMath::Expmath::Error::NoValue->throw( reason => $reason );
}

sub _finite {
    my ( $name, $a ) = @_;
    _invalid( $name, 'must be finite' ) if grep { !isfinite($_) } @{$a};
    return;
}

sub pade {
    my ( $c, $num, $den, $work ) = @_;
    _invalid( 'num', 'must not be empty' ) if !@{$num};
    _invalid( 'den', 'must not be empty' ) if !@{$den};
    my ( $l, $m ) = ( @{$num} - 1, @{$den} - 1 );
    my $count = $l + $m + 1;
    _invalid( 'c', 'too few coefficients' ) if @{$c} < $count;
    _finite( 'c', [ @{$c}[ 0 .. $count - 1 ] ] );
    $c = [ map { _double($_) } @{$c}[ 0 .. $count - 1 ] ];
    my $w = $m + 1;
    _invalid( 'work', 'too short' ) if @{$work} < $m * $w;

    for my $i ( 0 .. $m - 1 ) {
        for my $j ( 0 .. $m - 1 ) {
            $work->[ $i * $w + $j ] = $j <= $l + $i ? $c->[ $l + $i - $j ] : 0;
        }
        $work->[ $i * $w + $m ] = -$c->[ $l + $i + 1 ];
    }
    _eliminate( $work, $m, $w );
    for my $i ( reverse 0 .. $m - 1 ) {
        my $s = $work->[ $i * $w + $m ];
        for my $j ( $i + 2 .. $m ) {
            $s = _double( $s - _double( $work->[ $i * $w + $j - 1 ] * $den->[$j] ) );
        }
        $den->[ $i + 1 ] = $s / $work->[ $i * $w + $i ];
    }
    $den->[0] = 1;
    for my $i ( 0 .. $l ) {
        my $s   = $c->[$i];
        my $end = $i < $m ? $i : $m;
        for my $j ( 1 .. $end ) { $s = _double( $s + _double( $c->[ $i - $j ] * $den->[$j] ) ); }
        $num->[$i] = $s;
    }
    _no_value('nonfinite output coefficient') if grep { !isfinite($_) } ( @{$num}, @{$den} );
    return;
}

sub _eliminate {
    my ( $a, $m, $w ) = @_;
    for my $col ( 0 .. $m - 1 ) {
        my ( $pivot, $largest ) = ( $col, 0 );
        for my $r ( $col .. $m - 1 ) {
            my $v = abs( $a->[ $r * $w + $col ] );
            ( $pivot, $largest ) = ( $r, $v ) if $v > $largest;
        }
        _no_value('singular system') if !( $largest > 0 );
        if ( $pivot != $col ) {
            for my $j ( 0 .. $m ) {
                my ( $x, $y ) = ( $col * $w + $j, $pivot * $w + $j );
                @{$a}[ $x, $y ] = @{$a}[ $y, $x ];
            }
        }
        for my $r ( $col + 1 .. $m - 1 ) {
            my $f = $a->[ $r * $w + $col ] / $a->[ $col * $w + $col ];
            for my $j ( $col .. $m ) {
                $a->[ $r * $w + $j ]
                    = _double( $a->[ $r * $w + $j ] - _double( $f * $a->[ $col * $w + $j ] ) );
            }
        }
    }
    return;
}

sub _horner {
    my ( $a, $x ) = @_;
    my $s = _double( $a->[-1] );
    $x = _double($x);
    for my $i ( reverse 0 .. @{$a} - 2 ) {
        $s = _double( _double( $s * $x ) + _double( $a->[$i] ) );
    }
    return $s;
}

sub pade_eval {
    my ( $num, $den, $x ) = @_;
    for my $pair ( [ 'num', $num ], [ 'den', $den ] ) {
        my ( $name, $a ) = @{$pair};
        _invalid( $name, 'must not be empty' ) if !@{$a};
        _finite( $name, $a );
    }
    _finite( 'x', [$x] );
    my $p = _horner( $num, $x );
    my $q = _horner( $den, $x );
    _no_value('zero or undefined denominator') if !( abs($q) > 0 );
    my $v = $p / $q;
    _no_value('nonfinite quotient') if !isfinite($v);
    return $v;
}
sub series_reciprocal { my ( $f, $out ) = @_; return _series( $f, $out, 'reciprocal' ); }
sub series_exp        { my ( $f, $out ) = @_; return _series( $f, $out, 'exp' ); }
sub series_log        { my ( $f, $out ) = @_; return _series( $f, $out, 'log' ); }

sub _series {
    my ( $f, $out, $method ) = @_;
    my $n = @{$out};
    _invalid( 'out', 'length must be in 1..=32' ) if $n < 1 || $n > 32;
    _invalid( 'f',   'too few coefficients' )     if @{$f} < $n;
    _finite( 'f', [ @{$f}[ 0 .. $n - 1 ] ] );
    $f = [ map { _double($_) } @{$f}[ 0 .. $n - 1 ] ];
    my $f0 = $f->[0];
    _invalid( 'f', 'constant outside the series domain' )
        if ( $method eq 'reciprocal' && abs($f0) <= 0 ) || ( $method eq 'log' && $f0 <= 0 );

    for my $i ( 0 .. $n - 1 ) {
        my $v
            = $i                      ? _term( $f, $out, $method, $i )
            : $method eq 'reciprocal' ? 1 / $f0
            : $method eq 'exp'        ? exp($f0)
            :                           log($f0);
        _no_value('nonfinite series coefficient') if !isfinite($v);
        $out->[$i] = $v;
    }
    return;
}

sub _term {
    my ( $f, $out, $method, $i ) = @_;
    my $s   = 0;
    my $end = $method eq 'log' ? $i - 1 : $i;
    for my $k ( 1 .. $end ) {
        my $h = $i - $k;
        my $term
            = $method eq 'reciprocal' ? _double( $f->[$k] * $out->[$h] )
            : $method eq 'exp'        ? _double( _double( $k * $f->[$k] ) * $out->[$h] )
            :                           _double( _double( $k * $out->[$k] ) * $f->[$h] );
        $s = _double( $s + $term );
    }
    return ( $s ? -$s : -0.0 ) / $f->[0] if $method eq 'reciprocal';
    return $s / $i                       if $method eq 'exp';
    return _double( $f->[$i] - $s / $i ) / $f->[0];
}
1;
__END__
=head1 NAME

Math::RiceMath::Expmath::Pade - Pade approximants and truncated series

=head1 SYNOPSIS

    use Math::RiceMath::Expmath::Pade qw(pade_eval);
    print pade_eval( [ 1, 1 ], [ 1, -1 ], 0.5 ), "\n";

=head1 DESCRIPTION

The five functions documented in L<Math::RiceMath::Expmath> use increasing-power Taylor coefficients and caller-owned array references. They preserve the Rust operation order with double-precision arithmetic and throw structured errors. F32 fixture inputs are evaluated as doubles; f32-only overflow does not throw unless the double result is also nonfinite. No runtime dependencies outside the Perl core are needed.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright Kevin J. Rice. Licensed under MIT OR Apache-2.0, at your option.

=cut
