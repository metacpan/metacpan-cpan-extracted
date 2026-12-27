use v5.40;
use Archive::Tar;
use Digest::SHA qw[sha256_hex];
use File::Spec  ();
use File::Temp  qw[tempdir];
use Test2::V1 -ipP;
use blib;
use Xeno;
use Xeno::ABI;
use Xeno::Build;
use Xeno::Fetch;
use Xeno::Receipt;
use Xeno::Recipe;
use Xeno::Repo;
use Xeno::Resolver;
use Xeno::Store;
use Xeno::Util qw[ensure_dir write_text write_bytes read_bytes read_text];
#
my sub file_uri ($path) {
    ( my $u = File::Spec->rel2abs($path) ) =~ s{\\}{/}g;
    return $u =~ m{\A/} ? "file://$u" : "file:///$u";
}
#
#
subtest 'Sharding, repository lookup, and dist:: isolation' => sub {
    is Xeno::Recipe->shard_for('zlib'),    'z', 'letter shard';
    is Xeno::Recipe->shard_for('7zip'),    '7', 'digit shard';
    is Xeno::Recipe->shard_for('_custom'), '_', 'punctuation shard';
    like dies { Xeno::Recipe->shard_for('../evil') }, qr[Unsafe], 'path traversal rejected';
    my $tmp      = tempdir( CLEANUP => 1 );
    my $dist_dir = File::Spec->catdir( $tmp, 'mydist' );
    my $repo_dir = File::Spec->catdir( $tmp, 'repo' );
    my $ov_dir   = File::Spec->catdir( $tmp, 'override' );
    ensure_dir File::Spec->catdir( $dist_dir, 'xenofiles', 'z' );
    ensure_dir File::Spec->catdir( $repo_dir, 'xenofiles', 'z' );
    ensure_dir $ov_dir;
    my $dist_z = File::Spec->catfile( $dist_dir, 'xenofiles', 'z', 'zlib.pl' );
    my $repo_z = File::Spec->catfile( $repo_dir, 'xenofiles', 'z', 'zlib.pl' );
    my $repo_c = File::Spec->catfile( $repo_dir, 'xenofiles', 'c', 'curl.pl' );
    my $ov_z   = File::Spec->catfile( $ov_dir, 'zlib.pl' );
    write_text $dist_z, "name 'zlib';\n";
    write_text $repo_z, "name 'zlib';\n";
    ensure_dir File::Spec->catdir( $repo_dir, 'xenofiles', 'c' );
    write_text $repo_c, "name 'curl';\n";
    write_text $ov_z,   "name 'zlib';\n";
    is Xeno::Recipe->find_xenofile( 'zlib', xeno_dirs => [$ov_dir], repo_dir  => $repo_dir ),   $ov_z,   'local override takes precedence over repo';
    is Xeno::Recipe->find_xenofile( 'curl', xeno_dirs => [$ov_dir], repo_dir  => $repo_dir ),   $repo_c, 'falls back to sharded repo';
    is Xeno::Recipe->find_xenofile( 'zlib', dist      => true,      dist_dirs => [$dist_dir] ), $dist_z, 'dist => true resolves inside dist_dirs';
    is Xeno::Recipe->find_xenofile( 'curl', dist      => true,      dist_dirs => [$dist_dir] ), U(), 'dist => true never falls back to external repo';
};
subtest 'Isolated DSL loading, GitHub sugar, options, and lazy evaluation' => sub {
    my $tmp   = tempdir( CLEANUP => 1 );
    my $rfile = File::Spec->catfile( $tmp, 'libsdl3.pl' );
    my $body  = <<~'END_RECIPE';
        name        'libsdl3';
        description 'Simple DirectMedia Layer';
        license     'zlib';
        github      'libsdl-org/SDL';
        driver      'cmake';

        add_configs shared  => { type => 'bool',     default => true };
        add_configs wayland => { type => 'tristate', default => 'auto' };
        add_configs backend => { type => 'enum',     values  => [qw/auto x11 wayland/], default => 'auto' };
        add_configs sdk_dir => { type => 'path',     default => undef };

        add_version '3.4.20' => [
            sub ($ctx) {
                return $ctx->is_plat('windows')
                    ? { github_release => 'SDL3-devel-3.4.20-VC.zip', release_tag => 'release-3.4.20', sha256 => 'winsha' }
                    : undef;
            },
            { github_archive => 'release-3.4.20', sha256 => 'srcsha', strip_components => 1 },
        ];
        add_version '3.2.0' => { github_archive => 'release-3.2.0', sha256 => 'oldsha' };

        add_tool_deps 'cmake@>=3.25';
        add_tool_deps 'ninja', when => { plat => 'windows' };
        add_deps 'wayland@>=1.20', when => sub ($ctx) {
            $ctx->is_plat('linux') && $ctx->option('wayland') ne 'off';
        };

        on_load sub ($ctx) {
            if ( $ctx->is_plat('macosx') ) {
                $ctx->add_frameworks('Cocoa', 'Metal');
            }
            if ( !$ctx->is_shared ) {
                $ctx->add_defines('SDL_STATIC');
            }
        };

        my $built = 0;
        on_install sub ($ctx) { $built++ };
        on_test sub ($ctx) { $built++ };
        END_RECIPE
    write_text( $rfile, $body );
    my $xenofile = Xeno::Recipe->load_file($rfile);
    isa_ok $xenofile, 'Xeno::Recipe';
    is $xenofile->name,                   'libsdl3',                               'name parsed';
    is $xenofile->xeno_hash,              sha256_hex($body),                       'xeno_hash matches SHA-256 of file';
    is $xenofile->homepage,               'https://github.com/libsdl-org/SDL',     'github sugar defaulted homepage';
    is $xenofile->git_url,                'https://github.com/libsdl-org/SDL.git', 'github sugar defaulted git_url';
    is [ $xenofile->available_versions ], [ '3.4.20', '3.2.0' ],                   'versions recorded';

    # Unknown option / bad enum / bad bool fail fast
    like dies { $xenofile->coerce_options( { bogus   => 1 } ) },          qr[Unknown option],  'unknown option rejected';
    like dies { $xenofile->coerce_options( { backend => 'directfb' } ) }, qr[Invalid value],   'invalid enum rejected';
    like dies { $xenofile->coerce_options( { shared  => 'maybe' } ) },    qr[Invalid boolean], 'invalid bool rejected';

    # Evaluate on Linux arm64 cross-target (from any host OS!)
    my $host_x64  = Xeno::ABI->parse('linux-x64-gnu');
    my $linux_a64 = Xeno::ABI->parse('linux-a64-gnu');
    my $lin_plan
        = $xenofile->evaluate( $linux_a64, host_abi => $host_x64, constraint => '^3.2', options => { wayland => true, backend => 'wayland' } );
    is $lin_plan->{version},                   '3.4.20', 'selected highest matching version';
    is $lin_plan->{options}{wayland},          'on',     'tristate true coerced to on';
    is $lin_plan->{explicit_options}{wayland}, T(),      'explicit_options tracks user-provided keys';
    is $lin_plan->{explicit_options}{shared},  F(),      'default-filled options are not marked explicit';
    ok $lin_plan->{context}->is_cross, 'context detects cross-compilation cleanly';
    is [ map {"$_"} $lin_plan->{requires}->@* ],      ['wayland@>=1.20'], 'when callback matched linux + wayland';
    is [ map {"$_"} $lin_plan->{requires_tool}->@* ], ['cmake@>=3.25'],   'ninja skipped on non-windows';
    is $lin_plan->{sources},
        [ { url => 'https://github.com/libsdl-org/SDL/archive/refs/tags/release-3.4.20.tar.gz', sha256 => 'srcsha', strip_components => 1 } ],
        'linux skipped windows prebuilt and expanded github_archive';

    # Evaluate on Windows static target
    my $win_static = Xeno::ABI->parse('windows-x64-msvc-msvc-static');
    my $win_plan   = $xenofile->evaluate( $win_static, options => { shared => 'no' } );
    is [ map {"$_"} $win_plan->{requires}->@* ],      [],                          'wayland skipped on windows';
    is [ map {"$_"} $win_plan->{requires_tool}->@* ], [ 'cmake@>=3.25', 'ninja' ], 'ninja included for windows';
    is $win_plan->{defines},                          ['SDL_STATIC'],              'on_load hook injected SDL_STATIC for static build';
    is $win_plan->{sources}[0]{url}, 'https://github.com/libsdl-org/SDL/releases/download/release-3.4.20/SDL3-devel-3.4.20-VC.zip',
        'windows resolved github_release candidate first';

    # Git ref version evaluation
    my $git_plan = $xenofile->evaluate( $linux_a64, constraint => '#main' );
    is $git_plan->{sources}, [ { git_url => 'https://github.com/libsdl-org/SDL.git', ref => 'main' } ], '#ref resolves git_url';
};
subtest 'Repo xenofile.pl discovery in list_names and load_from_dirs' => sub {
    my $tmp = tempdir( CLEANUP => 1 );
    my $rd  = File::Spec->catdir( $tmp, 'xenofiles' );

    # Canonical sharded package-dir xenofile.pl (omits name => derives from parent dir)
    my $em_dir = File::Spec->catdir( $rd, 'e', 'emscripten' );
    ensure_dir($em_dir);
    write_text( File::Spec->catfile( $em_dir, 'xenofile.pl' ), "kind 'toolchain';\nadd_version '1.0.0' => {};\n" );

    # Sharded package-dir <pkg>.pl
    my $foo_dir = File::Spec->catdir( $rd, 'f', 'foo' );
    ensure_dir($foo_dir);
    write_text( File::Spec->catfile( $foo_dir, 'foo.pl' ), "add_version '2.0.0' => {};\n" );

    # Unsharded package-dir xenofile.pl (must index 'bar', never 'xenofile')
    my $bar_dir = File::Spec->catdir( $rd, 'bar' );
    ensure_dir($bar_dir);
    write_text( File::Spec->catfile( $bar_dir, 'xenofile.pl' ), "add_version '0.5.0' => {};\n" );
    my $repo  = Xeno::Repo->new( cache_dir => $tmp, local_dirs => [$rd], repos => [], offline => 1 );
    my @names = $repo->list_names;
    is \@names, [qw(bar emscripten foo)], 'list_names discovers sharded and unsharded xenofile.pl without indexing xenofile';
    my $rec_em = $repo->load_from_dirs( 'emscripten', $rd );
    isa_ok $rec_em, 'Xeno::Recipe';
    is $rec_em->name, 'emscripten', 'xenofile.pl derives default name from parent directory';
    my $rec_foo = $repo->load_from_dirs( 'foo', $rd );
    isa_ok $rec_foo, 'Xeno::Recipe';
    is $rec_foo->name, 'foo', 'load_from_dirs loads <shard>/<pkg>/<pkg>.pl';
};
subtest 'add_versionfiles, dynamic URL version transform, and gated add_urls/add_versions' => sub {
    my $tmp     = tempdir( CLEANUP => 1 );
    my $pkg_dir = File::Spec->catdir( $tmp, 'xenofiles', 'g', 'gatedpkg' );
    ensure_dir($pkg_dir);
    write_text( File::Spec->catfile( $pkg_dir, 'versions.txt' ), <<~'TXT' );
        # Comment and blank lines should be ignored

        1.2.3 1111111111111111111111111111111111111111111111111111111111111111
        1.2.4 2222222222222222222222222222222222222222222222222222222222222222
        TXT
    write_text( File::Spec->catfile( $pkg_dir, 'xenofile.pl' ), <<~'PL' );
        add_urls 'https://example.invalid/pkg-$(version)-linux.tar.gz',
            when    => { plat => 'linux', arch => 'x64' },
            version => sub ( $v, $ctx ) { $v =~ s/\./_/gr };

        add_versionfiles 'versions.txt';

        add_versions '2.0.0' => {
            url    => 'https://example.invalid/pkg-$(version)-win.zip',
            sha256 => '3333333333333333333333333333333333333333333333333333333333333333',
        }, when => { plat => 'windows', host => 'windows' };
        PL
    my $xenofile  = Xeno::Recipe->load_file( File::Spec->catfile( $pkg_dir, 'xenofile.pl' ) );
    my $linux_x64 = Xeno::ABI->parse('linux-x64-gnu');
    my $linux_a64 = Xeno::ABI->parse('linux-a64-gnu');
    my $win_x64   = Xeno::ABI->parse('windows-x64-msvc');

    # Linux x64 target: gets 1.2.4 from versions.txt with underscore transform; 2.0.0 is gated to windows
    my $l_ctx = Xeno::Recipe::Context->new( xenofile => $xenofile, abi => $linux_x64, host_abi => $linux_x64 );
    is [ $xenofile->matching_versions( undef, $l_ctx ) ], [ '1.2.4', '1.2.3' ], 'linux-x64 sees only versions.txt entries';
    my $l_eval = $xenofile->evaluate( $linux_x64, host_abi => $linux_x64 );
    is $l_eval->{version},         '1.2.4',                                          'latest matching linux version selected';
    is $l_eval->{sources}[0]{url}, 'https://example.invalid/pkg-1_2_4-linux.tar.gz', 'version => sub transformed $(version)';

    # Windows host + target: versions.txt URLs are gated to linux-x64, so 2.0.0 wins
    my $w_ctx = Xeno::Recipe::Context->new( xenofile => $xenofile, abi => $win_x64, host_abi => $win_x64 );
    is [ $xenofile->matching_versions( undef, $w_ctx ) ], ['2.0.0'], 'windows sees only windows-gated version';
    my $w_eval = $xenofile->evaluate( $win_x64, host_abi => $win_x64 );
    is $w_eval->{sources}[0]{url}, 'https://example.invalid/pkg-2.0.0-win.zip', 'windows URL selected and expanded';

    # Windows target evaluated from Linux host: 2.0.0 has host => 'windows' so nothing matches
    my $cross_w_ctx = Xeno::Recipe::Context->new( xenofile => $xenofile, abi => $win_x64, host_abi => $linux_x64 );
    is [ $xenofile->matching_versions( undef, $cross_w_ctx ) ], [], 'host gate excludes windows-host version from linux host';

    # Linux a64 target: all URLs gated out
    my $a_ctx = Xeno::Recipe::Context->new( xenofile => $xenofile, abi => $linux_a64, host_abi => $linux_x64 );
    is [ $xenofile->matching_versions( undef, $a_ctx ) ], [], 'linux-a64 has no matching gated versions';
};
subtest 'Recipe-relative add_patches, copy_port, asset_path, and patch hash invalidation' => sub {
    my $tmp       = tempdir( CLEANUP => 1 );
    my $src_cache = File::Spec->catdir( $tmp,     'archives' );
    my $pkg_dir   = File::Spec->catdir( $tmp,     'xenofiles', 'p', 'patchpkg' );
    my $patch_dir = File::Spec->catdir( $pkg_dir, 'patches' );
    my $port_dir  = File::Spec->catdir( $pkg_dir, 'port' );
    my $store_dir = File::Spec->catdir( $tmp,     'store' );
    ensure_dir($_) for ( $src_cache, $patch_dir, $port_dir );
    my $tgz = File::Spec->catfile( $src_cache, 'patchpkg-1.0.0.tar.gz' );
    my $tar = Archive::Tar->new;
    $tar->add_data( 'patchpkg-1.0.0/hello.txt', "original\n" );
    $tar->write( $tgz, Archive::Tar::COMPRESS_GZIP() );
    my $tgz_sha    = sha256_hex( read_bytes($tgz) );
    my $tgz_uri    = file_uri($tgz);
    my $patch_file = File::Spec->catfile( $patch_dir, '01-fix.patch' );
    write_bytes( $patch_file, <<~'DIFF' );
        --- a/hello.txt
        +++ b/hello.txt
        @@ -1 +1 @@
        -original
        +patched
        DIFF
    write_text( File::Spec->catfile( $port_dir, 'port_header.h' ), "#define FROM_PORT 1\n" );
    my $xenofile = File::Spec->catfile( $pkg_dir, 'xenofile.pl' );
    write_text( $xenofile, <<~"PL" );
        kind 'header_only';
        add_version '1.0.0' => { url => '$tgz_uri', sha256 => '$tgz_sha', strip_components => 1 };
        add_patches '*', 'patches/*.patch';

        on_install sub (\$ctx) {
            die 'missing xeno_dir' unless defined \$ctx->xeno_dir && -d \$ctx->xeno_dir;
            die 'missing asset_path' unless -f \$ctx->asset_path('port_header.h');
            my \$inc = File::Spec::Functions::catdir( \$ctx->stage_dir, 'include' );
            Xeno::Util::ensure_dir(\$inc);
            Xeno::Util::write_bytes(
                File::Spec::Functions::catfile( \$inc, 'hello.txt' ),
                Xeno::Util::read_bytes( File::Spec::Functions::catfile( \$ctx->src_dir, 'hello.txt' ) )
            );
            \$ctx->copy_port( 'port', \$inc );
        };
        PL
    my $txt = "use File::Spec::Functions ();\n" . read_text($xenofile);
    write_text( $xenofile, $txt );
    my $abi     = Xeno::ABI->host_abi;
    my $store   = Xeno::Store->new( root_dir     => $store_dir );
    my $fetcher = Xeno::Fetch->new( download_dir => File::Spec->catdir( $tmp, 'dl' ), offline => true );
    my $res     = Xeno::Resolver->new(
        store      => $store,
        target_abi => $abi,
        host_abi   => $abi,
        no_system  => true,
        xeno_dirs  => [ File::Spec->catdir( $tmp, 'xenofiles' ) ],
        repo_dir   => ''
    );
    my $builder = Xeno::Build->new( store => $store, fetcher => $fetcher );
    my $plan1   = $res->plan('patchpkg');
    my $built1  = $builder->build_plan($plan1);
    my $r1      = $built1->{roots}[0];
    is read_bytes( File::Spec->catfile( $r1->prefix, 'include', 'hello.txt' ) ),     "patched\n",             'xenofile-relative patch glob applied';
    is read_bytes( File::Spec->catfile( $r1->prefix, 'include', 'port_header.h' ) ), "#define FROM_PORT 1\n", 'copy_port copied port asset';

    # Editing patch content changes effective xeno_hash and invalidates cached slot
    write_bytes( $patch_file, <<~'DIFF' );
        --- a/hello.txt
        +++ b/hello.txt
        @@ -1 +1 @@
        -original
        +patched_v2
        DIFF
    my $plan2 = $res->plan('patchpkg');
    is $plan2->{nodes}{ $plan2->{roots}[0] }{action},   'build',     'modified xenofile-relative patch invalidates store cache';
    isnt $plan2->{nodes}{ $plan2->{roots}[0] }{digest}, $r1->digest, 'digest changed after patch edit';

    # Missing patch reports real xenofile name
    write_text( File::Spec->catfile( $pkg_dir, 'badpatch.pl' ),
        "name 'badpatch';\nadd_version '1.0' => {};\nadd_patches '*', 'patches/missing.patch';\n" );
    my $bad_r = Xeno::Recipe->load_file( File::Spec->catfile( $pkg_dir, 'badpatch.pl' ) );
    like dies { $bad_r->evaluate($abi) }, qr/\(xenofile 'badpatch'\)/, 'missing patch error names the xenofile';
};
subtest 'mark_as_pathenv, list add_env, Build::Context parity, and Store ${prefix} relocation' => sub {
    my $tmp  = tempdir( CLEANUP => 1 );
    my $rdir = File::Spec->catdir( $tmp, 'xenofiles' );
    my $sdir = File::Spec->catdir( $tmp, 'store' );
    ensure_dir($rdir);
    write_text( File::Spec->catfile( $rdir, 'emfake.pl' ), <<~'PL' );
        use File::Spec::Functions ();
        name 'emfake';
        kind 'toolchain';
        add_version '1.0.0' => {};

        on_load sub ($ctx) {
            $ctx->add_env( 'PATH',        'upstream/emscripten' );
            $ctx->add_env( 'PATH',        '.' );
            $ctx->add_env( 'EMSDK',       '.' );
            $ctx->add_env( 'LITERAL_DOT', '.' );
            $ctx->mark_as_pathenv( 'EMSDK', 'EMSDK_NODE' );
        };

        on_install sub ($ctx) {
            my $em   = File::Spec::Functions::catdir( $ctx->stage_dir, 'upstream', 'emscripten' );
            my $nbin = File::Spec::Functions::catdir( $ctx->stage_dir, 'node', 'v20', 'bin' );
            Xeno::Util::ensure_dir($em);
            Xeno::Util::ensure_dir($nbin);
            $ctx->add_bin_dirs($em);
            $ctx->add_env( 'PATH',       'node/v20/bin' );
            $ctx->add_env( 'EMSDK_NODE', 'node/v20/bin/node' );
            $ctx->add_links('emrt');
        };

        on_test sub ($ctx) {
            my $want_node = File::Spec::Functions::catdir( $ctx->stage_dir, 'node', 'v20', 'bin', 'node' );
            die "EMSDK mismatch in on_test: "       . ( $ctx->env->{EMSDK}       // 'undef' ) unless ( $ctx->env->{EMSDK}       // '' ) eq $ctx->stage_dir;
            die "EMSDK_NODE mismatch in on_test: "  . ( $ctx->env->{EMSDK_NODE}  // 'undef' ) unless ( $ctx->env->{EMSDK_NODE}  // '' ) eq $want_node;
            die "LITERAL_DOT mismatch in on_test: " . ( $ctx->env->{LITERAL_DOT} // 'undef' ) unless ( $ctx->env->{LITERAL_DOT} // '' ) eq '.';
        };
        PL
    my $abi       = Xeno::ABI->host_abi;
    my $store     = Xeno::Store->new( root_dir => $sdir );
    my $xeno      = Xeno->new( store => $store, target_abi => $abi, host_abi => $abi, xeno_dirs => [$rdir], repo_dir => '', no_system => true );
    my $r         = $xeno->install('emfake');
    my $slot      = $r->prefix;
    my $want_em   = File::Spec->catdir( $slot, 'upstream', 'emscripten' );
    my $want_node = File::Spec->catdir( $slot, 'node',     'v20', 'bin', 'node' );
    my $want_nbin = File::Spec->catdir( $slot, 'node',     'v20', 'bin' );
    is $r->env_var('EMSDK'),       $slot,                           'marked scalar EMSDK resolved relative to final store slot';
    is $r->env_var('EMSDK_NODE'),  $want_node,                      'marked scalar EMSDK_NODE added in on_install resolved relative to slot';
    is $r->env_var('LITERAL_DOT'), '.',                             'unmarked scalar LITERAL_DOT preserved literally';
    is $r->env_var('PATH'),        [ $want_em, $slot, $want_nbin ], 'multiple add_env(PATH, ...) calls accumulated in order';
    is [ $r->libs ],               ['emrt'],                        'Build::Context::add_links recorded library stem';
    my $raw_receipt = read_text( $store->receipt_path($slot) );
    like $raw_receipt, qr/"EMSDK"\s*:\s*"\$\{prefix\}"/,                'receipt.json stores relocatable ${prefix} for EMSDK';
    like $raw_receipt, qr/"EMSDK_NODE"\s*:\s*"\$\{prefix\}[\\\/]+node/, 'receipt.json stores relocatable ${prefix} for EMSDK_NODE';
    my $merged_env = $r->build_env( { PATH => '/sys/bin' } );
    is $merged_env->{EMSDK},      $slot,      'build_env sets scalar EMSDK';
    is $merged_env->{EMSDK_NODE}, $want_node, 'build_env sets scalar EMSDK_NODE';
    like $merged_env->{PATH}, qr/\A\Q$want_em\E/, 'build_env prepends upstream/emscripten to PATH';
};
subtest 'on_component dynamic configuration and slice projection' => sub {
    my $tmp  = tempdir( CLEANUP => 1 );
    my $rdir = File::Spec->catdir( $tmp, 'xenofiles' );
    my $sdir = File::Spec->catdir( $tmp, 'store' );
    ensure_dir($rdir);
    write_text( File::Spec->catfile( $rdir, 'comppkg.pl' ), <<~'PL' );
        name 'comppkg';
        kind 'header_only';
        add_version '1.0.0' => {};
        add_component 'core' => ( links => ['compcore'], defines => ['COMP_CORE=1'] );
        on_component 'extra' => sub ( $ctx, $comp ) {
            push $comp->{links}->@*,    'compextra';
            push $comp->{defines}->@*,  'COMP_EXTRA=1';
            push $comp->{requires}->@*, 'core';
        };
        PL
    my $abi  = Xeno::ABI->host_abi;
    my $xeno = Xeno->new(
        store      => Xeno::Store->new( root_dir => $sdir ),
        target_abi => $abi,
        host_abi   => $abi,
        xeno_dirs  => [$rdir],
        repo_dir   => '',
        no_system  => true
    );
    my $r = $xeno->install('comppkg/extra');
    is [ $r->libs ],              [ 'compextra',    'compcore' ],    'on_component links + requires topological order preserved';
    is [ $r->defines ],           [ 'COMP_EXTRA=1', 'COMP_CORE=1' ], 'on_component defines projected';
    is [ $r->active_components ], [ 'core',         'extra' ],       'active_components tracked transitive component closure';
};
subtest 'on_check failure, fallback rescue, and info() non-execution' => sub {
    my $tmp  = tempdir( CLEANUP => 1 );
    my $rdir = File::Spec->catdir( $tmp, 'xenofiles' );
    my $sdir = File::Spec->catdir( $tmp, 'store' );
    ensure_dir($rdir);
    write_text( File::Spec->catfile( $rdir, 'chkpkg.pl' ), <<~'PL' );
        name 'chkpkg';
        add_version '1.0.0' => {};
        on_check sub ($ctx) {
            die "unsupported combo for chkpkg\n" if $ctx->is_plat('linux');
        };
        PL
    my $linux = Xeno::ABI->parse('linux-x64-gnu');
    my $store = Xeno::Store->new( root_dir => $sdir );
    my $res
        = Xeno::Resolver->new( store => $store, target_abi => $linux, host_abi => $linux, xeno_dirs => [$rdir], repo_dir => '', no_system => true );
    my $info = $res->info('chkpkg');
    is $info->{version}, '1.0.0', 'info() does not fail on on_check';
    like dies { $res->plan('chkpkg') }, qr[Cannot build 'chkpkg'.*unsupported combo]s, 'plan() enforces on_check and surfaces its reason';

    # When a fallback provider can satisfy the package, on_check rescues via fallback
    my $mock_fb = bless {}, 'MockFallbackProv';
    {
        no warnings 'once';
        *MockFallbackProv::supports_os        = sub {1};
        *MockFallbackProv::available          = sub {1};
        *MockFallbackProv::is_system_mutating = sub {0};
        *MockFallbackProv::supports_cross     = sub {1};
        *MockFallbackProv::info               = sub ( $self, $spec, %o ) {
            return Xeno::Receipt->new( name => $spec->name, version => '1.0.0', kind => 'library', source => 'sandbox', provider => 'mockfb' );
        };
    }
    my $res_fb = Xeno::Resolver->new(
        store              => $store,
        target_abi         => $linux,
        host_abi           => $linux,
        xeno_dirs          => [$rdir],
        repo_dir           => '',
        no_system          => true,
        fallback_providers => ['mockfb'],
        providers_map      => { mockfb => $mock_fb }
    );
    my $fb_plan = $res_fb->plan('chkpkg');
    my $fb_node = $fb_plan->{nodes}{ $fb_plan->{roots}[0] };
    is $fb_node->{action},   'provider_install', 'on_check failure fell back to prebuilt provider';
    is $fb_node->{provider}, 'mockfb',           'fallback provider selected';
};
subtest 'on_fetch custom discovery honors version constraints, no_system, xeno::, and cross isolation' => sub {
    my $tmp  = tempdir( CLEANUP => 1 );
    my $rdir = File::Spec->catdir( $tmp, 'xenofiles' );
    my $sdir = File::Spec->catdir( $tmp, 'store' );
    ensure_dir($rdir);
    write_text( File::Spec->catfile( $rdir, 'fetchpkg.pl' ), <<~'PL' );
        name 'fetchpkg';
        add_version '4.0.0' => {};
        on_fetch sub ( $ctx, $opt ) {
            return {
                version     => '4.2.0',
                includedirs => ['/opt/fetchpkg/include'],
                linkdirs    => ['/opt/fetchpkg/lib'],
                links       => ['fetchpkg']
            };
        };
        PL
    my $host  = Xeno::ABI->parse('linux-x64-gnu');
    my $cross = Xeno::ABI->parse('linux-a64-gnu');
    my $store = Xeno::Store->new( root_dir => $sdir );
    my $res   = Xeno::Resolver->new(
        store      => $store,
        target_abi => $host,
        host_abi   => $host,
        xeno_dirs  => [$rdir],
        repo_dir   => '',
        no_system  => false,
        probe_opts => { pkgconfig_dirs => [], cmake_dirs => [], include_dirs => [], lib_dirs => [] }
    );
    my $p_hit = $res->plan('fetchpkg@^4.0');
    my $n_hit = $p_hit->{nodes}{ $p_hit->{roots}[0] };
    is $n_hit->{action},                    'reuse_system',            'on_fetch satisfied host probe';
    is $n_hit->{version},                   '4.2.0',                   'on_fetch version recorded';
    is [ $n_hit->{receipt}->include_dirs ], ['/opt/fetchpkg/include'], 'on_fetch includedirs mapped to Receipt';
    is [ $n_hit->{receipt}->libs ],         ['fetchpkg'],              'on_fetch links mapped to Receipt';

    # Incompatible constraint falls through to build
    my $p_miss = $res->plan('fetchpkg@<4.2.0');
    is $p_miss->{nodes}{ $p_miss->{roots}[0] }{action}, 'build', 'incompatible on_fetch version falls through to build';

    # Explicit xeno:: bypasses on_fetch
    my $p_explicit = $res->plan('xeno::fetchpkg@^4.0');
    is $p_explicit->{nodes}{ $p_explicit->{roots}[0] }{action}, 'build', 'xeno:: bypasses on_fetch';

    # no_system bypasses on_fetch
    my $res_nosys
        = Xeno::Resolver->new( store => $store, target_abi => $host, host_abi => $host, xeno_dirs => [$rdir], repo_dir => '', no_system => true );
    is $res_nosys->plan('fetchpkg@^4.0')->{nodes}{ $res_nosys->plan('fetchpkg@^4.0')->{roots}[0] }{action}, 'build', 'no_system bypasses on_fetch';

    # Cross-target without sysroot bypasses on_fetch
    my $res_cross = Xeno::Resolver->new(
        store      => $store,
        target_abi => $cross,
        host_abi   => $host,
        xeno_dirs  => [$rdir],
        repo_dir   => '',
        no_system  => false,
        probe_opts => { pkgconfig_dirs => [], cmake_dirs => [], include_dirs => [], lib_dirs => [] }
    );
    my $p_cross = $res_cross->plan('fetchpkg@^4.0');
    is $p_cross->{nodes}{ $p_cross->{roots}[0] }{action}, 'build', 'cross-target without sysroot skips host on_fetch';
};
#
done_testing;
