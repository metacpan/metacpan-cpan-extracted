#!/usr/bin/env perl
use v5.40;
use File::Spec ();
use File::Temp qw[tempdir];
use Test2::V1 -ipP;
use blib;
use Xeno;
use Xeno::ABI;
use Xeno::Receipt;
use Xeno::Store;
use Xeno::Util qw[ensure_dir write_bytes read_bytes write_text];
#
subtest 'Defaults, layout, and compute_digest determinism' => sub {
    my $tmp = tempdir( CLEANUP => 1 );
    {
        local $ENV{XENO_DATA_HOME} = $tmp;
        my $s = Xeno::Store->new;
        is $s->root_dir, File::Spec->catdir( $tmp, 'store' ), 'root_dir honors XENO_DATA_HOME';
    }
    my $store = Xeno::Store->new( root_dir => File::Spec->catdir( $tmp, 'store' ) );
    my $abi   = Xeno::ABI->parse('linux-x64-gnu-libstdcxx-shared');
    my $d1    = $store->compute_digest(
        name         => 'openssl',
        version      => '3.2.1',
        kind         => 'library',
        xeno_hash    => 'rhash1',
        abi          => $abi,
        options      => { shared => true, threads => true },
        dependencies => [ 'dep_b', 'dep_a' ]
    );
    my $d2 = $store->compute_digest(
        name         => 'openssl',
        version      => '3.2.1',
        kind         => 'library',
        xeno_hash    => 'rhash1',
        abi          => $abi->abi_key,
        options      => { threads => true, shared => true },
        dependencies => [ { digest => 'dep_a' }, { digest => 'dep_b' } ]
    );
    like $d1, qr/\A[0-9a-f]{64}\z/, 'digest is 64-char sha256 hex';
    is $d1, $d2, 'digest is deterministic regardless of key/dep ordering or ABI object vs string';
    my $d3 = $store->compute_digest(
        name         => 'openssl',
        version      => '3.2.1',
        kind         => 'library',
        xeno_hash    => 'rhash1',
        abi          => $abi,
        options      => { shared => false, threads => true },
        dependencies => [ 'dep_a', 'dep_b' ]
    );
    isnt $d1, $d3, 'changing an option changes the digest';
};
subtest 'prepare_work, promote, and ${prefix} relocation' => sub {
    my $tmp        = tempdir( CLEANUP => 1 );
    my $store_path = File::Spec->catdir( $tmp, 'store_a' );
    my $store      = Xeno::Store->new( root_dir => $store_path );
    my $abi        = Xeno::ABI->parse('linux-x64-gnu');
    my $dig        = $store->compute_digest( name => 'zlib', version => '1.3.1', xeno_hash => 'rz1', abi => $abi );
    my $work       = $store->prepare_work($dig);
    ok -d $work->{src} && -d $work->{bld} && -d $work->{stage}, 'work directories created';
    like $work->{root}, qr/\Q@{[ substr($dig, 0, 12) ]}\E\z/, 'work_dir uses short 12-char digest';
    my $inc = File::Spec->catdir( $work->{stage}, 'include' );
    my $lib = File::Spec->catdir( $work->{stage}, 'lib' );
    ensure_dir $inc;
    ensure_dir $lib;
    write_bytes File::Spec->catfile( $inc, 'zlib.h' ), "/* zlib */\n";
    my $draft = Xeno::Receipt->new(
        name         => 'zlib',
        version      => '1.3.1',
        abi_key      => $abi->abi_key,
        digest       => $dig,
        include_dirs => [$inc],
        lib_dirs     => [$lib],
        cflags       => ["-I$inc"],
        libs         => ['z']
    );
    my $promoted = $store->promote( $work->{stage}, $draft );
    isa_ok $promoted, 'Xeno::Receipt';
    is -d $work->{stage},                     F(), 'stage directory moved atomically into store';
    is $store->has_slot( $promoted->prefix ), T(), 'promoted slot exists with receipt';

    # On disk JSON must contain ${prefix}, NOT hardcoded temp or store paths
    my $raw_json = read_bytes( $store->receipt_path( $promoted->prefix ) );
    like $raw_json,   qr[\$\{prefix\}],    'stored receipt uses relocatable ${prefix} token';
    unlike $raw_json, qr[\Q$store_path\E], 'stored receipt does not hardcode store path';

    # Loaded receipt expands ${prefix} to live slot path
    is [ $promoted->include_dirs ], [ File::Spec->catdir( $promoted->prefix, 'include' ) ],        'loaded include_dirs expanded';
    is [ $promoted->cflags ],       [ '-I' . File::Spec->catdir( $promoted->prefix, 'include' ) ], 'loaded cflags expanded';

    # Relocate the entire store directory and verify paths update automatically!
    my $store_b_path = File::Spec->catdir( $tmp, 'store_b' );
    rename $store_path, $store_b_path or die "rename failed: $!";
    my $store_b  = Xeno::Store->new( root_dir => $store_b_path );
    my $reloaded = $store_b->find_by_digest($dig);
    isa_ok $reloaded, 'Xeno::Receipt';
    like( ( $reloaded->include_dirs )[0], qr[\Q$store_b_path\E], 'relocated store resolves paths to new root automatically' );
};
subtest 'Pinning, remove, and mark-and-sweep gc()' => sub {
    my $tmp       = tempdir( CLEANUP => 1 );
    my $store     = Xeno::Store->new( root_dir => File::Spec->catdir( $tmp, 'store' ) );
    my $abi       = Xeno::ABI->parse('linux-x64-gnu');
    my $make_slot = sub ( $name, $ver, $deps = [] ) {
        my $dig  = $store->compute_digest( name => $name, version => $ver, abi => $abi, dependencies => $deps );
        my $work = $store->prepare_work($dig);
        write_bytes File::Spec->catfile( $work->{stage}, 'artifact.bin' ), 'x' x 1024;
        my $r = Xeno::Receipt->new( name => $name, version => $ver, abi_key => $abi->abi_key, digest => $dig, dependencies => $deps );
        return $store->promote( $work->{stage}, $r );
    };
    my $leaf   = $make_slot->( 'zlib',   '1.3.1' );
    my $mid    = $make_slot->( 'libpng', '1.6.40', [ $leaf->digest ] );
    my $app    = $make_slot->( 'myapp',  '1.0.0',  [ $mid->digest ] );
    my $orphan = $make_slot->( 'unused', '0.9.0' );
    my $locked = $make_slot->( 'locked', '2.0.0' );

    # Leave a stale .work directory behind
    my $stale_work = $store->prepare_work( 'deadbeef' x 8 );
    write_bytes( File::Spec->catfile( $stale_work->{src}, 'tmp.o' ), 'y' x 512 );
    $store->pin_root( $app, spec => 'myapp@1.0.0' );
    is( scalar( $store->list_roots ), 1, '1 pinned root' );

    # Dry-run GC keeps app->mid->leaf and locked (via extra_roots), flags orphan + stale work
    my $dry = $store->gc( dry_run => true, extra_roots => [ $locked->digest ] );
    is scalar( $dry->{kept}->@* ),         4,        'dry-run keeps 4 reachable slots';
    is scalar( $dry->{removed}->@* ),      1,        'dry-run flags 1 orphan slot';
    is $dry->{removed}[0]{name},           'unused', 'unused slot flagged';
    is scalar( $dry->{work_removed}->@* ), 1,        'dry-run flags stale work dir';
    ok $dry->{freed_bytes} >= 1536,         'freed_bytes accounts for orphan + stale work';
    ok $store->has_slot( $orphan->prefix ), 'dry-run did not delete orphan';

    # Real GC sweeps orphan and stale work
    my $real = $store->gc( extra_roots => [ $locked->digest ] );
    is $store->has_slot( $orphan->prefix ), F(), 'orphan slot deleted by gc';
    is -d $stale_work->{root},              F(), 'stale work dir deleted by gc';
    is $store->has_slot( $leaf->prefix ),   T(), 'transitive dep kept';
    is $store->has_slot( $locked->prefix ), T(), 'extra_roots slot kept';

    # remove('myapp', gc => true) unpins myapp and sweeps app + mid + leaf
    my $rem = $store->remove( 'myapp', gc => true );
    is scalar( $rem->{unpinned}->@* ),    1,   'myapp unpinned';
    is $store->has_slot( $app->prefix ),  F(), 'app removed';
    is $store->has_slot( $mid->prefix ),  F(), 'mid removed';
    is $store->has_slot( $leaf->prefix ), F(), 'leaf removed';
};
subtest 'Binary bottle cache: push_cache, digest verification, local & file:// fetch_from_cache, and build_plan bypass' => sub {
    my $tmp    = tempdir( CLEANUP => 1 );
    my $rdir   = File::Spec->catdir( $tmp, 'xenofiles' );
    my $sdir1  = File::Spec->catdir( $tmp, 'store1' );
    my $sdir2  = File::Spec->catdir( $tmp, 'store2' );
    my $bcache = File::Spec->catdir( $tmp, 'bincache' );
    ensure_dir($rdir);
    my $builds = 0;
    write_text( File::Spec->catfile( $rdir, 'bottle.pl' ), <<~'PL' );
        use File::Spec::Functions ();
        name 'bottle';
        kind 'header_only';
        add_version '1.0.0' => {};
        on_install sub ($ctx) {
            my $inc = File::Spec::Functions::catdir( $ctx->stage_dir, 'include' );
            Xeno::Util::ensure_dir($inc);
            Xeno::Util::write_text( File::Spec::Functions::catfile( $inc, 'bottle.h' ), "#define BOTTLE 1\n" );
        };
        PL
    my $abi    = Xeno::ABI->host_abi;
    my $store1 = Xeno::Store->new( root_dir => $sdir1 );
    my $x1     = Xeno->new( store => $store1, target_abi => $abi, host_abi => $abi, xeno_dirs => [$rdir], repo_dir => '', no_system => true );
    my $r1     = $x1->install('bottle');
    my $pushed = $store1->push_cache( $r1, $bcache );
    ok -f $pushed,          'push_cache created binary bottle tarball';
    ok -f "$pushed.sha256", 'push_cache wrote .sha256 sidecar';

    # Store 2 has binary_caches configured, and xenofile build hook fails if executed!
    write_text( File::Spec->catfile( $rdir, 'bottle.pl' ), <<~'PL' );
        name 'bottle';
        kind 'header_only';
        add_version '1.0.0' => {};
        on_install sub ($ctx) { die "MUST_NOT_REBUILD_FROM_SOURCE\n"; };
        PL

    # Keep original digest so bottle matches: compute using original xeno_hash by testing build_plan with original xenofile
    # Instead, let's make bottle2 whose on_install checks an env var or counter:
    write_text( File::Spec->catfile( $rdir, 'bottle2.pl' ), <<~'PL' );
        use File::Spec::Functions ();
        name 'bottle2';
        kind 'header_only';
        add_version '1.0.0' => {};
        on_install sub ($ctx) {
            die "BLOCKED" if $ENV{XENO_BLOCK_SOURCE_BUILD};
            my $inc = File::Spec::Functions::catdir( $ctx->stage_dir, 'include' );
            Xeno::Util::ensure_dir($inc);
            Xeno::Util::write_text( File::Spec::Functions::catfile( $inc, 'bottle2.h' ), "#define BOTTLE2 1\n" );
        };
        PL
    my $r2 = $x1->install('bottle2');
    $store1->push_cache( $r2, $bcache );
    my $store2 = Xeno::Store->new( root_dir => $sdir2, binary_caches => [$bcache] );
    my $res2 = Xeno::Resolver->new( store => $store2, target_abi => $abi, host_abi => $abi, xeno_dirs => [$rdir], repo_dir => '', no_system => true );
    my $bld2 = Xeno::Build->new( store => $store2 );
    my @events;
    {
        local $ENV{XENO_BLOCK_SOURCE_BUILD} = 1;
        my $built2 = $bld2->build_plan( $res2->plan('bottle2'), on_event => sub ( $ev, $n, $det ) { push @events, "$ev:$det" } );
        my $got    = $built2->{roots}[0];
        is $got->digest, $r2->digest, 'store2 imported matching digest from binary cache without rebuilding';
        ok -f File::Spec->catfile( $got->prefix, 'include', 'bottle2.h' ), 'imported bottle header relocated cleanly';
        ok( ( grep { $_ eq 'pass:binary-cache' } @events ), 'build_plan emitted pass:binary-cache event' );
    }

    # file:// URL binary cache lookup + tampered digest rejection
    ( my $cache_uri = File::Spec->rel2abs($bcache) ) =~ s{\\}{/}g;
    $cache_uri = $cache_uri =~ m{\A/} ? "file://$cache_uri" : "file:///$cache_uri";
    my $store3 = Xeno::Store->new( root_dir => File::Spec->catdir( $tmp, 'store3' ), binary_caches => [$cache_uri] );
    my $got3   = $store3->fetch_from_cache( name => 'bottle2', version => '1.0.0', abi_key => $r2->abi_key, digest => $r2->digest, pin => true );
    is $got3->digest, $r2->digest, 'file:// URL binary cache fetched and verified .sha256';
    is $store3->fetch_from_cache( name => 'bottle2', version => '1.0.0', abi_key => $r2->abi_key, digest => ( 'f' x 64 ) ), undef,
        'mismatched digest rejected safely';
};
#
done_testing;
