#!/usr/bin/env perl
use v5.40;
use File::Spec ();
use File::Temp qw[tempdir];
use Test2::V1 -ipP;
use blib;
use Xeno::ABI;
use Xeno::Probe;
use Xeno::Util qw[ensure_dir write_text write_bytes];
#
subtest 'Pure-Perl pkg-config (.pc) parsing, transitive Requires, and static/shared' => sub {
    my $tmp    = tempdir( CLEANUP => 1 );
    my $pc_dir = File::Spec->catdir( $tmp, 'lib', 'pkgconfig' );
    my $inc    = File::Spec->catdir( $tmp, 'include' );
    my $lib    = File::Spec->catdir( $tmp, 'lib' );
    ensure_dir($pc_dir);
    ensure_dir($inc);
    ensure_dir($lib);
    my $abi = Xeno::ABI->parse('linux-x64-gnu');

    # Create mock library files in $lib
    write_bytes File::Spec->catfile( $lib, 'libssl.so' ),    '';
    write_bytes File::Spec->catfile( $lib, 'libssl.a' ),     '';
    write_bytes File::Spec->catfile( $lib, 'libcrypto.so' ), '';
    write_text File::Spec->catfile( $pc_dir, 'libcrypto.pc' ), <<~"END_PC";
        prefix=$tmp
        libdir=\${prefix}/lib
        includedir=\${prefix}/include

        Name: OpenSSL-libcrypto
        Description: OpenSSL cryptography library
        Version: 1:3.2.1+dfsg-1ubuntu2
        Libs: -L\${libdir} -lcrypto
        Libs.private: -ldl -pthread
        Cflags: -I\${includedir} -DOPENSSL_NO_IDEA
        END_PC
    write_text File::Spec->catfile( $pc_dir, 'openssl.pc' ), <<~"END_PC";
        # Top-level openssl .pc
        prefix=\${pcfiledir}/../..
        libdir=\${prefix}/lib
        includedir=\${prefix}/include

        Name: OpenSSL
        Version: 3.2.1
        Requires: libcrypto >= 3.0.0
        Cflags: -I \${includedir} \\
                -Wall
        Libs: -L \${libdir} -lssl
        END_PC
    my $probe = Xeno::Probe->new( target_abi => $abi, host_abi => $abi, pkgconfig_dirs => [$pc_dir] );

    # Dynamic probe
    my $dyn = $probe->probe('openssl@^3.2');
    isa_ok $dyn, 'Xeno::Receipt';
    is $dyn->provider,              'pkgconfig',         'provider is pkgconfig';
    is $dyn->source,                'system',            'source is system';
    is $dyn->version,               '3.2.1',             'version extracted';
    is [ $dyn->libs ],              [ 'ssl', 'crypto' ], 'transitive Requires merged in dependent-first order';
    is [ $dyn->defines ],           ['OPENSSL_NO_IDEA'], 'transitive defines merged';
    is [ $dyn->cflags ],            ['-Wall'],           'multi-line Cflags preserved';
    is scalar( $dyn->shared_libs ), 2,                   'discovered both libssl.so and libcrypto.so';
    is scalar( $dyn->static_libs ), 1,                   'discovered libssl.a';

    # Version constraint rejection
    is $probe->probe('openssl@^4.0'), undef, 'incompatible version returns undef';

    # Distro version normalization on libcrypto (1:3.2.1+dfsg-1ubuntu2 -> 3.2.1)
    is $probe->probe('libcrypto@>=3.2.0, <3.3.0'), D(), 'distro version normalized before matching constraint';

    # Unqualified option guardrail: unverifiable option [+fips] rejected, static [-shared] verified
    is $probe->probe('openssl@^3.2[+fips]'),            U(), 'unqualified spec with unverifiable option does not reuse system package';
    is $probe->probe('pkgconfig::openssl@^3.2[+fips]'), D(), 'explicit pkgconfig:: allows probing with extra options';

    # Static probe pulls Libs.private and verifies static archive existence
    my $static_probe = Xeno::Probe->new( target_abi => $abi->with( linkage => 'static' ), host_abi => $abi, pkgconfig_dirs => [$pc_dir] );
    my $st           = $static_probe->probe('openssl');
    isa_ok( $st, 'Xeno::Receipt' );
    ok( ( grep { $_ eq 'dl' } $st->libs ) && ( grep { $_ eq '-pthread' } $st->ldflags ), 'static probe includes Libs.private (-ldl and -pthread)' );
    is $static_probe->probe('libcrypto'), undef, 'static probe rejects package missing libcrypto.a';
};
subtest 'Cross-target isolation & explicit sysroot remapping' => sub {
    my $tmp     = tempdir( CLEANUP => 1 );
    my $sysroot = File::Spec->catdir( $tmp,     'sysroot-arm64' );
    my $pc_dir  = File::Spec->catdir( $sysroot, 'usr', 'lib', 'pkgconfig' );
    ensure_dir $pc_dir;
    write_text File::Spec->catfile( $pc_dir, 'zlib.pc' ), <<~"END_PC";
        prefix=/usr
        libdir=\${prefix}/lib
        includedir=\${prefix}/include

        Name: zlib
        Version: 1.3.1
        Cflags: -I\${includedir}
        Libs: -L\${libdir} -lz
        END_PC
    my $host = Xeno::ABI->parse('linux-x64-gnu');

    # Cross-target WITHOUT sysroot must never leak host packages
    my $cross_no_sr = Xeno::Probe->new(
        host_abi       => $host,
        target_abi     => Xeno::ABI->parse('linux-a64-gnu'),
        pkgconfig_dirs => [$pc_dir]                            # even if dirs passed, no sysroot blocks cross probe
    );
    is $cross_no_sr->probe('zlib'), undef, 'cross-target without sysroot blocks probing';

    # Cross-target WITH sysroot remaps /usr -> <sysroot>/usr
    my $cross_sr = Xeno::Probe->new( host_abi => $host, target_abi => Xeno::ABI->parse( 'linux-a64-gnu', sysroot => $sysroot ) );
    my $zlib     = $cross_sr->probe('pkgconfig::zlib@1.3.1');
    isa_ok $zlib, 'Xeno::Receipt';
    is $zlib->prefix,           "$sysroot/usr",           'prefix remapped into sysroot';
    is [ $zlib->include_dirs ], ["$sysroot/usr/include"], 'include_dirs remapped into sysroot';
    is [ $zlib->lib_dirs ],     ["$sysroot/usr/lib"],     'lib_dirs remapped into sysroot';
};
subtest 'Pure-Perl *Config.cmake discovery' => sub {
    my $tmp       = tempdir( CLEANUP => 1 );
    my $cmake_dir = File::Spec->catdir( $tmp, 'lib', 'cmake', 'fmt' );
    my $inc_dir   = File::Spec->catdir( $tmp, 'include' );
    ensure_dir $cmake_dir;
    ensure_dir $inc_dir;
    write_text File::Spec->catfile( $cmake_dir, 'fmt-config.cmake' ),         "# fmt\n";
    write_text File::Spec->catfile( $cmake_dir, 'fmt-config-version.cmake' ), qq{set(PACKAGE_VERSION "10.2.1")\n};
    my $abi   = Xeno::ABI->parse('linux-x64-gnu');
    my $probe = Xeno::Probe->new(
        target_abi     => $abi,
        host_abi       => $abi,
        pkgconfig_dirs => [],
        cmake_dirs     => [ File::Spec->catdir( $tmp, 'lib', 'cmake' ) ],
        include_dirs   => [$inc_dir],
        lib_dirs       => [ File::Spec->catdir( $tmp, 'lib' ) ]
    );
    my $fmt = $probe->probe('fmt@^10.0');
    isa_ok $fmt, 'Xeno::Receipt';
    is $fmt->provider,              'cmake',      'provider is cmake';
    is $fmt->version,               '10.2.1',     'PACKAGE_VERSION extracted from fmt-config-version.cmake';
    is [ $fmt->cmake_prefix_dirs ], [$cmake_dir], 'cmake_prefix_dirs recorded';
    is $probe->probe('fmt@^11.0'),  undef,        'cmake version constraint mismatch returns undef';
};
subtest 'Binary & system header/lib probing' => sub {
    my $tmp     = tempdir( CLEANUP => 1 );
    my $bin_dir = File::Spec->catdir( $tmp, 'bin' );
    my $inc_dir = File::Spec->catdir( $tmp, 'include' );
    my $lib_dir = File::Spec->catdir( $tmp, 'lib' );
    ensure_dir $bin_dir;
    ensure_dir $inc_dir;
    ensure_dir $lib_dir;
    my $abi      = Xeno::ABI->host_abi;
    my $exe_name = $abi->is_windows ? 'mytool.exe' : 'mytool';
    my $exe_path = File::Spec->catfile( $bin_dir, $exe_name );
    write_bytes $exe_path, "#!/bin/sh\n";
    chmod 0755, $exe_path unless $abi->is_windows;
    my $probe = Xeno::Probe->new(
        target_abi        => $abi,
        host_abi          => $abi,
        pkgconfig_dirs    => [],
        cmake_dirs        => [],
        bin_dirs          => [$bin_dir],
        include_dirs      => [$inc_dir],
        lib_dirs          => [$lib_dir],
        run_version_probe => sub ($p) { lc $p eq lc $exe_path ? '1.12.0' : undef }
    );
    my $tool = $probe->probe( 'mytool@>=1.10', kind => 'binary' );
    isa_ok $tool, 'Xeno::Receipt';
    is $tool->kind,                                       'binary',   'kind is binary';
    is $tool->version,                                    '1.12.0',   'version from version probe';
    is [ $tool->bin_dirs ],                               [$bin_dir], 'bin_dirs set';
    is $probe->probe( 'mytool@>=2.0', kind => 'binary' ), undef,      'binary version mismatch rejected';

    # System header/lib probe without .pc
    write_text File::Spec->catfile( $inc_dir, 'custom.h' ), "/* h */\n";
    my $lib_file = $abi->is_windows ? 'custom.lib' : 'libcustom.a';
    write_bytes File::Spec->catfile( $lib_dir, $lib_file ), '';
    my $sys = $probe->probe( 'system::custom', includes => ['custom.h'], links => ['custom'] );
    isa_ok $sys, 'Xeno::Receipt';
    is $sys->provider,         'system',                                       'provider is system';
    is [ $sys->include_dirs ], [$inc_dir],                                     'include_dirs matched';
    is [ $sys->static_libs ],  [ File::Spec->catfile( $lib_dir, $lib_file ) ], 'static_libs discovered';
};
subtest 'Alien::* bridge' => sub {
    my $abi = Xeno::ABI->host_abi;
    {

        package Alien::XenoMock;
        sub version      {'2.4.0'}
        sub cflags       {'-I/opt/mock/include -DMOCK=1'}
        sub libs         {'-L/opt/mock/lib -lmock'}
        sub dynamic_libs { ('/opt/mock/lib/libmock.so') }
        sub bin_dir      { ('/opt/mock/bin') }
        $INC{'Alien/XenoMock.pm'} = __FILE__;
    }
    my $probe = Xeno::Probe->new( target_abi => $abi, host_abi => $abi );
    my $alien = $probe->probe('alien::XenoMock@^2.0');
    isa_ok $alien, 'Xeno::Receipt';
    is $alien->provider,         'alien',                      'provider is alien';
    is $alien->version,          '2.4.0',                      'version from Alien';
    is [ $alien->include_dirs ], ['/opt/mock/include'],        'cflags -I parsed';
    is [ $alien->defines ],      ['MOCK=1'],                   'cflags -D parsed';
    is [ $alien->libs ],         ['mock'],                     'libs -l parsed';
    is [ $alien->ffi_libs ],     ['/opt/mock/lib/libmock.so'], 'dynamic_libs mapped to ffi_libs';
};
#
done_testing;
