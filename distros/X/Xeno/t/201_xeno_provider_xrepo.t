use v5.40;
use Test2::V1 -ipP;
use blib;
use Xeno::ABI;
use Xeno::Provider::Xrepo;
use Xeno::Receipt;
use Xeno::Util qw[encode_json];
#
subtest 'CLI argument formatting & xrepo fetch --json parsing' => sub {
    my @ran;
    my $fake_json = encode_json(
        [   {   version     => '3.4.20',
                installdir  => '/opt/xrepo/libsdl3/3.4.20',
                includedirs => ['/opt/xrepo/libsdl3/3.4.20/include'],
                linkdirs    => ['/opt/xrepo/libsdl3/3.4.20/lib'],
                links       => ['SDL3'],
                syslinks    => ['pthread'],
                defines     => ['SDL_ENABLE'],
                frameworks  => ['Cocoa'],
                libfiles    => [ '/opt/xrepo/libsdl3/3.4.20/lib/libSDL3.so', '/opt/xrepo/libsdl3/3.4.20/lib/libSDL3.a' ]
            }
        ],
        utf8 => false
    );
    my $xp = Xeno::Provider::Xrepo->new(
        xrepo_bin   => '/usr/bin/xrepo',
        cmd_runner  => sub ($cmd) { push @ran, $cmd; return true; },
        capture_run => sub ($cmd) { push @ran, $cmd; return $fake_json; }
    );
    my $abi  = Xeno::ABI->parse('linux-a64-gnu-libstdcxx-static');
    my @args = $xp->build_cli_args( 'libsdl3@^3.4[+wayland,mode=debug,-x11]', $abi );
    is \@args, [ '-p', 'linux', '-a', 'arm64', '-m', 'debug', '-k', 'static', '--configs=wayland=y,x11=n', 'libsdl3 ^3.4' ],
        'build_cli_args formats platform, arch, mode, static linkage, and configs';
    my $r = $xp->install_and_fetch( 'libsdl3@^3.4[+wayland]', $abi );
    isa_ok( $r, 'Xeno::Receipt' );
    is $ran[0][1],          'install',                                    'invoked xrepo install first';
    is $ran[1][1],          'fetch',                                      'invoked xrepo fetch --json second';
    is $r->provider,        'xrepo',                                      'receipt provider is xrepo';
    is $r->version,         '3.4.20',                                     'version parsed';
    is [ $r->libs ],        [ 'SDL3', 'pthread' ],                        'links + syslinks merged';
    is [ $r->shared_libs ], ['/opt/xrepo/libsdl3/3.4.20/lib/libSDL3.so'], 'shared lib separated';
    is [ $r->static_libs ], ['/opt/xrepo/libsdl3/3.4.20/lib/libSDL3.a'],  'static lib separated';
};
subtest 'Missing xrepo & bootstrap hook' => sub {
    local $ENV{PATH} = '';
    my $missing = Xeno::Provider::Xrepo->new( xrepo_bin => undef );
    like dies { $missing->ensure_xrepo }, qr[xrepo executable not found], 'dies cleanly when xrepo missing';
};
#
done_testing;
