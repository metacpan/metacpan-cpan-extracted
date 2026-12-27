use v5.40;
use File::Spec ();
use File::Temp qw[tempdir];
use Test2::V1 -ipP;
use blib;
use Xeno::Receipt;
#
subtest 'Construction, defaults, validation, and defensive copies' => sub {
    my $r = Xeno::Receipt->new(
        name     => 'zlib',
        provider => 'XRepo',
        version  => '1.3.1',
        options  => { shared => true },
        env      => { PATH   => ['/opt/zlib/bin'], ZLIB_ROOT => '/opt/zlib' }
    );
    isa_ok $r, 'Xeno::Receipt';
    is $r->schema_version, 1,         'default schema_version is 1';
    is $r->name,           'zlib',    'name set';
    is $r->provider,       'xrepo',   'provider lowercased';
    is $r->kind,           'library', 'default kind';
    is $r->source,         'sandbox', 'default source';

    # Defensive copy check on hash/array accessors
    my $opts = $r->options;
    $opts->{hack} = 1;
    is $r->options->{hack}, undef, 'mutating options copy does not affect receipt';
    my $env = $r->env;
    push $env->{PATH}->@*, '/evil';
    is $r->env->{PATH}, ['/opt/zlib/bin'], 'mutating nested env array copy does not affect receipt';

    # Validation errors
    like dies { Xeno::Receipt->new( name => '' ) }, qr[non-empty], 'blank name dies';
    like dies { Xeno::Receipt->new( name => 'a', schema_version => 0 ) },       qr[schema_version],         'schema_version 0 dies';
    like dies { Xeno::Receipt->new( name => 'a', kind           => 'bogus' ) }, qr[Invalid receipt kind],   'invalid kind dies';
    like dies { Xeno::Receipt->new( name => 'a', source         => 'git' ) },   qr[Invalid receipt source], 'invalid source dies';
    like dies { Xeno::Receipt->new( name => 'a', libs           => 'foo' ) },   qr[ARRAY ref],              'non-array libs dies';
    like dies { Xeno::Receipt->new( name => 'a', options        => [] ) },      qr[HASH ref],               'non-hash options dies';
    like dies { Xeno::Receipt->new( name => 'a', env            => [] ) },      qr[HASH ref],               'non-hash env dies';
    like dies { Xeno::Receipt->new( name => 'a', components     => [] ) },      qr[HASH ref],               'non-hash components dies';
};
subtest 'Compiler & linker projections (POSIX and MSVC)' => sub {
    my $r = Xeno::Receipt->new(
        name         => 'openssl',
        source       => 'sandbox',
        abi_key      => 'x86_64-linux-gnu',
        include_dirs => ['/opt/My App/include'],
        lib_dirs     => ['/opt/My App/lib'],
        defines      => [ 'OPENSSL_API_COMPAT=0x10100000L', '-DNO_IDEA', '/DWIN_COMPAT' ],
        cflags       => ['-fPIC'],
        ldflags      => ['-Wl,--as-needed'],
        frameworks   => [ 'Security', '-weak_framework CoreFoundation' ],
        libs         => [ '-lssl',    'crypto', '/custom/libextra.a', '-pthread' ],
        static_libs  => ['/opt/My App/lib/libssl.a'],
        shared_libs  => [ '/opt/My App/lib/libssl.so', '/opt/My App/lib/libcrypto.so' ]
    );

    # FFI helpers
    is [ $r->ffi_libs ],       [ '/opt/My App/lib/libssl.so', '/opt/My App/lib/libcrypto.so' ], 'ffi_libs returns shared_libs';
    is $r->primary_shared_lib, '/opt/My App/lib/libssl.so',                                     'primary_shared_lib returns first shared lib';

    # cflags_list / cflags_string
    is [ $r->cflags_list ], [ '-I/opt/My App/include', '-DOPENSSL_API_COMPAT=0x10100000L', '-DNO_IDEA', '-DWIN_COMPAT', '-fPIC' ],
        'POSIX cflags_list normalizes /D and formats -I/-D';
    is [ $r->cflags_list( msvc => true, external => true ) ],
        [ '/external:I/opt/My App/include', '/DOPENSSL_API_COMPAT=0x10100000L', '/DNO_IDEA', '/DWIN_COMPAT', '-fPIC' ],
        'MSVC external cflags_list uses /external:I and /D';
    is $r->cflags_string, '"-I/opt/My App/include" -DOPENSSL_API_COMPAT=0x10100000L -DNO_IDEA -DWIN_COMPAT -fPIC',
        'cflags_string quotes paths containing spaces';

    # ldflags_list across OSes
    is [ $r->ldflags_list ], [ '-L/opt/My App/lib', '-Wl,-rpath,/opt/My App/lib', '-Wl,--as-needed' ], 'sandbox linux ABI adds -L and -Wl,-rpath';
    is [ $r->ldflags_list( static => true ) ], [ '-L/opt/My App/lib', '-Wl,--as-needed' ], 'static => true omits rpath';
    is [ $r->ldflags_list( os => 'macosx' ) ],
        [ '-L/opt/My App/lib', '-Wl,-rpath,/opt/My App/lib', '-Wl,--as-needed', '-framework', 'Security', '-weak_framework CoreFoundation' ],
        'macosx adds -framework flags';
    is [ $r->ldflags_list( msvc => true, os => 'windows' ) ], [ '/LIBPATH:/opt/My App/lib', '-Wl,--as-needed' ],
        'MSVC uses /LIBPATH: and skips rpath/frameworks';

    # libs_list: verifying static_archive_stem fix!
    is [ $r->libs_list ], [ '-lssl', '-lcrypto', '/custom/libextra.a', '-pthread' ], 'POSIX dynamic libs_list keeps -l, raw paths, and flags';
    is [ $r->libs_list( static => true ) ], [ '/opt/My App/lib/libssl.a', '-lcrypto', '/custom/libextra.a', '-pthread' ],
        'static => true deduplicates -lssl covered by libssl.a';
    is [ $r->libs_list( msvc => true ) ], [ 'ssl.lib', 'crypto.lib', '/custom/libextra.a', '-pthread' ], 'MSVC libs_list appends .lib';

    # xs_args
    my %xs = $r->xs_args;
    like $xs{INC},     qr["-I\/opt\/My App\/include"], 'xs_args INC populated';
    like $xs{LIBS}[0], qr[-lcrypto],                   'xs_args LIBS populated';
};
subtest 'build_env non-destructive merging' => sub {
    my $r = Xeno::Receipt->new(
        name              => 'sdl3',
        bin_dirs          => ['/opt/sdl3/bin'],
        lib_dirs          => ['/opt/sdl3/lib'],
        pkgconfig_dirs    => ['/opt/sdl3/lib/pkgconfig'],
        cmake_prefix_dirs => ['/opt/sdl3'],
        env               => { SDL_VIDEODRIVER => 'wayland', PATH => ['/extra/bin'] }
    );
    my %base = ( PATH => '/usr/bin:/opt/sdl3/bin', LD_LIBRARY_PATH => '/usr/lib' );
    my $env  = $r->build_env( \%base, os => 'linux', path_sep => ':' );
    is $base{PATH},               '/usr/bin:/opt/sdl3/bin',            'base hash not mutated';
    is $env->{PATH},              '/extra/bin:/opt/sdl3/bin:/usr/bin', 'PATH prepended & deduplicated';
    is $env->{LD_LIBRARY_PATH},   '/opt/sdl3/lib:/usr/lib',            'LD_LIBRARY_PATH updated on linux';
    is $env->{PKG_CONFIG_PATH},   '/opt/sdl3/lib/pkgconfig',           'PKG_CONFIG_PATH set';
    is $env->{CMAKE_PREFIX_PATH}, '/opt/sdl3',                         'CMAKE_PREFIX_PATH set';
    is $env->{SDL_VIDEODRIVER},   'wayland',                           'scalar env variable applied';
    my $win_env = $r->build_env( { PATH => 'C:\Windows' }, os => 'MSWin32' );
    is $win_env->{PATH},            '/extra/bin;/opt/sdl3/bin;/opt/sdl3/lib;C:\Windows', 'Windows adds lib_dirs to PATH with ;';
    is $win_env->{LD_LIBRARY_PATH}, undef,                                               'Windows does not set LD_LIBRARY_PATH';
    my $mac_env = $r->build_env( {}, os => 'macosx' );
    is $mac_env->{DYLD_LIBRARY_PATH}, '/opt/sdl3/lib', 'macosx sets DYLD_LIBRARY_PATH';
};
subtest 'combine() dependency merging' => sub {
    my $app = Xeno::Receipt->new(
        name         => 'myapp',
        include_dirs => ['/app/inc'],
        libs         => ['app'],
        static_libs  => ['/app/libapp.a'],
        env          => { MODE => 'app', PATH => ['/app/bin'] }
    );
    my $mid = Xeno::Receipt->new(
        name         => 'curl',
        include_dirs => ['/curl/inc'],
        libs         => [ 'curl',            'z' ],
        static_libs  => [ '/curl/libcurl.a', '/z/libz.a' ],
        env          => { MODE => 'curl', CURL_CA_BUNDLE => '/etc/ssl/cert.pem', PATH => ['/curl/bin'] }
    );
    my $low = Xeno::Receipt->new(
        name         => 'zlib',
        include_dirs => [ '/z/inc', '/curl/inc' ],
        libs         => ['z'],
        static_libs  => ['/z/libz.a'],
        env          => { ZLIB => '1', PATH => ['/z/bin'] }
    );
    my $combined = $app->combine( $mid, $low );
    is [ $combined->include_dirs ],      [ '/app/inc', '/curl/inc', '/z/inc' ],               'include_dirs dedup_first';
    is [ $combined->libs ],              [ 'app', 'curl', 'z' ],                              'libs dedup_last preserves static link order';
    is [ $combined->static_libs ],       [ '/app/libapp.a', '/curl/libcurl.a', '/z/libz.a' ], 'static_libs dedup_last';
    is $combined->env->{MODE},           'app',                                               'app scalar env overrides dep scalar env';
    is $combined->env->{CURL_CA_BUNDLE}, '/etc/ssl/cert.pem',                                 'dep scalar env preserved';
    is $combined->env->{ZLIB},           '1',                                                 'transitive dep scalar env preserved';
    is $combined->env->{PATH},           [ '/app/bin', '/curl/bin', '/z/bin' ],               'env array paths merged in dependent-first order';
    like dies { $app->combine('not_a_receipt') }, qr[Xeno::Receipt], 'combine rejects non-receipt arguments';
};
subtest 'for_components() slicing & topological link order' => sub {
    my $boost = Xeno::Receipt->new(
        name         => 'boost',
        include_dirs => ['/boost/inc'],
        defines      => ['BOOST_ALL_NO_LIB'],
        libs         => ['boost_all'],
        components   => {
            system     => { links => ['boost_system'], include_dirs => ['/boost/inc'] },
            filesystem =>
                { requires => ['system'], links => ['boost_filesystem'], include_dirs => ['/boost/inc'], defines => ['BOOST_FILESYSTEM_VERSION=4'] }
        }
    );
    ok $boost->has_components, 'has_components true';

    # Even if user asks for ('system', 'filesystem'), filesystem depends on system -> filesystem MUST precede system!
    my $slice = $boost->for_components( 'system', 'filesystem' );
    is [ $slice->active_components ], [ 'filesystem', 'system' ],                           'active_components lists resolved components';
    is [ $slice->libs ],              [ 'boost_filesystem', 'boost_system' ],               'dependent component library precedes dependency';
    is [ $slice->include_dirs ],      ['/boost/inc'],                                       'component include_dirs deduplicated';
    is [ $slice->defines ],           [ 'BOOST_FILESYSTEM_VERSION=4', 'BOOST_ALL_NO_LIB' ], 'defines merged and deduplicated';
    like dies { $boost->for_components('nonexistent') }, qr[not found], 'unknown component dies';
};
subtest 'JSON & file persistence round-trip' => sub {
    my $tmp  = tempdir( CLEANUP => 1 );
    my $path = File::Spec->catfile( $tmp, 'store', 'pkg.receipt.json' );
    my $orig = Xeno::Receipt->new(
        name       => 'fmt',
        version    => '10.2.1',
        kind       => 'header_only',
        options    => { unicode => true, tests => false },
        defines    => ['FMT_HEADER_ONLY'],
        components => { 'header-only' => { defines => ['FMT_HEADER_ONLY'] } }
    );
    #
    $orig->write_file($path);
    ok -f $path, 'receipt JSON file written';
    #
    my $loaded = Xeno::Receipt->read_file($path);
    isa_ok $loaded, 'Xeno::Receipt';
    is $loaded->to_hash, $orig->to_hash, 'full receipt round-trips losslessly through JSON file';
};
#
done_testing;
