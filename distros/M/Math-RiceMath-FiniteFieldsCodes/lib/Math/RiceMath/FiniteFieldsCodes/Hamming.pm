package Math::RiceMath::FiniteFieldsCodes::Hamming;
use strict;
use warnings;
use Exporter                                 qw(import);
use Math::RiceMath::FiniteFieldsCodes::Error ();
use Math::RiceMath::FiniteFieldsCodes::Types ();
our $VERSION = 'v0.1.1';
our @EXPORT_OK
    = qw(hamming_encode hamming_syndrome hamming_decode extended_hamming_encode extended_hamming_decode);
my $ERROR = "Math::RiceMath::FiniteFieldsCodes::Error::";

sub _invalid {
    my ($n) = @_;
    return ( $ERROR . "InvalidInput" )->throw( name => $n, reason => "out of range" );
}
sub _n { my ($r) = @_; _invalid("r") if $r < 2 || $r > 6; return ( 1 << $r ) - 1 }

sub _syndrome {
    my ( $n, $w ) = @_;
    my $s = 0;
    for ( 1 .. $n ) { $s ^= $_ if ( $w >> ( $_ - 1 ) ) & 1 }
    return $s;
}

sub _parity {
    my ($w) = @_;
    my $q = 0;
    for ( 0 .. 63 ) { $q ^= ( $w >> $_ ) & 1 }
    return $q;
}

sub _decoded {
    my ( $n, $w, $errors ) = @_;
    my ( $message, $j ) = ( 0, 0 );
    for my $i ( 1 .. $n ) {
        next if !( $i & ( $i - 1 ) );
        $message |= ( ( $w >> ( $i - 1 ) ) & 1 ) << $j++;
    }
    return Math::RiceMath::FiniteFieldsCodes::BinaryDecoded->new(
        codeword => $w,
        message  => $message,
        errors   => $errors
    );
}

sub hamming_encode {
    my ( $r, $message ) = @_;
    my $n = _n($r);
    _invalid("message") if $message < 0 || $message >= 1 << ( $n - $r );
    my ( $w, $j ) = ( 0, 0 );
    for my $i ( 1 .. $n ) {
        next if !( $i & ( $i - 1 ) );
        $w |= ( ( $message >> $j++ ) & 1 ) << ( $i - 1 );
    }
    my $s = _syndrome( $n, $w );
    for ( 0 .. $r - 1 ) { $w |= 1 << ( ( 1 << $_ ) - 1 ) if ( $s >> $_ ) & 1 }
    return $w;
}

sub hamming_syndrome {
    my ( $r, $word ) = @_;
    my $n = _n($r);
    _invalid("word") if $word < 0 || $word >= 1 << $n;
    return _syndrome( $n, $word );
}

sub hamming_decode {
    my ( $r, $word ) = @_;
    my $s = hamming_syndrome( $r, $word );
    return _decoded( _n($r), $s ? $word ^ ( 1 << ( $s - 1 ) ) : $word, $s ? 1 : 0 );
}

sub extended_hamming_encode {
    my ( $r, $message ) = @_;
    my $w = hamming_encode( $r, $message );
    return $w | ( _parity($w) << _n($r) );
}

sub extended_hamming_decode {
    my ( $r, $word ) = @_;
    my $n = _n($r);
    _invalid("word") if $word < 0 || ( $n < 63 && $word >= 1 << ( $n + 1 ) );
    my ( $s, $q ) = ( _syndrome( $n, $word ), _parity($word) );
    ( $ERROR . "DecodingFailure" )->throw if !$q && $s;
    $word ^= 1 << ( $s ? $s - 1 : $n )    if $q;
    return _decoded( $n, $word, $q );
}
1;
__END__

=head1 NAME

Math::RiceMath::FiniteFieldsCodes::Hamming - Binary Hamming codes

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes::Hamming qw(hamming_encode hamming_syndrome hamming_decode extended_hamming_encode extended_hamming_decode);

See L<Math::RiceMath::FiniteFieldsCodes> for the call forms, limits and examples.

=head1 DESCRIPTION

Binary Hamming codes.
This module is part of L<Math::RiceMath::FiniteFieldsCodes>.
It is pure Perl and needs no module outside the Perl core.

=head1 FUNCTIONS

C<hamming_encode(r,message)> returns a word; C<hamming_syndrome(r,word)>
returns the XOR of its occupied positions; C<hamming_decode(r,word)> corrects
one bit and returns C<BinaryDecoded> with codeword, message and errors readers.
C<extended_hamming_encode(r,message)> adds even parity at the highest bit;
C<extended_hamming_decode(r,word)> corrects one bit and detects two.
Parity positions are powers of two; message positions ascend. r=2..6,
n=2^r-1, messages fit n-r bits. Plain words fit n bits; extended words n+1.
Errors: C<InvalidInput> (r, message, word), C<DecodingFailure> (two errors).


=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

MIT OR Apache-2.0

Copyright (c) Kevin J. Rice.

=cut
