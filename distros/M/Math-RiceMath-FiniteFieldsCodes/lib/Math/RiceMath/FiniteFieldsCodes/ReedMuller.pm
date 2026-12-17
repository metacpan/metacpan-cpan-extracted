package Math::RiceMath::FiniteFieldsCodes::ReedMuller;
use strict;
use warnings;
use Exporter   qw(import);
use List::Util qw(reduce sum);
use Math::RiceMath::FiniteFieldsCodes::Types;
use Math::RiceMath::FiniteFieldsCodes::Poly ();
my $write   = Math::RiceMath::FiniteFieldsCodes::Poly->can('_write');
my $ERROR   = 'Math::RiceMath::FiniteFieldsCodes::Error::';
my $INVALID = $ERROR . 'InvalidInput';
my $DECODED = 'Math::RiceMath::FiniteFieldsCodes::BinaryDecoded';
our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(rm_dimension rm_generator rm_encode rm_decode rm1_decode_ml rm1_decode_soft);

sub _bad    { my ($n) = @_; return $INVALID->throw( name => $n, reason => 'out of range' ) }
sub _weight { my ($w) = @_; return unpack '%32b*', pack 'Q', $w }

sub _masks {
    my ( $r, $m ) = @_;
    _bad('m') if $m < 1 || $m > 6;
    _bad('r') if $r < 0 || $r > $m;
    return map { oct '0b' . reverse sprintf "%0${m}b", $_ }
        sort { _weight($a) <=> _weight($b) || $b <=> $a }
        grep { _weight($_) <= $r } 0 .. ( 1 << $m ) - 1;
}

sub _row {
    my ( $mask, $m ) = @_;
    return reduce { $a | ( 1 << $b ) } 0, grep { ( $_ & $mask ) == $mask } 0 .. ( 1 << $m ) - 1;
}
sub rm_dimension { my @args = @_; return scalar _masks(@args) }

sub rm_generator {
    my ( $r, $m, $rows ) = @_;
    return $write->( [ map { _row( $_, $m ) } _masks( $r, $m ) ], $rows, 'rows' );
}

sub rm_encode {
    my ( $r, $m, $message ) = @_;
    my @v = _masks( $r, $m );
    $message = 0 + $message;
    _bad('message') if $message < 0 || ( @v < 64 && $message >> @v );
    my $w = 0;
    for ( 0 .. $#v ) { $w ^= _row( $v[$_], $m ) if ( $message >> $_ ) & 1 }
    return $w;
}

sub _decoded {
    my ( $c, $msg, $w ) = @_;
    return $DECODED->new( codeword => $c, message => $msg, errors => _weight( $c ^ $w ) );
}

sub _vote {
    my ( $mask, $m, $w ) = @_;
    my @subsets = grep { ( $_ & $mask ) == $_ } 0 .. ( 1 << $m ) - 1;
    my $ones    = 0;
    for my $base ( grep { !( $_ & $mask ) } 0 .. ( 1 << $m ) - 1 ) {
        $ones += ( sum map { ( $w >> ( $base | $_ ) ) & 1 } @subsets ) % 2;
    }
    my $total = 1 << ( $m - _weight($mask) );
    ( $ERROR . 'DecodingFailure' )->throw if $ones * 2 == $total;
    return $ones * 2 > $total;
}

sub rm_decode {
    my ( $r, $m, $word ) = @_;
    my @v = _masks( $r, $m );
    $word = 0 + $word;
    _bad('word') if $word < 0 || ( $m < 6 && $word >> ( 1 << $m ) );
    my ( $w, $message ) = ( $word, 0 );
    for my $s ( reverse 0 .. $r ) {
        my @chosen = grep { _weight( $v[$_] ) == $s && _vote( $v[$_], $m, $w ) } 0 .. $#v;
        $message |= 1 << $_ for @chosen;
        $w ^= _row( $v[$_], $m ) for @chosen;
    }
    return _decoded( rm_encode( $r, $m, $message ), $message, $word );
}

sub _transform {
    my ( $m, $word, $s ) = @_;
    for my $h ( map { 1 << $_ } 0 .. $m - 1 ) {
        for my $i ( grep { !( $_ & $h ) } 0 .. ( 1 << $m ) - 1 ) {
            my ( $x, $y ) = @{$s}[ $i, $i + $h ];
            @{$s}[ $i, $i + $h ] = ( $x + $y, $x - $y );
        }
    }
    my @ranked
        = map { [ rm_encode( 1, $m, $_ ), $_, ( $_ & 1 ? -$s->[ $_ >> 1 ] : $s->[ $_ >> 1 ] ) ] }
        0 .. ( 2 << $m ) - 1;
    my ($best) = sort { $b->[2] <=> $a->[2] || $a->[0] <=> $b->[0] } @ranked;
    return _decoded( $best->[0], $best->[1], $word );
}

sub rm1_decode_ml {
    my ( $m, $word ) = @_;
    _masks( 1, $m );
    $word = 0 + $word;
    _bad('word') if $word < 0 || ( $m < 6 && $word >> ( 1 << $m ) );
    my @s = map { ( ( $word >> $_ ) & 1 ) ? -1 : 1 } 0 .. ( 1 << $m ) - 1;
    return _transform( $m, $word, \@s );
}

sub rm1_decode_soft {
    my ( $m, $soft ) = @_;
    _masks( 1, $m );
    _bad('soft') if @{$soft} != ( 1 << $m ) || grep { abs($_) > 1 << 20 } @{$soft};
    my $w = 0;
    for ( 0 .. $#{$soft} ) { $w |= 1 << $_ if $soft->[$_] < 0 }
    return _transform( $m, $w, [ @{$soft} ] );
}
1;

=head1 NAME

Math::RiceMath::FiniteFieldsCodes::ReedMuller - Binary Reed-Muller codes

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes::ReedMuller qw(rm_dimension rm_generator rm_encode rm_decode rm1_decode_ml rm1_decode_soft);

See L<Math::RiceMath::FiniteFieldsCodes> for the call forms, limits and examples.

=head1 DESCRIPTION

Binary Reed-Muller codes.
This module is part of L<Math::RiceMath::FiniteFieldsCodes>.
It is pure Perl and needs no module outside the Perl core.

C<rm_dimension(r,m)> returns k; C<rm_generator(r,m,rows)> writes k rows, then zeros the tail.
C<rm_encode(r,m,message)> encodes; C<rm_decode(r,m,word)> uses majority votes (ties fail).
C<rm1_decode_ml(m,word)> and C<rm1_decode_soft(m,soft)> use Hadamard ML; ties choose least codeword.
m=1..6,r=0..m; inputs fit code size; |soft|<=2^20, positive favors 0. Returns BinaryDecoded
(codeword,message,errors). Throws C<InvalidInput>, C<BufferTooSmall>, C<DecodingFailure>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

MIT OR Apache-2.0

Copyright (c) Kevin J. Rice.

=cut
