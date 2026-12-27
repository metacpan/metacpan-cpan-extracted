use v5.40;
use Test2::V1 -ipP;
use blib;
use Xeno::ABI;
use Xeno::Recipe::Context;
#
subtest 'Target predicates, options, and defensive copies' => sub {
    my $host = Xeno::ABI->parse('linux-x64-gnu');
    my $arm  = Xeno::ABI->parse('linux-a64-musl-libstdcxx-static');
    #
    my $ctx = Xeno::Recipe::Context->new(
        abi              => $arm,
        host_abi         => $host,
        version          => '1.2.3',
        options          => { shared => false, mode => 'debug' },
        explicit_options => { shared => true }
    );
    #
    isa_ok $ctx, 'Xeno::Recipe::Context';
    is $ctx->plat,    'linux', 'plat returns target OS';
    is $ctx->arch,    'a64',   'arch returns target arch';
    is $ctx->version, '1.2.3', 'version preserved';
    #
    ok $ctx->is_cross,                                        'is_cross detects linux-a64-musl from linux-x64-gnu';
    ok $ctx->is_plat( 'linux', 'bsd' ),                       'is_plat delegates';
    ok $ctx->is_arch( 'arm64', 'a64' ),                       'is_arch delegates';
    ok $ctx->is_posix && $ctx->is_static && !$ctx->is_shared, 'posix/static predicates';
    ok $ctx->is_debug,                                        'is_debug detects mode => debug';
    #
    is $ctx->option('shared'), false, 'option accessor';
    $ctx->set_option( 'lto', true );
    is $ctx->option('lto'), true, 'set_option updates value';
    ok $ctx->explicit_options->{lto}, 'set_option marks key explicit';

    # Defensive copy checks
    my $copy = $ctx->options;
    $copy->{hack} = 1;
    is $ctx->option('hack'), undef, 'mutating options() copy does not mutate context';
    #
    like dies { Xeno::Recipe::Context->new( abi => 'linux-x64' ) }, qr[Xeno::ABI], 'rejects non-ABI';
};
subtest 'Prerequisites and compiler/linker flag accumulation' => sub {
    my $ctx = Xeno::Recipe::Context->new( abi => Xeno::ABI->parse('macosx-a64') );
    ok $ctx->is_apple && !$ctx->is_sunos && !$ctx->is_bsd, 'apple predicate';
    #
    $ctx->add_requires( 'zlib@^1.3', Xeno::Spec->parse('openssl@>=3.0') );
    $ctx->add_requires_tool('cmake@>=3.25');
    $ctx->add_recommends('doxygen');
    $ctx->add_conflicts('libressl');
    #
    is [ map {"$_"} $ctx->requires ],      [ 'zlib@^1.3', 'openssl@>=3.0' ], 'requires parsed to Xeno::Spec';
    is [ map {"$_"} $ctx->requires_tool ], ['cmake@>=3.25'],                 'requires_tool parsed';
    is [ map {"$_"} $ctx->recommends ],    ['doxygen'],                      'recommends parsed';
    is [ map {"$_"} $ctx->conflicts ],     ['libressl'],                     'conflicts parsed';
    #
    $ctx->add_cflags('-fPIC');
    $ctx->add_defines('MAC_BUILD=1');
    $ctx->add_ldflags('-Wl,-dead_strip');
    $ctx->add_frameworks( 'Cocoa', 'Metal' );
    $ctx->add_libs('z');
    #
    is [ $ctx->cflags ],     ['-fPIC'],            'cflags accumulated';
    is [ $ctx->defines ],    ['MAC_BUILD=1'],      'defines accumulated';
    is [ $ctx->ldflags ],    ['-Wl,-dead_strip'],  'ldflags accumulated';
    is [ $ctx->frameworks ], [ 'Cocoa', 'Metal' ], 'frameworks accumulated';
    is [ $ctx->libs ],       ['z'],                'libs accumulated';
};
#
done_testing;
