use v5.40;
use File::Path qw[make_path];
use File::Spec ();
use File::Temp qw[tempdir];
use Test2::V1 -ipP;
use blib;
use Xeno;
use Xeno::ABI;
use Xeno::Receipt;
use Xeno::Resolver;
use Xeno::Store;
use Xeno::Util qw[ensure_dir write_text write_bytes];
#
my $tmp  = tempdir( CLEANUP => 1 );
my $rdir = File::Spec->catdir( $tmp, 'xenofiles' );
my $sdir = File::Spec->catdir( $tmp, 'store' );
make_path($rdir);
my sub write_xenofile ( $name, $body ) {
    Xeno::Util::write_text( File::Spec->catfile( $rdir, "$name.pl" ), "use v5.40;\nuse Xeno::Recipe;\nname '$name';\n$body\n" );
}
my $store     = Xeno::Store->new( root_dir => $sdir );
my $host_abi  = Xeno::ABI->parse('windows-x64-msvc-msvc-shared');
my $cross_abi = Xeno::ABI->parse('linux-a64-gnu-libstdcxx-shared');
subtest 'Cross-compile role keying: same pkg as target lib and host tool' => sub {
    write_xenofile( 'proto', "kind 'library'; add_version '3.0.0' => {};" );
    write_xenofile( 'app',   "kind 'library'; add_version '1.0.0' => {}; add_deps 'proto'; add_tool_deps 'proto';" );
    my $res = Xeno::Resolver->new(
        store      => $store,
        target_abi => $cross_abi,
        host_abi   => $host_abi,
        xeno_dirs  => [$rdir],
        repo_dir   => '',
        no_system  => true
    );
    my $plan        = $res->plan('app');
    my @proto_nodes = grep { $_->{name} eq 'proto' } values $plan->{nodes}->%*;
    is scalar(@proto_nodes), 2, 'target and tool proto nodes coexist in one DAG';
    my %roles = map { $_->{role} => $_->{abi}->os } @proto_nodes;
    is $roles{target}, 'linux',   'target proto uses target_abi';
    is $roles{tool},   'windows', 'tool proto uses host_abi';
};
subtest 'tristate auto option probing' => sub {
    write_xenofile( 'optlib',   "kind 'library'; add_version '1.0.0' => {};" );
    write_xenofile( 'consumer', <<~'BODY' );
        kind 'library';
        add_configs 'optlib' => ( type => 'tristate', default => 'auto' );
        add_version '1.0.0' => {};
        on_load sub ($ctx) {
            $ctx->add_requires('optlib') if $ctx->option('optlib') eq 'on';
        };
        BODY
    my $res = Xeno::Resolver->new(
        store      => $store,
        target_abi => $cross_abi,
        host_abi   => $host_abi,
        xeno_dirs  => [$rdir],
        repo_dir   => '',
        no_system  => true
    );
    my $p1 = $res->plan('consumer');
    is $p1->{nodes}{ $p1->{roots}[0] }{options}{optlib}, 'off', 'auto flips off when optlib absent';

    # Pre-populate optlib in store -> auto should flip on
    my $dig  = $store->compute_digest( name => 'optlib', version => '1.0.0', kind => 'library', abi => $cross_abi );
    my $work = $store->prepare_work($dig);
    $store->promote(
        $work->{stage},
        Xeno::Receipt->new(
            name    => 'optlib',
            version => '1.0.0',
            kind    => 'library',
            abi_key => $cross_abi->abi_key('library'),
            digest  => $dig,
            prefix  => $work->{stage}
        )
    );
    my $p2 = $res->plan('consumer');
    is $p2->{nodes}{ $p2->{roots}[0] }{options}{optlib}, 'on', 'auto flips on when optlib satisfied in store';
};
subtest 'private => 1 dep excluded from consumer combine closure' => sub {
    write_xenofile( 'privdep', "kind 'header_only'; add_version '1.0.0' => {}; on_load sub (\$ctx) { \$ctx->add_defines('SECRET_PRIV=1') };" );
    write_xenofile( 'pubdep',  "kind 'header_only'; add_version '1.0.0' => {}; on_load sub (\$ctx) { \$ctx->add_defines('PUBLIC_DEP=1') };" );
    write_xenofile( 'mid',     "kind 'header_only'; add_version '1.0.0' => {}; add_deps 'privdep', private => 1; add_deps 'pubdep';" );
    my $x    = Xeno->new( store => $store, target_abi => $host_abi, host_abi => $host_abi, xeno_dirs => [$rdir], repo_dir => '', no_system => true );
    my $r    = $x->install('mid');
    my %defs = map { $_ => 1 } $r->defines;
    is $defs{'PUBLIC_DEP=1'},  T(), 'public dependency propagated to consumer receipt';
    is $defs{'SECRET_PRIV=1'}, F(), 'private dependency excluded from consumer receipt';
};
subtest 'Soft recommends cycle breaking vs fatal hard cycle' => sub {
    write_xenofile( 'hb', "kind 'library'; add_version '1.0.0' => {}; add_deps 'ft';" );
    write_xenofile( 'ft', "kind 'library'; add_version '1.0.0' => {}; add_recommends 'hb';" );
    my $res = Xeno::Resolver->new(
        store      => $store,
        target_abi => $host_abi,
        host_abi   => $host_abi,
        xeno_dirs  => [$rdir],
        repo_dir   => '',
        no_system  => true
    );
    my $plan = $res->plan('ft');
    ok( scalar( @{ $plan->{warnings} } ) >= 1, 'recommends cycle broken with warning' );
    write_xenofile( 'cycA', "kind 'library'; add_version '1.0.0' => {}; add_deps 'cycB';" );
    write_xenofile( 'cycB', "kind 'library'; add_version '1.0.0' => {}; add_deps 'cycA';" );
    like dies { $res->plan('cycA') }, qr[Dependency cycle detected], 'hard requires cycle dies';
};
subtest 'Conflict-directed backtracking & read-only info()' => sub {
    write_xenofile( 'corelib', "kind 'library'; add_version '1.0.0' => {}; add_version '2.0.0' => {};" );
    write_xenofile( 'plug',    <<'BODY' );
kind 'library';
add_version '1.0.0' => {};
add_version '2.0.0' => {};
on_load sub ($ctx) {
    $ctx->add_requires( $ctx->version eq '2.0.0' ? 'corelib@^2.0' : 'corelib@^1.0' );
};
BODY
    write_xenofile( 'top',
        "kind 'library'; add_version '1.0.0' => {}; add_deps 'plug'; add_deps 'corelib@^1.0'; on_install sub { die 'MUST_NOT_BUILD' };" );
    my $res = Xeno::Resolver->new(
        store      => $store,
        target_abi => $host_abi,
        host_abi   => $host_abi,
        xeno_dirs  => [$rdir],
        repo_dir   => '',
        no_system  => true
    );
    my $plan = $res->plan('top');
    my ($plug_node) = grep { $_->{name} eq 'plug' } values $plan->{nodes}->%*;
    is $plug_node->{version}, '1.0.0', 'backtracked plug from 2.0.0 to 1.0.0 to satisfy corelib@^1.0';
    my $info = $res->info('top');
    is $info->{version},   '1.0.0', 'info() evaluated top without triggering build hook';
    is $info->{installed}, false,   'info() reports installed=false';
};
#
subtest 'Diamond unification, topological order, and explicit vs default options' => sub {
    my $tmp       = tempdir( CLEANUP => 1 );
    my $xeno_dir  = File::Spec->catdir( $tmp, 'xenofiles' );
    my $store_dir = File::Spec->catdir( $tmp, 'store' );
    ensure_dir $xeno_dir;
    write_text File::Spec->catfile( $xeno_dir, 'zlib.pl' ), <<~'END';
        name   'zlib';
        add_configs shared => { type => 'bool', default => true };
        add_version '1.3.1' => { url => 'https://example.invalid/zlib-1.3.1.tgz', sha256 => 'z131' };
        add_version '1.2.13' => { url => 'https://example.invalid/zlib-1.2.13.tgz', sha256 => 'z1213' };
        END
    write_text File::Spec->catfile( $xeno_dir, 'liba.pl' ), <<~'END';
        name 'liba';
        add_version '1.0.0' => { url => 'https://example.invalid/liba.tgz', sha256 => 'a1' };
        add_deps 'zlib@>=1.2';
        END
    write_text File::Spec->catfile( $xeno_dir, 'libb.pl' ), <<~'END';
        name 'libb';
        add_version '2.0.0' => { url => 'https://example.invalid/libb.tgz', sha256 => 'b2' };
        add_deps 'zlib@^1.3[-shared]';
        END
    write_text File::Spec->catfile( $xeno_dir, 'myapp.pl' ), <<~'END';
        name 'myapp';
        add_version '0.1.0' => { url => 'https://example.invalid/myapp.tgz', sha256 => 'm1' };
        add_deps 'liba';
        add_deps 'libb';
        END
    my $abi   = Xeno::ABI->parse('linux-x64-gnu');
    my $store = Xeno::Store->new( root_dir => $store_dir );
    my $res
        = Xeno::Resolver->new( store => $store, target_abi => $abi, host_abi => $abi, no_system => true, xeno_dirs => [$xeno_dir], repo_dir => '' );
    my $plan          = $res->plan('myapp');
    my @ordered_names = map { $plan->{nodes}{$_}{name} } $plan->{order}->@*;
    is scalar(@ordered_names), 4,       'diamond deduplicated zlib to 4 total nodes';
    is $ordered_names[0],      'zlib',  'zlib built first';
    is $ordered_names[-1],     'myapp', 'myapp built last';
    my ($znode) = grep { $_->{name} eq 'zlib' } values $plan->{nodes}->%*;
    is $znode->{version},         '1.3.1', 'intersected constraint (>=1.2) && (^1.3) selected 1.3.1';
    is $znode->{options}{shared}, false,   'explicit [-shared] from libb overrode liba implicit default';
    is $znode->{action},          'build', 'uninstalled node marked for build';
    like $znode->{digest}, qr/\A[0-9a-f]{64}\z/, 'Merkle digest computed';

    # Conflicting explicit options (+shared vs -shared) must fail
    write_text( File::Spec->catfile( $xeno_dir, 'libc.pl' ), <<~'END' );
        name 'libc';
        add_version '1.0.0' => { url => 'https://example.invalid/libc.tgz', sha256 => 'c1' };
        add_deps 'zlib[+shared]';
        END
    like dies { $res->plan( 'libb', 'libc' ) }, qr[Option conflict for 'zlib'], 'conflicting explicit options die';

    # Conflicting version ranges must fail
    write_text( File::Spec->catfile( $xeno_dir, 'libold.pl' ), <<~'END' );
        name 'libold';
        add_version '1.0.0' => { url => 'https://example.invalid/libold.tgz', sha256 => 'o1' };
        add_deps 'zlib@<1.3';
        END
    like dies { $res->plan( 'libb', 'libold' ) }, qr[No matching version|Version conflict], 'incompatible version intersection dies';
};
subtest 'requires vs requires_tool coexistence (host vs target ABI)' => sub {
    my $tmp      = tempdir( CLEANUP => 1 );
    my $xeno_dir = File::Spec->catdir( $tmp, 'xenofiles' );
    ensure_dir($xeno_dir);
    write_text( File::Spec->catfile( $xeno_dir, 'protobuf.pl' ), <<~'END' );
        name 'protobuf';
        add_version '4.25.0' => { url => 'https://example.invalid/pb.tgz', sha256 => 'pb' };
        END
    write_text( File::Spec->catfile( $xeno_dir, 'grpc.pl' ), <<~'END' );
        name 'grpc';
        add_version '1.60.0' => { url => 'https://example.invalid/grpc.tgz', sha256 => 'gr' };
        add_deps 'protobuf@^4.0';
        add_tool_deps 'protobuf@^4.0';
        END
    my $host   = Xeno::ABI->parse('linux-x64-gnu');
    my $target = Xeno::ABI->parse('linux-a64-gnu');
    my $res    = Xeno::Resolver->new(
        store      => Xeno::Store->new( root_dir => File::Spec->catdir( $tmp, 'store' ) ),
        host_abi   => $host,
        target_abi => $target,
        no_system  => true,
        xeno_dirs  => [$xeno_dir],
        repo_dir   => ''
    );
    my $plan     = $res->plan('grpc');
    my @pb_nodes = grep { $_->{name} eq 'protobuf' } values $plan->{nodes}->%*;
    is scalar(@pb_nodes), 2, 'protobuf exists as both host tool and target library without colliding';
    my ($tool_pb) = grep { $_->{role} eq 'tool' } @pb_nodes;
    my ($lib_pb)  = grep { $_->{role} eq 'target' } @pb_nodes;
    is $tool_pb->{abi_key}, 'linux-x64-gnu',                  'tool node uses host binary ABI';
    is $lib_pb->{abi_key},  'linux-a64-gnu-libstdcxx-shared', 'target node uses target library ABI';
};
subtest 'Cycles, optional cycle breaking, and conflicts' => sub {
    my $tmp      = tempdir( CLEANUP => 1 );
    my $xeno_dir = File::Spec->catdir( $tmp, 'xenofiles' );
    ensure_dir $xeno_dir;
    my $res;
    subtest 'Hard cycle: cyca -> cycb -> cyca' => sub {
        write_text File::Spec->catfile( $xeno_dir, 'cyca.pl' ), "name 'cyca'; add_version '1.0' => {}; add_deps 'cycb';\n";
        write_text File::Spec->catfile( $xeno_dir, 'cycb.pl' ), "name 'cycb'; add_version '1.0' => {}; add_deps 'cyca';\n";
        my $abi = Xeno::ABI->parse('linux-x64-gnu');
        $res = Xeno::Resolver->new(
            store      => Xeno::Store->new( root_dir => File::Spec->catdir( $tmp, 'store' ) ),
            target_abi => $abi,
            host_abi   => $abi,
            no_system  => true,
            xeno_dirs  => [$xeno_dir],
            repo_dir   => ''
        );
        like dies { $res->plan('cyca') }, qr[Dependency cycle detected: cyca -> cycb -> cyca], 'hard cycle fails with trace';
    };
    subtest 'Optional cycle: freetype recommends harfbuzz, harfbuzz requires freetype' => sub {
        write_text File::Spec->catfile( $xeno_dir, 'freetype.pl' ), "name 'freetype'; add_version '2.13.0' => {}; add_recommends 'harfbuzz';\n";
        write_text File::Spec->catfile( $xeno_dir, 'harfbuzz.pl' ), "name 'harfbuzz'; add_version '8.3.0' => {}; add_deps 'freetype';\n";
        #
        subtest 'freetype plan' => sub {
            my $ft_plan = $res->plan('freetype');
            ok( ( grep {/optional cycle/i} $ft_plan->{warnings}->@* ), 'optional cycle broken cleanly with warning' );
            is [ map { $ft_plan->{nodes}{$_}{name} } $ft_plan->{order}->@* ], ['freetype'], 'optional back-edge dropped leaving only freetype';
        };
        subtest 'harfbuzz plan' => sub {
            my $hb_plan = $res->plan('harfbuzz');
            ok( ( grep {/optional cycle/i} $hb_plan->{warnings}->@* ), 'optional cycle broken cleanly with warning' );
            is [ map { $hb_plan->{nodes}{$_}{name} } $hb_plan->{order}->@* ], [ 'freetype', 'harfbuzz' ], 'freetype ordered before harfbuzz';
        };
    };
    subtest 'Conflicts enforcement' => sub {
        write_text File::Spec->catfile( $xeno_dir, 'openssl.pl' ),  "name 'openssl'; add_version '3.2.0' => {}; add_conflicts 'libressl';\n";
        write_text File::Spec->catfile( $xeno_dir, 'libressl.pl' ), "name 'libressl'; add_version '3.8.0' => {};\n";
        like dies { $res->plan( 'openssl', 'libressl' ) }, qr[Conflict: 'openssl' forbids 'libressl'], 'conflict diagnostic raised';
    }
};
subtest 'Store hit, System probe hit, no_system, and cross-target apt guard' => sub {
    my $tmp       = tempdir( CLEANUP => 1 );
    my $xeno_dir  = File::Spec->catdir( $tmp, 'xenofiles' );
    my $pc_dir    = File::Spec->catdir( $tmp, 'pkgconfig' );
    my $store_dir = File::Spec->catdir( $tmp, 'store' );
    ensure_dir($xeno_dir);
    ensure_dir($pc_dir);
    my $abi   = Xeno::ABI->parse('linux-x64-gnu');
    my $store = Xeno::Store->new( root_dir => $store_dir );

    # Pre-populate zlib in Store matching xenofile digest
    write_text File::Spec->catfile( $xeno_dir, 'zlib.pl' ), "name 'zlib'; add_version '1.3.1' => { url => 'x', sha256 => 'z' };\n";
    my $z_xenofile = Xeno::Recipe->load_file( File::Spec->catfile( $xeno_dir, 'zlib.pl' ) );
    my $z_dig      = $store->compute_digest(
        name         => 'zlib',
        version      => '1.3.1',
        kind         => 'library',
        xeno_hash    => $z_xenofile->xeno_hash,
        abi          => $abi,
        options      => {},
        dependencies => []
    );
    my $work = $store->prepare_work($z_dig);
    write_bytes( File::Spec->catfile( $work->{stage}, 'ok' ), '1' );
    $store->promote( $work->{stage}, Xeno::Receipt->new( name => 'zlib', version => '1.3.1', abi_key => $abi->abi_key, digest => $z_dig ) );

    # System .pc file for syslib
    write_text File::Spec->catfile( $pc_dir, 'syslib.pc' ), "Name: syslib\nVersion: 2.1.0\nLibs: -lsys\n";
    my $res = Xeno::Resolver->new(
        store      => $store,
        target_abi => $abi,
        host_abi   => $abi,
        no_system  => false,
        xeno_dirs  => [$xeno_dir],
        repo_dir   => '',
        probe_opts => { pkgconfig_dirs => [$pc_dir], cmake_dirs => [], include_dirs => [], lib_dirs => [] }
    );
    my $plan     = $res->plan( 'zlib', 'syslib@^2.0' );
    my ($z_node) = grep { $_->{name} eq 'zlib' } values $plan->{nodes}->%*;
    my ($s_node) = grep { $_->{name} eq 'syslib' } values $plan->{nodes}->%*;
    is $z_node->{action}, 'reuse_store',  'matching store slot reused';
    is $s_node->{action}, 'reuse_system', 'system .pc probe reused';

    # no_system blocks reusing syslib
    my $pure_res = Xeno::Resolver->new(
        store      => $store,
        target_abi => $abi,
        host_abi   => $abi,
        no_system  => true,
        xeno_dirs  => [$xeno_dir],
        repo_dir   => '',
        probe_opts => { pkgconfig_dirs => [$pc_dir], cmake_dirs => [], include_dirs => [], lib_dirs => [] }
    );
    like dies { $pure_res->plan('syslib') }, qr[Could not resolve], 'no_system prevents reusing host system package';

    # Cross-target forbids system-mutating apt::
    my $cross_res = Xeno::Resolver->new( store => $store, target_abi => Xeno::ABI->parse('linux-a64-gnu'), host_abi => $abi );
    like dies { $cross_res->plan('apt::zlib') }, qr[cannot be used for cross-target], 'apt:: rejected for cross-target';
};
#
done_testing;
