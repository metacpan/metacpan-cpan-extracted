package Crypt::MLDSA::PrivateKey 0.001;

use v5.24;
use warnings;
use Crypt::MLDSA ();
use parent -norequire, 'Crypt::MLDSA::_Key';

1;

__END__

=head1 NAME

Crypt::MLDSA::PrivateKey - ML-DSA signing keys

=head1 SYNOPSIS

    use Crypt::MLDSA;

    my $sk  = Crypt::MLDSA::PrivateKey->generate('ML-DSA-65');
    my $sig = $sk->sign('payload', 'example.org/v1');

    my $seed = $sk->export_seed;
    my $same = Crypt::MLDSA::PrivateKey->from_seed('ML-DSA-65', $seed);

=head1 CONSTRUCTORS

C<$set> is C<ML-DSA-44>, C<ML-DSA-65> or C<ML-DSA-87>.

=head2 generate($set)

Returns a new key. Its seed comes from L<Crypt::SysRandom>.

=head2 from_seed($set, $seed)

Returns the key for a 32-byte seed. The same seed gives an unrelated key
in each parameter set. Never use a password as a seed.

=head1 METHODS

=head2 public_key

Returns the corresponding L<Crypt::MLDSA::PublicKey>.

=head2 sign($message [, $context])

Returns a detached signature. C<$context> defaults to C<''>. Signing
draws fresh randomness from L<Crypt::SysRandom>.

=head2 parameter_set

Returns the parameter set name, such as C<ML-DSA-65>.

=head2 export_seed

Returns the 32-byte seed. The seed is the private key: keep it secret.

=cut
