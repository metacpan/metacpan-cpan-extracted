package Crypt::MLDSA;

use v5.24;
use warnings;
use experimental 'signatures';
use Crypt::SysRandom 0.009 ();
use XSLoader;

our $VERSION = '0.001';
XSLoader::load(__PACKAGE__, $VERSION);

require Crypt::MLDSA::PrivateKey;
require Crypt::MLDSA::PublicKey;

sub backend_info ($class) {
    my @options = qw(MLD_CONFIG_REDUCE_RAM);
    push @options, qw(
        MLD_CONFIG_USE_NATIVE_BACKEND_ARITH
        MLD_CONFIG_USE_NATIVE_BACKEND_FIPS202
        MLD_CONFIG_CUSTOM_CAPABILITY_FUNC
    ) if defined &_implementation;
    return {
        module_version => $VERSION,
        backend        => 'mldsa-native',
        release        => 'v2.1.0',
        commit         => 'c9999d77599a9f0f0281ad745ad59a83f177b22c',
        parameter_sets => [qw(ML-DSA-44 ML-DSA-65 ML-DSA-87)],
        implementation => defined &_implementation ? _implementation() : 'portable C',
        build_options  => \@options,
        rng            => 'Crypt::SysRandom',
    };
}

package Crypt::MLDSA::_Key;

sub CLONE_SKIP ($class) { 1 }
sub STORABLE_freeze (@) { die "Cannot serialize ML-DSA keys with Storable\n" }
sub STORABLE_thaw   (@) { die "Cannot deserialize ML-DSA keys with Storable\n" }

1;

__END__

=head1 NAME

Crypt::MLDSA - Detached signatures with pure ML-DSA

=head1 SYNOPSIS

    use Crypt::MLDSA;

    my $sk = Crypt::MLDSA::PrivateKey->generate('ML-DSA-65');
    my $pk = $sk->public_key;

    my $message = 'payload';
    my $context = 'example.org/v1';
    my $sig = $sk->sign($message, $context);

    die "Invalid signature\n" unless $pk->verify($sig, $message, $context);

    # Store and restore keys
    my $seed = $sk->export_seed;    # 32 secret bytes
    my $raw  = $pk->export_raw;     # 1952 bytes

    $sk = Crypt::MLDSA::PrivateKey->from_seed('ML-DSA-65', $seed);
    $pk = Crypt::MLDSA::PublicKey->from_raw('ML-DSA-65', $raw);

=head1 DESCRIPTION

C<Crypt::MLDSA> signs and verifies messages with ML-DSA, the post-quantum
signature algorithm of L<FIPS 204|https://doi.org/10.6028/NIST.FIPS.204>,
using the bundled mldsa-native library. It implements pure ML-DSA with
randomized signing.

Sign with a L<private key|Crypt::MLDSA::PrivateKey> and verify with its
L<public key|Crypt::MLDSA::PublicKey>. Signatures are detached: they do
not contain the message.

=head2 Signing and verification

Messages, signatures and contexts are byte strings. Encode text before
signing it. C<undef>, references, globs and characters above 255 raise
an exception.

The context is at most 255 bytes and binds a signature to its purpose.
Verification needs the same context as signing. It defaults to C<''>.

C<verify> returns false for an invalid signature, including one of the
wrong length. Every other error raises an exception.

=head2 Keys

Constructors return C<Crypt::MLDSA::PrivateKey> or
C<Crypt::MLDSA::PublicKey> objects even when called on a subclass.

Keys survive a native C<fork>. Perl threads and the emulated C<fork> on
Windows do not inherit them. L<Storable> cannot serialize them.

=head2 Sizes in bytes

    Parameter set    Public key    Signature    Private seed
    ML-DSA-44              1312         2420              32
    ML-DSA-65              1952         3309              32
    ML-DSA-87              2592         4627              32

=head2 Crypt::MLDSA->backend_info

Returns a hash reference describing the build: module version,
mldsa-native release and commit, parameter sets, build options and
randomness provider. C<implementation> is C<portable C>, C<AVX2>,
C<NEON>, or C<NEON+SHA3>.

=head1 AUTHOR

Stig Palmquist

=head1 LICENSE

The bindings are licensed under the same terms as Perl itself.

L<mldsa-native|https://github.com/pq-code-package/mldsa-native> is available
under Apache-2.0, ISC or MIT. Its documentation is licensed under
L<CC BY 4.0|https://creativecommons.org/licenses/by/4.0/>.

Test vectors come from the National Institute of Standards and Technology
(F<t/vectors/nist/LICENSE>) and Wycheproof (Apache-2.0).

=cut
