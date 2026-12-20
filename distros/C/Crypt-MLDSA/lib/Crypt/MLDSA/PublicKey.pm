package Crypt::MLDSA::PublicKey 0.001;

use v5.24;
use warnings;
use Crypt::MLDSA ();
use parent -norequire, 'Crypt::MLDSA::_Key';

1;

__END__

=head1 NAME

Crypt::MLDSA::PublicKey - ML-DSA verification keys

=head1 SYNOPSIS

    use Crypt::MLDSA;

    my $pk = Crypt::MLDSA::PublicKey->from_raw('ML-DSA-65', $raw);

    die "Invalid signature\n"
        unless $pk->verify($sig, 'payload', 'example.org/v1');

=head1 CONSTRUCTOR

=head2 from_raw($set, $bytes)

Returns the key for a raw FIPS 204 public key. C<$set> is C<ML-DSA-44>,
C<ML-DSA-65> or C<ML-DSA-87>. Dies unless C<$bytes> has the exact length
for C<$set>.

L<Crypt::MLDSA::PrivateKey/public_key> returns the public key of a
private key.

=head1 METHODS

=head2 verify($signature, $message [, $context])

Returns true if the signature is valid for the message and context,
false otherwise. C<$context> defaults to C<''>.

=head2 parameter_set

Returns the parameter set name, such as C<ML-DSA-65>.

=head2 export_raw

Returns the raw FIPS 204 public key.

=cut
