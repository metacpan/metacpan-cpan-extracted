package Math::RiceMath::Expmath::Lll;
use 5.020;
use strict;
use warnings;
use Exporter qw(import);
use POSIX    qw(floor isfinite);
use Math::BigInt only => 'Calc';
use Math::RiceMath::Expmath::Error;
our @EXPORT_OK = qw(lll_reduce hermite_normal_form smith_normal_form integer_kernel solve_integer);

sub _invalid {
    my ( $name, $reason ) = @_;
    return Math::RiceMath::Expmath::Error::InvalidInput->throw( name => $name, reason => $reason );
}

sub _no_value {
    my ($reason) = @_;
    return Math::RiceMath::Expmath::Error::NoValue->throw( reason => $reason );
}

sub _checked {
    my ($v) = @_;
    $v = Math::BigInt->new($v);
    _no_value('overflow')
        if $v < -( Math::BigInt->bone()->blsft(63) ) || $v >= Math::BigInt->bone()->blsft(63);
    return $v->bstr();
}

sub _mul_add {
    my ( $a, $b, $c ) = @_;
    my $v = Math::BigInt->new($a)->bmul($b);
    _checked($v);
    return _checked( $v->badd($c) );
}

sub _quot {
    my ( $v, $p, $floor ) = @_;
    _no_value('overflow') if !$p;
    my $q = Math::BigInt->new($v)->bdiv($p);
    $q->binc() if !$floor && ( ( $v < 0 ) != ( $p < 0 ) ) && Math::BigInt->new($v)->bmod($p) != 0;
    return _checked($q);
}

sub _shape {
    my ( $a, $c, $name, $system ) = @_;
    _invalid( $name, $system ? 'must be positive' : 'must be in 1..=8' )
        if $c < 1 || ( !$system && $c > 8 );
    my $n = @{$a} / $c;
    _invalid( 'a', 'requires rows >= 1 and rows + cols <= 8' )
        if $system && ( $n < 1 || int($n) != $n || $n + $c > 8 );
    my $axis = $name eq 'dim' ? 'dim' : 'cols';
    _invalid( $name eq 'dim' ? 'basis' : 'a', "length must be $axis times 1..=8" )
        if !$system && ( $n < 1 || $n > 8 || int($n) != $n );
    _invalid( $name eq 'dim' ? 'basis' : 'a', 'entry above 2^20' )
        if grep { abs($_) > 2**20 } @{$a};
    return $n;
}

sub _axis {    ## no critic (Subroutines::ProhibitManyArgs) -- Row and column operations share checked arithmetic.
    my ( $a, $c, $i, $j, $q, $column ) = @_;
    my $n  = $column    ? @{$a} / $c                                : $c;
    my $nq = defined $q ? _checked( Math::BigInt->new($q)->bneg() ) : undef;
    for my $t ( 0 .. $n - 1 ) {
        my ( $d, $s ) = $column ? ( $t * $c + $i, $t * $c + $j ) : ( $i * $c + $t, $j * $c + $t );
        if ( defined $q ) {
            $a->[$d] = _mul_add( $nq, $a->[$s], $a->[$d] );
        }
        else { @{$a}[ $d, $s ] = @{$a}[ $s, $d ]; }
    }
    return;
}

sub _minimum {
    my ( $a, $c, $start, $col, $block ) = @_;
    my ( $rbest, $cbest, $best );
    for my $r ( $start .. @{$a} / $c - 1 ) {
        for my $j ( $col .. ( $block ? $c - 1 : $col ) ) {
            my $v = _checked( Math::BigInt->new( $a->[ $r * $c + $j ] )->babs() );
            if ( $v != 0 && ( !defined $best || $v < $best ) ) {
                ( $rbest, $cbest, $best ) = ( $r, $j, $v );
            }
        }
    }
    return ( $rbest, $cbest );
}

sub _gram {
    my ( $a, $c ) = @_;
    my ( @mu, @bb, @vs );
    for my $i ( 0 .. @{$a} / $c - 1 ) {
        my @b = map { 0.0 + $_ } @{$a}[ $i * $c .. ( $i + 1 ) * $c - 1 ];
        my @v = @b;
        for my $j ( 0 .. $i - 1 ) {
            my $dot = 0.0;
            for my $t ( 0 .. $c - 1 ) { $dot += $b[$t] * $vs[$j][$t]; }
            my $m = $dot / $bb[$j];
            $mu[$i][$j] = $m;
            for my $t ( 0 .. $c - 1 ) { $v[$t] -= $m * $vs[$j][$t]; }
        }
        my ( $bn, $own ) = ( 0.0, 0.0 );
        for my $t ( 0 .. $c - 1 ) { $bn += $v[$t] * $v[$t]; $own += $b[$t] * $b[$t]; }
        _no_value('dependent vectors') if !isfinite($bn) || $bn <= 2**-40 * $own;
        $bb[$i] = $bn;
        $vs[$i] = \@v;
    }
    return ( \@mu, \@bb );
}

