# Crypt::MLDSA

Create and verify detached signatures in Perl with ML-DSA-44, ML-DSA-65,
or ML-DSA-87.

```perl
use Crypt::MLDSA;

my $sk = Crypt::MLDSA::PrivateKey->generate('ML-DSA-65');
my $pk = $sk->public_key;

my $sig = $sk->sign('payload', 'example.org/v1');
die "Invalid signature\n" unless $pk->verify($sig, 'payload', 'example.org/v1');
```

[API documentation](README) · [Security](SECURITY.md)
