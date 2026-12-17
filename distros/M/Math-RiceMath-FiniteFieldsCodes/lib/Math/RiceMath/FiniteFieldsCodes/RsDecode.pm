package Math::RiceMath::FiniteFieldsCodes::RsDecode;
use strict;
use warnings;
use Exporter                                       qw(import);
use Math::RiceMath::FiniteFieldsCodes::ReedSolomon ();
our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(rs_decode rs_decode_erasures);
my ( $mul, $power, $poly, $eval, $check, $room, $invalid, $write, $syndromes )
    = map { Math::RiceMath::FiniteFieldsCodes::ReedSolomon->can($_) }
    qw(product power multiply evaluate check_code room invalid write_out rs_syndromes);
sub _fail { return Math::RiceMath::FiniteFieldsCodes::Error::DecodingFailure->throw }

sub _locator {
    my ( $p, $s, $loc, $erased ) = @_;
    my @previous = @{$loc};
    my ( $length, $shift, $prior ) = ( $erased, 1, 1 );
    for my $i ( $erased .. $#{$s} ) {
        my $d = $s->[$i];
        for my $j ( 1 .. $length ) {
            $d = ( $d + $mul->( $p, $loc->[$j] // 0, $s->[ $i - $j ] // 0 ) ) % $p;
        }
        if ( !$d ) { $shift++; next }
        my @old   = map { $_ // 0 } @{$loc};
        my $scale = $mul->( $p, $d, $power->( $p, $prior, $p - 2 ) );
        for my $j ( 0 .. $#previous ) {
            my $at = $j + $shift;
            $loc->[$at]
                = ( ( $loc->[$at] // 0 ) - $mul->( $p, $scale, $previous[$j] ) + $p ) % $p;
        }
        if ( 2 * $length <= $i + $erased ) {
            ( $length, $prior, $shift ) = ( $i + 1 + $erased - $length, $d, 1 );
            @previous = @old;
        }
        else { $shift++ }
    }
    pop @{$loc} while @{$loc} && !$loc->[-1];
    _fail() if 2 * $length > @{$s} + $erased || $#{$loc} != $length;
    return [ map { $_ // 0 } @{$loc} ];
}

sub rs_decode { my @v = @_; splice @v, -1, 0, []; return rs_decode_erasures(@v) }

sub _correct {
    my ( $code, $word, $erasures, $s, $loc ) = @_;
    my ( $p, $n, $a ) = @{$code};
    my $omega = $poly->( $p, $s, $loc );
    splice @{$omega}, scalar @{$s};
    my @derivative = map { $mul->( $p, $_, $loc->[$_] ) } 1 .. $#{$loc};
    my ( $root, $roots, $changed, $errors ) = ( 1, 0, 0, 0 );
    my @w      = @{$word};
    my %erased = map { $_ => 1 } @{$erasures};
    my $inv    = $power->( $p, $a, $p - 2 );

    for my $i ( 0 .. $n - 1 ) {
        if ( !$eval->( $p, $loc, $root ) ) {
            $roots++;
            my $den = $eval->( $p, \@derivative, $root );
            _fail() if !$den;
            my $num = ( $p - $eval->( $p, $omega, $root ) ) % $p;
            my $v   = $mul->( $p, $num, $power->( $p, $den, $p - 2 ) );
            $w[$i] = ( $w[$i] - $v + $p ) % $p;
            if ($v) { $changed++; $errors++ if !$erased{$i} }
        }
        $root = $mul->( $p, $root, $inv );
    }
    _fail() if $roots != $#{$loc} || 2 * $errors + @{$erasures} > @{$s};
    return ( \@w, $changed );
}

sub rs_decode_erasures {    ## no critic (Subroutines::ProhibitManyArgs) -- preserve the public Rust signature
    my ( $f, $n, $k, $a, $word, $erasures, $out ) = @_;
    my $p = $check->( $f, $n, $k, $a );
    my @s = (0) x ( $n - $k );
    $syndromes->( $f, $n, $k, $a, $word, \@s );
    $room->( $out, $n );
    my %seen;
    $invalid->('erasures')
        if @{$erasures} > $n - $k || grep { $_ < 0 || $_ >= $n || $seen{$_}++ } @{$erasures};
    my $gamma = [1];

    for ( @{$erasures} ) {
        $gamma = $poly->( $p, $gamma, [ 1, ( $p - $power->( $p, $a, $_ ) ) % $p ] );
    }
    my $loc = _locator( $p, \@s, $gamma, scalar @{$erasures} );
    my ( $w, $changed ) = _correct( [ $p, $n, $a ], $word, $erasures, \@s, $loc );
    $write->( $w, $out );
    $syndromes->( $f, $n, $k, $a, $w, \@s );
    _fail() if grep {$_} @s;
    return $changed;
}
1;

=head1 NAME

Math::RiceMath::FiniteFieldsCodes::RsDecode - Reed-Solomon error and erasure decoding

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes::RsDecode qw(rs_decode rs_decode_erasures);

See L<Math::RiceMath::FiniteFieldsCodes> for the call forms, limits and examples.

=head1 DESCRIPTION

Reed-Solomon error and erasure decoding.
This module is part of L<Math::RiceMath::FiniteFieldsCodes>.
It is pure Perl and needs no module outside the Perl core.

C<rs_decode(field,n,k,alpha,word,out)> corrects up to floor((n-k)/2) errors.
C<rs_decode_erasures(field,n,k,alpha,word,erasures,out)> allows distinct erasures, 2e+f<=n-k.
Returns changed count; writes n symbols, clears tails. ReedSolomon validation, then erasures.
Throws C<InvalidInput>, C<BufferTooSmall>, C<DecodingFailure>; BM/Chien/Forney over GF(p).

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

MIT OR Apache-2.0

Copyright (c) Kevin J. Rice.

=cut