sub _reduce {
    my ( $a, $c, $k, $j, $mu ) = @_;
    my $m = $mu->[$k][$j];
    _no_value('overflow') if !isfinite($m) || abs($m) >= 2**63;
    my $q = ( $m < 0 ? -1 : 1 ) * floor( abs($m) + 0.5 );
    _axis( $a, $c, $k, $j, _checked( sprintf '%.0f', $q ), 0 ) if $q != 0;
    return _gram( $a, $c );
}

sub lll_reduce {
    my ( $basis, $dim ) = @_;
    my $n = _shape( $basis, $dim, 'dim', 0 );
    my ( $mu, $bb )   = _gram( $basis, $dim );
    my ( $k, $swaps ) = ( 1, 0 );
    while ( $k < $n ) {
        ( $mu, $bb ) = _reduce( $basis, $dim, $k, $k - 1, $mu );
        my $m = $mu->[$k][ $k - 1 ];
        if ( $bb->[$k] < ( 0.75 - $m * $m ) * $bb->[ $k - 1 ] ) {
            _axis( $basis, $dim, $k, $k - 1, undef, 0 );
            $swaps++;
            ( $mu, $bb ) = _gram( $basis, $dim );
            $k-- if $k > 1;
        }
        else {
            for my $j ( reverse 0 .. $k - 2 ) {
                ( $mu, $bb ) = _reduce( $basis, $dim, $k, $j, $mu );
            }
            $k++;
        }
    }
    return $swaps;
}

sub hermite_normal_form {
    my ( $a,    $cols ) = @_;
    my ( $rows, $row )  = ( _shape( $a, $cols, 'cols', 0 ), 0 );
    for my $col ( 0 .. $cols - 1 ) {
        last if $row >= $rows;
        while ( defined( my $p = ( _minimum( $a, $cols, $row, $col, 0 ) )[0] ) ) {
            _axis( $a, $cols, $row, $p, undef, 0 );
            my $pv    = $a->[ $row * $cols + $col ];
            my $clean = 1;
            for my $r ( $row + 1 .. $rows - 1 ) {
                _axis( $a, $cols, $r, $row, _quot( $a->[ $r * $cols + $col ], $pv, 0 ), 0 );
                $clean = 0 if $a->[ $r * $cols + $col ] != 0;
            }
            next if !$clean;
            if ( $pv < 0 ) {
                for my $j ( $row * $cols .. ( $row + 1 ) * $cols - 1 ) {
                    $a->[$j] = _checked( Math::BigInt->new( $a->[$j] )->bneg() );
                }
            }
            for my $r ( 0 .. $row - 1 ) {
                _axis( $a, $cols, $r, $row, _quot( $a->[ $r * $cols + $col ], abs($pv), 1 ), 0 );
            }
            $row++;
            last;
        }
    }
    return $row;
}

sub _cross {
    my ( $a, $c, $t ) = @_;
    my ( $pv, $clean ) = ( $a->[ $t * $c + $t ], 1 );
    for my $column ( 0, 1 ) {
        for my $r ( $t + 1 .. ( $column ? $c : @{$a} / $c ) - 1 ) {
            my $ix = $column ? $t * $c + $r : $r * $c + $t;
            _axis( $a, $c, $r, $t, _quot( $a->[$ix], $pv, 0 ), $column );
            $clean = 0 if $a->[$ix] != 0;
        }
    }
    return $clean;
}

sub _bad_row {
    my ( $a, $c, $t ) = @_;
    for my $r ( $t + 1 .. @{$a} / $c - 1 ) {
        for my $j ( $t + 1 .. $c - 1 ) {
            return $r
                if Math::BigInt->new( $a->[ $r * $c + $j ] )->bmod( $a->[ $t * $c + $t ] ) != 0;
        }
    }
    return;
}

