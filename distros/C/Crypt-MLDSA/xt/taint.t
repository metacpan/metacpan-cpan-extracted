#!perl -T
use v5.24;
use warnings;
use Test::More;
use Scalar::Util 'tainted';
use Crypt::MLDSA;

open my $fh, '<:raw', __FILE__ or die $!;
read($fh, my $bytes, 32) == 32 or die $!;
ok tainted($bytes), 'tainted input';

no warnings 'redefine';
local *Crypt::SysRandom::random_bytes = sub { $bytes };
my $key = Crypt::MLDSA::PrivateKey->generate('ML-DSA-44');
is $key->export_seed, $bytes, 'generation with tainted bytes';
ok $key->public_key->verify($key->sign('test'), 'test'), 'signing with tainted bytes';
done_testing;
