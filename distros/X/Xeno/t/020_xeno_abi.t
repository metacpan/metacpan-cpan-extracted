use v5.40;
use Test2::V1 -ipP;
use blib;
use Xeno::ABI;
#
subtest 'parse() and canonical normalization' => sub {
    my $mac = Xeno::ABI->parse('darwin-arm64');
    isa_ok( $mac, 'Xeno::ABI' );
    is $mac->os,         'macosx',                         'darwin normalized to macosx';
    is $mac->arch,       'a64',                            'arm64 normalized to a64';
    is $mac->libc,       'apple',                          'default apple libc';
    is $mac->cxx_stdlib, 'libcxx',                         'default apple cxx_stdlib';
    is $mac->linkage,    'shared',                         'default shared linkage';
    is "$mac",           'macosx-a64-apple-libcxx-shared', 'stringifies to canonical abi_key';
    #
    my $lin = Xeno::ABI->parse('linux-x86_64-musl-libstdc++-static');
    is $lin->os,         'linux',     'linux preserved';
    is $lin->arch,       'x64',       'x86_64 normalized to x64';
    is $lin->libc,       'musl',      'musl libc';
    is $lin->cxx_stdlib, 'libstdcxx', 'libstdc++ sanitized to libstdcxx';
    is $lin->linkage,    'static',    'static linkage';
    ok $lin->is_static && !$lin->is_shared, 'static predicates';
    #
    my $rv = Xeno::ABI->parse('linux-riscv64');
    is $rv->arch, 'r64', 'riscv64 normalized to r64';
    #
    my $mingw = Xeno::ABI->parse('mingw-amd64');
    is $mingw->os,         'windows',   'mingw normalizes to windows os';
    is $mingw->arch,       'x64',       'amd64 normalizes to x64';
    is $mingw->libc,       'ucrt',      'mingw defaults to ucrt';
    is $mingw->cxx_stdlib, 'libstdcxx', 'mingw defaults to libstdcxx';
    ok $mingw->is_windows && $mingw->is_mingw && !$mingw->is_posix, 'windows/mingw predicates';
    #
    my $msvc = Xeno::ABI->parse('win64-x64');
    is $msvc->os,   'windows', 'win64 normalizes to windows';
    is $msvc->libc, 'msvc',    'windows defaults to msvc';
    ok $msvc->is_windows && !$msvc->is_mingw, 'msvc is not mingw';
    is $msvc->is_plat('mingw'), F(), 'msvc is not plat mingw';
    #
    like dies { Xeno::ABI->parse(undef) },                                            qr[non-empty],            'undef dies';
    like dies { Xeno::ABI->parse('linux') },                                          qr[Invalid ABI],          '1-part string dies';
    like dies { Xeno::ABI->parse('fakeos-x64') },                                     qr[Unsupported ABI os],   'unknown os dies';
    like dies { Xeno::ABI->parse('linux-sand') },                                     qr[Unsupported ABI arch], 'unknown arch dies';
    like dies { Xeno::ABI->new( os => 'linux', arch => 'x64', linkage => 'bogus' ) }, qr[Invalid ABI linkage],  'bad linkage dies';
};
subtest 'Kind-scoped abi_key()' => sub {
    my $abi = Xeno::ABI->parse('linux-x64-gnu-libstdcxx-shared');
    is $abi->abi_key,                'linux-x64-gnu-libstdcxx-shared', 'default library key has 5 parts';
    is $abi->abi_key('library'),     'linux-x64-gnu-libstdcxx-shared', 'explicit library key';
    is $abi->abi_key('binary'),      'linux-x64-gnu',                  'binary key omits cxx & linkage';
    is $abi->abi_key('toolchain'),   'linux-x64-gnu',                  'toolchain key omits cxx & linkage';
    is $abi->abi_key('header_only'), 'noarch',                         'header_only key is noarch';
    is $abi->abi_key('meta'),        'noarch',                         'meta key is noarch';
};
subtest 'Predicates, is_cross(), and with()' => sub {
    my $host = Xeno::ABI->parse('linux-x64-gnu-libstdcxx-shared');
    #
    my $static_same = $host->with( linkage => 'static' );
    is $static_same->is_cross($host), F(), 'linkage change alone is not cross-compiling';
    is $static_same->equals($host),   F(), 'equals() checks full abi_key';
    #
    my $arm_linux = $host->with( arch => 'a64' );
    is $arm_linux->is_cross($host), T(), 'different arch is cross-compiling';
    #
    my $musl_linux = $host->with( libc => 'musl' );
    is $musl_linux->is_cross($host), T(), 'different linux libc (musl vs gnu) is cross-compiling';
    #
    my $bsd = Xeno::ABI->parse('freebsd-x64');
    ok $bsd->is_bsd && $bsd->is_plat('bsd') && $bsd->is_plat('unix') && $bsd->is_plat('posix'), 'BSD/POSIX predicates';
    #
    my $ios = Xeno::ABI->parse('ios-a64');
    ok $ios->is_apple && $ios->is_plat('apple') && $ios->is_plat('iphoneos'), 'Apple/iOS predicates';
    ok $ios->is_arch( 'arm64', 'aarch64' ) && $ios->is_arch('a64'), 'is_arch accepts aliases and canonical names';
};
subtest 'Android, Termux, and host_abi / from_target' => sub {
    my $ndk = Xeno::ABI->from_target( plat => 'android', arch => 'arm64', sysroot => '/opt/ndk/sysroot' );
    is $ndk->os,         'android',          'android os';
    is $ndk->arch,       'a64',              'arm64 -> a64';
    is $ndk->libc,       'bionic',           'android bionic libc';
    is $ndk->cxx_stdlib, 'libcxx',           'android libcxx';
    is $ndk->sysroot,    '/opt/ndk/sysroot', 'sysroot set';
    ok !$ndk->is_termux && $ndk->is_plat('android') && !$ndk->is_plat('termux'), 'NDK target is android, not termux';
    is $ndk->xrepo_arch, 'arm64-v8a', 'android xrepo_arch maps a64 to arm64-v8a';
    #
    {
        local $ENV{TERMUX_VERSION} = '0.118.0';
        local $ENV{PREFIX}         = '/data/data/com.termux/files/usr';
        local $ENV{XENO_ABI}       = undef;
        my $termux = Xeno::ABI->new( os => 'android', arch => 'a64', is_termux => true );
        ok $termux->is_termux,                                                                     'is_termux flag active';
        ok $termux->is_plat('termux') && $termux->is_plat('android') && $termux->is_plat('posix'), 'termux predicates';
        is $termux->termux_prefix, '/data/data/com.termux/files/usr', 'termux_prefix exposed';
    }
    #
    {
        local $ENV{XENO_ABI} = 'macosx-a64-apple-libcxx-static';
        my $h = Xeno::ABI->host_abi;
        is "$h", 'macosx-a64-apple-libcxx-static', 'XENO_ABI overrides host_abi';
    }
    #
    my $perl = Xeno::ABI->perl_abi;
    isa_ok $perl, 'Xeno::ABI';
    like $perl->abi_key, qr/\A[a-z0-9]+-[a-z0-9]+-/, 'perl_abi returns valid canonical key';
};
subtest 'Ecosystem adapters' => sub {
    my $lin = Xeno::ABI->parse('linux-x64-gnu');
    is $lin->gnu_triple,        'x86_64-pc-linux-gnu', 'linux gnu_triple';
    is $lin->cmake_system_name, 'Linux',               'linux cmake_system_name';
    is $lin->cmake_arch,        'x86_64',              'linux cmake_arch';
    is $lin->xrepo_plat,        'linux',               'linux xrepo_plat';
    is $lin->xrepo_arch,        'x86_64',              'linux xrepo_arch';
    is $lin->vcpkg_triplet,     'x64-linux',           'linux vcpkg_triplet';
    #
    my $win_msvc = Xeno::ABI->parse('windows-x64-msvc-msvc-static');
    is $win_msvc->gnu_triple,    'x86_64-pc-windows-msvc', 'windows msvc triple';
    is $win_msvc->cmake_arch,    'x64',                    'windows msvc cmake_arch';
    is $win_msvc->xrepo_arch,    'x64',                    'windows msvc xrepo_arch';
    is $win_msvc->vcpkg_triplet, 'x64-windows-static',     'windows static vcpkg_triplet';
    #
    my $win_mingw = Xeno::ABI->parse('windows-a64-ucrt');
    is $win_mingw->gnu_triple, 'aarch64-w64-mingw32', 'mingw triple';
    is $win_mingw->xrepo_plat, 'mingw',               'mingw xrepo_plat';
    is $win_mingw->xrepo_arch, 'arm64',               'mingw xrepo_arch';
    #
    my $mac = Xeno::ABI->parse('macosx-a64');
    is $mac->gnu_triple,        'aarch64-apple-darwin', 'macosx a64 triple';
    is $mac->cmake_system_name, 'Darwin',               'macosx cmake_system_name';
    is $mac->cmake_arch,        'arm64',                'macosx cmake_arch';
    is $mac->vcpkg_triplet,     'arm64-osx',            'macosx vcpkg_triplet';
};
subtest 'ABI parsing & normalization' => sub {
    my $lin = Xeno::ABI->parse('linux-arm64-glibc-libstdc++-static');
    is( $lin->os,                     'linux',                          'os' );
    is( $lin->arch,                   'a64',                            'arch normalized arm64 -> a64' );
    is( $lin->libc,                   'gnu',                            'libc normalized glibc -> gnu' );
    is( $lin->cxx_stdlib,             'libstdcxx',                      'cxx_stdlib normalized' );
    is( $lin->linkage,                'static',                         'linkage' );
    is( $lin->abi_key('library'),     'linux-a64-gnu-libstdcxx-static', 'library abi_key' );
    is( $lin->abi_key('binary'),      'linux-a64-gnu',                  'binary abi_key' );
    is( $lin->abi_key('header_only'), 'noarch',                         'header_only abi_key' );
    is( $lin->gnu_triple,             'aarch64-pc-linux-gnu',           'gnu_triple' );
    is( $lin->vcpkg_triplet,          'arm64-linux-static',             'vcpkg_triplet' );
};
subtest 'Windows MSVC vs MinGW & cross detection' => sub {
    my $msvc  = Xeno::ABI->parse('windows-x64-msvc-msvc-shared');
    my $mingw = Xeno::ABI->from_target( os => 'mingw', arch => 'x86_64' );
    ok( $msvc->is_windows  && !$msvc->is_mingw, 'MSVC is windows, not mingw' );
    ok( $mingw->is_windows && $mingw->is_mingw, 'mingw detected properly' );
    is( $mingw->xrepo_plat,    'mingw',             'xrepo_plat for mingw' );
    is( $mingw->vcpkg_triplet, 'x64-mingw-dynamic', 'vcpkg_triplet for mingw' );
    my $lin = Xeno::ABI->parse('linux-x64');
    ok( $lin->is_cross($msvc),   'linux vs windows is cross' );
    ok( !$msvc->is_cross($msvc), 'same ABI is not cross' );
};
#
done_testing;