sub smith_normal_form {
    my ( $a, $cols, $diag ) = @_;
    my $n = _shape( $a, $cols, 'cols', 0 );
    $n = $cols if $n > $cols;
    _invalid( 'diag', 'length must be at least min(rows, cols)' ) if @{$diag} < $n;
    my $rank = 0;
    for my $t ( 0 .. $n - 1 ) {
        while (1) {
            my ( $r, $c ) = _minimum( $a, $cols, $t, $t, 1 );
            last if !defined $r;
            _axis( $a, $cols, $t, $r, undef, 0 );
            _axis( $a, $cols, $t, $c, undef, 1 );
            next if !_cross( $a, $cols, $t );
            my $bad = _bad_row( $a, $cols, $t );
            if ( !defined $bad ) { $rank++; last; }
            _axis( $a, $cols, $t, $bad, -1, 0 );
        }
    }
    for my $t ( 0 .. $n - 1 ) {
        $diag->[$t] = _checked( Math::BigInt->new( $a->[ $t * $cols + $t ] )->babs() );
    }
    return $rank;
}

sub _system_form {
    my ( $a, $c, $rows ) = @_;
    my $w = $rows + $c;
    my @m = (0) x ( $c * $w );
    for my $i ( 0 .. $c - 1 ) {
        for my $r ( 0 .. $rows - 1 ) { $m[ $i * $w + $r ] = $a->[ $r * $c + $i ]; }
        $m[ $i * $w + $rows + $i ] = 1;
    }
    hermite_normal_form( \@m, $w );
    my $rank = 0;
    for my $i ( 0 .. $c - 1 ) {
        $rank++ if grep { $_ != 0 } @m[ $i * $w .. $i * $w + $rows - 1 ];
    }
    return ( \@m, $rank, $w );
}

sub integer_kernel {
    my ( $a, $cols, $kernel ) = @_;
    my $rows = _shape( $a, $cols, 'cols', 1 );
    _invalid( 'kernel', 'length must be at least cols squared' ) if @{$kernel} < $cols * $cols;
    my ( $m, $rank, $w ) = _system_form( $a, $cols, $rows );
    @{$kernel} = (0) x @{$kernel};
    for my $r ( $rank .. $cols - 1 ) {
        @{$kernel}[ ( $r - $rank ) * $cols .. ( $r - $rank + 1 ) * $cols - 1 ]
            = @{$m}[ $r * $w + $rows .. ( $r + 1 ) * $w - 1 ];
    }
    return $cols - $rank;
}

sub solve_integer {
    my ( $a, $cols, $b, $x ) = @_;
    my $rows = _shape( $a, $cols, 'cols', 1 );
    _invalid( 'b', 'wrong length or entry above 2^20' )
        if @{$b} != $rows || grep { abs($_) > 2**20 } @{$b};
    _invalid( 'x', 'length must be at least cols' ) if @{$x} < $cols;
    my ( $m, $rank, $w ) = _system_form( $a, $cols, $rows );
    my @z;
    for my $i ( 0 .. $rank - 1 ) {
        my ($j)      = grep { $m->[ $i * $w + $_ ] != 0 } 0 .. $w - 1;
        my $pivot    = $m->[ $i * $w + $j ];
        my $residual = $b->[$j];
        for my $l ( 0 .. $i - 1 ) {
            $residual = _checked(
                Math::BigInt->new($residual)->bsub( _mul_add( $z[$l], $m->[ $l * $w + $j ], 0 ) ) );
        }
        _no_value('no integer solution') if Math::BigInt->new($residual)->bmod($pivot) != 0;
        $z[$i] = _quot( $residual, $pivot, 0 );
    }
    for my $j ( 0 .. $w - 1 ) {
        my $v = 0;
        for my $i ( 0 .. $rank - 1 ) { $v = _mul_add( $z[$i], $m->[ $i * $w + $j ], $v ); }
        if ( $j < $rows ) { _no_value('no integer solution') if $v != $b->[$j]; }
        else              { $x->[ $j - $rows ] = $v; }
    }
    for my $j ( $cols .. $#{$x} ) { $x->[$j] = 0; }
    return;
}
1;

=head1 NAME

Math::RiceMath::Expmath::Lll - Small integer lattices and normal forms

=head1 SYNOPSIS

    use Math::RiceMath::Expmath::Lll qw(lll_reduce);
    my @basis = ( 1, 0, 0, 1 );
    print lll_reduce( \@basis, 2 ), "\n";

=head1 DESCRIPTION

Reduces small integer lattices and calculates matrix normal forms, integer kernels and integer solutions. See L<Math::RiceMath::Expmath> for the function calls, input bounds and errors.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0, at your option.

=cut
