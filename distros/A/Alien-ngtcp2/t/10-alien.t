use strict;
use warnings;

use Test2::V0;
use Test::Alien;
use Alien::ngtcp2;
use File::Spec ();

alien_ok 'Alien::ngtcp2';

like(
    Alien::ngtcp2->version,
    qr/^\d+\.\d+(?:\.\d+)?/,
    'ngtcp2 version is available',
);

ok(
    length(Alien::ngtcp2->libs),
    'linker flags are available',
);

is(Alien::ngtcp2->install_type, 'share', 'the pinned native pair is bundled');
is(Alien::ngtcp2->version, '1.25.0', 'bundled ngtcp2 version is correct');

my $prefix = Alien::ngtcp2->dist_dir;
for my $relative (
    ['lib', 'pkgconfig', 'libngtcp2.pc'],
    ['lib', 'pkgconfig', 'libngtcp2_crypto_picotls.pc'],
    ['include', 'ngtcp2', 'ngtcp2.h'],
    ['include', 'ngtcp2', 'ngtcp2_crypto.h'],
    ['include', 'ngtcp2', 'ngtcp2_crypto_picotls.h'],
    ['include', 'picotls.h'],
    ['include', 'picotls', 'openssl.h'],
) {
    ok(-f File::Spec->catfile($prefix, @$relative),
        'bundled file exists: ' . join('/', @$relative));
}

for my $name (qw(picotls-core picotls-openssl)) {
    ok(
        -f File::Spec->catfile($prefix, 'lib', "lib${name}.a")
            || -f File::Spec->catfile($prefix, 'lib', "$name.lib"),
        "$name static library is installed under lib",
    );
}

my $crypto = Alien::ngtcp2->alt('libngtcp2_crypto_picotls');
is($crypto->version, '1.25.0', 'crypto helper version is correct');
ok(length($crypto->libs), 'crypto helper linker metadata is present');
like(Alien::ngtcp2->cflags, qr/(?:-D|\/D)NGTCP2_STATICLIB\b/,
    'static library define is available');

done_testing;
