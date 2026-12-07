use strict;
use warnings;

use Test2::V0;
use Test::Alien;
use version ();
use File::Spec ();
use Alien::nghttp3;

alien_ok 'Alien::nghttp3';

like(
    Alien::nghttp3->version,
    qr/^\d+\.\d+(?:\.\d+)?/,
    'nghttp3 version is available',
);

ok(
    version->parse(Alien::nghttp3->version) >= version->parse('1.18.0'),
    'nghttp3 is new enough',
);

ok(
    length(Alien::nghttp3->libs),
    'linker flags are available',
);

if (Alien::nghttp3->install_type eq 'share') {
    my $prefix = Alien::nghttp3->dist_dir;
    ok(-f File::Spec->catfile($prefix, 'lib', 'pkgconfig', 'libnghttp3.pc'),
        'bundled pkg-config metadata is in lib/pkgconfig');
    ok(-f File::Spec->catfile($prefix, 'include', 'nghttp3', 'nghttp3.h'),
        'bundled header is in include/nghttp3');
    is(Alien::nghttp3->version, '1.18.0', 'bundled version is correct');
    like(Alien::nghttp3->cflags, qr/(?:-D|\/D)NGHTTP3_STATICLIB\b/,
        'bundled static library define is available');
}

if (defined $ENV{ALIEN_NGHTTP3_EXPECT_INSTALL_TYPE}) {
    is(Alien::nghttp3->install_type, $ENV{ALIEN_NGHTTP3_EXPECT_INSTALL_TYPE},
        'requested installation path was used');
}

done_testing;
