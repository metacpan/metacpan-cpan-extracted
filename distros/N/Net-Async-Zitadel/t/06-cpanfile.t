#!/usr/bin/env perl
use strict;
use warnings;

use Test::More;
use FindBin;
use Path::Tiny;

my $cpanfile = path($FindBin::Bin)->parent->child('cpanfile');
plan skip_all => 'no cpanfile next to t/' unless $cpanfile->exists;
my $text = $cpanfile->slurp_utf8;

# Future, a runtime dependency, needs perl 5.20; an older perl has to decline
# the install instead of failing on the dependencies.
my ($perl) = $text =~ /^\s*requires\s+'perl',\s*'([^']+)'/m;
ok defined $perl, 'cpanfile declares the minimum perl';
cmp_ok $perl // 0, '>=', 5.020,
    'minimum perl is at least 5.020, which Future needs';

# t/10-integration.t runs subtests without a plan of their own; the implicit
# done_testing() there arrived in Test::More 0.96. perl 5.10.1 ships 0.92
# without subtest(), perl 5.12 ships 0.94 where such a subtest fails.
my ($test_more) = $text =~ /^\s*requires\s+'Test::More',\s*'([^']+)'/m;
cmp_ok $test_more // 0, '>=', 0.96,
    'cpanfile asks for Test::More 0.96, the first with subtests without a plan';

# verify_token_f passes verify_iss and verify_aud as strings: Crypt::JWT before
# 0.029 takes only a Regexp or a code reference there and rejects every token.
# 0.029 cannot verify a PS256, PS384 or PS512 token with an RSA key of a JWKS.
my ($crypt_jwt) = $text =~ /^\s*requires\s+'Crypt::JWT',\s*'([^']+)'/m;
cmp_ok $crypt_jwt // 0, '>=', 0.030,
    'cpanfile asks for Crypt::JWT 0.030, the first this code verifies tokens with';

done_testing;
