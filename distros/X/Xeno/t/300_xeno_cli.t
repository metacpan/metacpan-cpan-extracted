use v5.40;
use File::Spec;
use File::Temp qw[tempdir];
use Test2::V1 -ipP;
use blib;
use Xeno;
use Xeno::CLI;
use Xeno::Store;
use Xeno::Util qw[ensure_dir write_text write_bytes];
#
my $tmp       = tempdir( CLEANUP => 1 );
my $xeno_dir  = File::Spec->catdir( $tmp, 'xenofiles' );
my $cache_dir = File::Spec->catdir( $tmp, 'cache' );
ensure_dir( File::Spec->catdir( $xeno_dir, 'z' ) );
write_text( File::Spec->catfile( $xeno_dir, 'z', 'zlib.pl' ), <<~'END' );
        use File::Spec::Functions ();
        name 'zlib';
        description 'zlib compression library';
        add_version '1.3.1' => {};
        on_install sub ($ctx) {
            my $inc = File::Spec::Functions::catdir( $ctx->stage_dir, 'include' );
            my $lib = File::Spec::Functions::catdir( $ctx->stage_dir, 'lib' );
            Xeno::Util::ensure_dir($inc);
            Xeno::Util::ensure_dir($lib);
            Xeno::Util::write_text( File::Spec::Functions::catfile( $inc, 'zlib.h' ), "/* zlib */\n" );
            my $lname = $ctx->is_windows && !$ctx->is_mingw ? 'zlib.lib' : 'libz.a';
            Xeno::Util::write_bytes( File::Spec::Functions::catfile( $lib, $lname ), 'Z' );
        }
        END
local $ENV{XENO_CACHE} = $cache_dir;
my $repo  = Xeno::Repo->new( cache_dir => $cache_dir, local_dirs => [$xeno_dir], repos => [], offline => 1 );
my $store = Xeno::Store->new( root_dir => File::Spec->catdir( $tmp, 'store' ) );
my $xeno  = Xeno->new(
    store      => $store,
    target_abi => Xeno::ABI->host_abi,
    host_abi   => Xeno::ABI->host_abi,
    no_system  => true,
    xeno_dirs  => [$xeno_dir],
    repo_dir   => '',
    repo       => $repo
);
my $out = '';
my $err = '';
open my $out_fh, '>', \$out;
open my $err_fh, '>', \$err;
my $cli = Xeno::CLI->new( stdout => $out_fh, stderr => $err_fh, xeno => $xeno );
sub reset_out { seek( $out_fh, 0, 0 ); truncate( $out_fh, 0 ); $out = '' }
sub reset_err { seek( $err_fh, 0, 0 ); truncate( $err_fh, 0 ); $err = '' }
#
subtest 'help, version, providers, and unknown command' => sub {
    #
    my $cli = Xeno::CLI->new( stdout => $out_fh, stderr => $err_fh );
    #
    is $cli->run('--help'), 0, 'xeno --help exit 0';
    like $out, qr[Usage: xeno], 'help output printed';
    #
    reset_out();
    is $cli->run('-V'), 0, 'xeno -V exit 0';

    #diag $out;
    like $out, qr[Xeno v], 'version output printed';
    #
    reset_out();
    is $cli->run('providers'), 0, 'xeno providers exit 0';
    like $out, qr[xeno\s+available\s+\(sandbox, cross\)], 'providers table printed';
    #
    reset_err();
    is $cli->run('nonexistent_command'), 2, 'unknown command exits 2';
    like $err, qr[Unknown command], 'unknown command error printed';
};
subtest 'install, info, env, lock, remove, and gc' => sub {
    my $tmp       = tempdir( CLEANUP => 1 );
    my $xeno_dir  = File::Spec->catdir( $tmp, 'xenofiles' );
    my $store_dir = File::Spec->catdir( $tmp, 'store' );
    ensure_dir($xeno_dir);
    write_text( File::Spec->catfile( $xeno_dir, 'zlib.pl' ), <<~'END' );
        use File::Spec::Functions ();
        name 'zlib';
        add_version '1.3.1' => {};
        on_install sub ($ctx) {
            my $inc = File::Spec::Functions::catdir( $ctx->stage_dir, 'include' );
            my $lib = File::Spec::Functions::catdir( $ctx->stage_dir, 'lib' );
            Xeno::Util::ensure_dir($inc);
            Xeno::Util::ensure_dir($lib);
            Xeno::Util::write_text( File::Spec::Functions::catfile( $inc, 'zlib.h' ), "/* zlib */\n" );
            my $lname = $ctx->is_windows && !$ctx->is_mingw ? 'zlib.lib' : 'libz.a';
            Xeno::Util::write_bytes( File::Spec::Functions::catfile( $lib, $lname ), 'Z' );
        };
        END
    #
    my $xeno = Xeno->new(
        store      => Xeno::Store->new( root_dir => $store_dir ),
        target_abi => Xeno::ABI->host_abi,
        host_abi   => Xeno::ABI->host_abi,
        no_system  => true,
        xeno_dirs  => [$xeno_dir],
        repo_dir   => ''
    );
    #
    my $cli = Xeno::CLI->new( stdout => $out_fh, stderr => $err_fh, xeno => $xeno );

    # install --dry-run
    reset_out();
    is $cli->run( 'install', '--dry-run', 'zlib@^1.3' ), 0, 'install --dry-run exit 0';
    like $out, qr[Plan for target ABI:], 'dry-run printed plan';
    like $out, qr[zlib],                 'zlib marked for build';

    # real install
    reset_out();
    is $cli->run( 'install', 'zlib@^1.3' ), 0, 'xeno install exit 0';
    like $out, qr[\[xeno\] zlib\@\d\.\d\.\d], 'install confirmation printed';

    # info projections
    reset_out();
    is $cli->run( 'info', '--cflags', 'zlib' ), 0, 'info --cflags exit 0';
    like $out, qr[-I.*include], 'cflags printed';
    reset_out();
    is $cli->run( 'info', '--prefix', 'zlib' ), 0, 'info --prefix exit 0';
    like $out, qr[\Q$store_dir\E], 'prefix printed';
    reset_out();
    is $cli->run( 'info', '--json', 'zlib' ), 0, 'info --json exit 0';
    like $out, qr["name"\s*:\s*"zlib"], 'json receipt printed';
    #
    reset_out();
    is $cli->run( 'env', '--json', 'zlib' ), 0, 'env --json exit 0';
    like $out, qr["(?:PATH|LD_LIBRARY_PATH|DYLD_LIBRARY_PATH)"], 'env JSON printed';
    #
    my $lock_file = File::Spec->catfile( $tmp, 'test.lock' );
    reset_out();
    is $cli->run( 'lock', '--file', $lock_file, 'zlib' ), 0,   'lock exit 0';
    is -f $lock_file,                                     T(), 'lockfile created';
    #
    reset_out();
    is $cli->run( 'gc', '--dry-run' ), 0, 'gc --dry-run exit 0';
    like $out, qr[Would remove], 'gc dry-run summary printed';
    #
    reset_out();
    is $cli->run( 'remove', '--gc', 'zlib' ), 0, 'remove --gc exit 0';
    like $out, qr[Removed zlib\@\d\.\d\.\d], 'root removed after gc';
};
subtest 'xeno doctor' => sub {
    my $tmp   = tempdir( CLEANUP => 1 );
    my $store = Xeno::Store->new( root_dir => File::Spec->catdir( $tmp, 'store' ) );
    my $xeno  = Xeno->new( store => $store );
    subtest 'xeno doctor human and json output' => sub {
        reset_out();
        my $rc = $cli->run( 'doctor', '--json' );
        is $rc, 0, 'doctor --json exited with 0';
        my $data = eval { Xeno::Util::decode_json( $out, utf8 => ( utf8::is_utf8($out) ? false : true ) ) };
        ok ref($data) eq 'HASH' && ref( $data->{checks} ) eq 'ARRAY', 'doctor emitted valid JSON checks array';
        my %checks = map { $_->{name} => $_->{status} } @{ $data->{checks} };
        is $checks{'Perl Version'},   'ok', 'Perl Version check passed';
        is $checks{'Host ABI'},       'ok', 'Host ABI check passed';
        is $checks{'Store Location'}, 'ok', 'Store Location check passed';
        reset_out();
        $rc = $cli->run('doctor');
        is $rc, 0, 'doctor human output exited with 0';
        like $out, qr[Xeno Doctor System Report], 'doctor output contains header';
        like $out, qr[Store Location],            'doctor output contains store check';
    };
    subtest 'xeno new xenofile template generation and loading' => sub {
        reset_out();
        my $xenofile_dest = File::Spec->catfile( $tmp, 'xenofiles', 't', 'testpkg.pl' );
        my $rc            = $cli->run(
            'new',       'testpkg', '--github', 'example/testpkg',          '--version', '2.4.0',
            '--license', 'MIT',     '--desc',   'Test package description', '--out',     $xenofile_dest
        );
        is $rc,               0,   'xeno new exited 0';
        is -f $xenofile_dest, T(), 'created xenofile file at requested path';
        my $xenofile = eval { Xeno::Recipe->load_file($xenofile_dest) };
        is $xenofile,                         D(),               'generated xenofile is valid syntax and loads cleanly';
        is $xenofile->name,                   'testpkg',         'recipe name matches';
        is $xenofile->github,                 'example/testpkg', 'github repo matches';
        is $xenofile->license,                'MIT',             'license matches';
        is [ $xenofile->available_versions ], ['2.4.0'],         'declared version matches';
        is [ $xenofile->declared_versions ],  ['2.4.0'],         'declared version matches';

        # Refuse overwrite without --force (captured via stderr and exit code)
        my $rc_refused = $cli->run( 'new', 'testpkg', '--out', $xenofile_dest );
        is $rc_refused, 1, 'xeno new without --force returns exit code 1';
        like $err, qr[already exists]i, 'refuses to overwrite without --force and prints error to stderr';

        # Overwrite with --force
        my $rc_force = $cli->run( 'new', 'testpkg', '--out', $xenofile_dest, '--version', '3.0.0', '--force' );
        is $rc_force, 0, 'xeno new --force overwrites cleanly';
        my $reloaded = Xeno::Recipe->load_file($xenofile_dest);
        is [ $reloaded->available_versions ], ['3.0.0'], 'reloaded xenofile has new version';
    };
};
subtest 'search and list output' => sub {
    reset_out();
    is $cli->run( 'search', 'zlib' ), 0, 'search exit 0';
    like $out, qr[-> zlib-(.+): (.+)$]m, 'search prints name, version, description';
    reset_out();
    is $cli->run( 'search', '--json', 'z*' ), 0, 'search --json exit 0';
    like $out, qr["query"\s*:\s*"z\*"], 'search JSON includes query';
    like $out, qr["name"\s*:\s*"zlib"], 'search JSON includes result';
    reset_out();
    is $cli->run( 'search', 'definitely-not-a-package' ), 0, 'empty search exit 0';
    like $out, qr[No packages found], 'empty search message printed';
};
subtest 'install, list, scan, and depgraph' => sub {
    reset_out();
    is $cli->run( 'install', 'zlib' ), 0, 'install exit 0';
    reset_out();
    is $cli->run('list'), 0, 'list exit 0';

    #diag $out;
    like $out, qr[zlib\s+\d\.\d\.\d\s+\S+\s+[0-9a-f]{8}], 'list prints package, version, abi, short digest';
    reset_out();
    is $cli->run( 'list', '--json' ), 0, 'list --json exit 0';

    #diag $out;
    like $out, qr["name"\s*:\s*"zlib"], 'list JSON includes receipt';
    reset_out();
    is $cli->run('scan'), 0, 'scan exit 0';
    like $out,   qr[zlib-\d\.\d\.\d:], 'scan prints package header';
    unlike $out, qr[broken],           'healthy scan has no broken marker';
    reset_out();
    is $cli->run( 'scan', '--json' ), 0, 'scan --json exit 0';
    like $out, qr["status"\s*:\s*"ok"], 'scan JSON reports ok';
    reset_out();
    is $cli->run( 'info', '--depgraph', 'zlib' ), 0, 'info --depgraph exit 0';

    #diag $out;
    like $out, qr[zlib \d\.\d\.\d], 'plain depgraph lists root';
    reset_out();
    is $cli->run( 'info', '--depgraph', '--format', 'dot', 'zlib' ), 0, 'info depgraph dot exit 0';
    like $out, qr[^digraph], 'dot depgraph header';
    like $out, qr["zlib"],   'dot depgraph node';
    reset_out();
    is $cli->run( 'info', '--depgraph', '--format', 'json', 'zlib' ), 0, 'info depgraph json exit 0';
    like $out, qr["roots"], 'json depgraph includes roots';
    like $out, qr["nodes"], 'json depgraph includes nodes';
};
subtest 'test forces a rebuild' => sub {
    reset_out();
    is $cli->run( 'test', 'zlib' ), 0, 'test exit 0';
    like $out, qr[zlib.+? tested], 'test confirmation printed';
};
subtest 'export and import via CLI' => sub {
    my $bundle = File::Spec->catfile( $tmp, 'zlib-bundle.tar.gz' );
    reset_out();
    is $cli->run( 'export', '-o', $bundle, 'zlib' ), 0, 'export exit 0';
    like $out, qr[Exported zlib to], 'export confirmation printed';
    is -f $bundle, T(), 'bundle created';
    my $store2 = Xeno::Store->new( root_dir => File::Spec->catdir( $tmp, 'store2' ) );
    my $xeno2  = Xeno->new(
        store      => $store2,
        target_abi => Xeno::ABI->host_abi,
        host_abi   => Xeno::ABI->host_abi,
        no_system  => true,
        xeno_dirs  => [$xeno_dir],
        repo_dir   => '',
        repo       => $repo
    );
    my $cli2 = Xeno::CLI->new( stdout => $out_fh, stderr => $err_fh, xeno => $xeno2 );
    reset_out();
    is $cli2->run( 'import', '-i', $bundle ), 0, 'import exit 0';
    like $out, qr[Imported zlib\@\d\.\d\.\d], 'import confirmation printed';
    reset_out();
    is $cli2->run('list'), 0, 'list after import exit 0';
    like $out, qr[zlib\s+\d\.\d\.\d], 'imported package listed';
};
subtest 'clean and repo management' => sub {
    my $downloads = File::Spec->catdir( $cache_dir, 'downloads', 'nested' );
    ensure_dir($downloads);
    write_text( File::Spec->catfile( $downloads, 'x.bin' ), 'x' x 64 );
    reset_out();
    is $cli->run( 'clean', '--cache' ), 0, 'clean --cache exit 0';
    like $out, qr[Removed \d+ cache director], 'clean reports removed cache dirs';
    is -d File::Spec->catdir( $cache_dir, 'downloads' ), F(), 'downloads cache removed';
    reset_out();
    is $cli->run( 'repo', 'add', 'extra', 'https://example.invalid/extra.git' ), 0, 'repo add exit 0';
    like $out, qr[Added repository 'extra'], 'repo add confirmation';
    reset_out();
    is $cli->run( 'repo', 'list' ), 0, 'repo list exit 0';
    like $out, qr[extra\s+https:\/\/example\.invalid\/extra\.git], 'repo list shows added repo';
    reset_out();
    is $cli->run( 'add-repo', 'flat', 'https://example.invalid/flat.git' ), 0, 'add-repo alias exit 0';
    reset_out();
    is $cli->run('list-repo'), 0, 'list-repo alias exit 0';
    like $out, qr[flat\s+https:\/\/example\.invalid\/flat\.git], 'list-repo alias shows repo';
    reset_out();
    is $cli->run( 'rm-repo', 'flat' ), 0, 'rm-repo alias exit 0';
    like $out, qr[Removed repository 'flat'], 'rm-repo confirmation';
    reset_out();
    is $cli->run( 'repo', 'remove', '--all' ), 0, 'repo remove --all exit 0';
    like $out, qr[Removed all repositories], 'remove all confirmation';
};
subtest 'help advertises new commands' => sub {
    reset_out();
    is $cli->run('--help'), 0, 'help exit 0';
    like $out, qr[^\s+\Q$_\E\s]m, 'help lists ' . $_ for qw[search scan list download export import clean test repo];
};
subtest 'Provider alias store lookup (pip:: vs uv::) and META.json zero-arg install/lock' => sub {
    my $tmp   = tempdir( CLEANUP => 1 );
    my $store = Xeno::Store->new( root_dir => File::Spec->catdir( $tmp, 'store' ) );
    my $abi   = Xeno::ABI->host_abi;

    # Pre-populate uv-installed package in store and query via pip:: alias
    my $dig  = $store->compute_digest( name => 'mytool', version => '1.2.3', kind => 'binary', xeno_hash => 'uv:1.2.3', abi => $abi, options => {} );
    my $work = $store->prepare_work($dig);
    ensure_dir( File::Spec->catdir( $work->{stage}, 'bin' ) );
    $store->promote(
        $work->{stage},
        Xeno::Receipt->new(
            name      => 'mytool',
            version   => '1.2.3',
            kind      => 'binary',
            source    => 'sandbox',
            provider  => 'uv',
            abi_key   => $abi->abi_key('binary'),
            digest    => $dig,
            prefix    => $work->{stage},
            xeno_hash => 'uv:1.2.3'
        )
    );
    my $res  = Xeno::Resolver->new( store => $store, target_abi => $abi, host_abi => $abi, no_system => true );
    my $plan = $res->plan('pip::mytool');
    my $node = $plan->{nodes}{ $plan->{roots}[0] };
    is $node->{action},           'reuse_store', 'pip:: alias hits existing uv store slot';
    is $node->{receipt}->version, '1.2.3',       'matched stored version via alias';

    # Zero-arg CLI install and lock from META.json with custom recipes_dir + dist:: + requires_tool
    my $proj = File::Spec->catdir( $tmp,  'proj' );
    my $rdir = File::Spec->catdir( $proj, 'share', 'xenofiles', 'd' );
    ensure_dir( File::Spec->catdir( $rdir, 'demo' ) );
    ensure_dir( File::Spec->catdir( $rdir, 'demotool' ) );
    write_text( File::Spec->catfile( $rdir, 'demo',     'xenofile.pl' ), "kind 'header_only';\nadd_version '1.0.0' => {};\n" );
    write_text( File::Spec->catfile( $rdir, 'demotool', 'xenofile.pl' ), "kind 'binary';\nadd_version '2.0.0' => {};\n" );
    write_text(
        File::Spec->catfile( $proj, 'META.json' ),
        Xeno::Util::encode_json(
            {   name   => 'My-Dist',
                x_xeno => { recipes_dir => 'share/xenofiles', requires => ['dist::demo@^1.0'], requires_tool => ['dist::demotool@^2.0'] }
            }
        )
    );
    my $x = Xeno->new( store => $store, target_abi => $abi, host_abi => $abi, no_system => true, repo_dir => '' );
    my $c = Xeno::CLI->new( stdout => $out_fh, stderr => $err_fh, xeno => $x );
    require Cwd;
    my $orig_cwd = Cwd::getcwd();
    chdir($proj) or die $!;
    my $ok = eval {
        reset_out();
        is $c->run('install'), 0, 'zero-arg xeno install from META.json succeeds';
        like $out, qr/\[dist\] demo\@1\.0\.0/, 'dist:: library from META.json installed';
        reset_out();
        is $c->run('lock'), 0, 'zero-arg xeno lock from META.json succeeds';
        ok -f 'xeno.lock', 'xeno.lock written from META.json';
        1;
    };
    my $err_msg = $@;
    chdir($orig_cwd);
    die $err_msg unless $ok;
};
subtest 'xeno shell, xeno upgrade, xeno cache push' => sub {
    my $tmp    = tempdir( CLEANUP => 1 );
    my $rdir   = File::Spec->catdir( $tmp, 'xenofiles' );
    my $sdir   = File::Spec->catdir( $tmp, 'store' );
    my $bcache = File::Spec->catdir( $tmp, 'bcache' );
    ensure_dir($rdir);
    write_text( File::Spec->catfile( $rdir, 'upgpkg.pl' ), <<~'PL' );
        use File::Spec::Functions ();
        name 'upgpkg';
        kind 'header_only';
        add_version '1.0.0' => {};
        on_install sub ($ctx) {
            my $bin = File::Spec::Functions::catdir( $ctx->stage_dir, 'bin' );
            Xeno::Util::ensure_dir($bin);
            $ctx->add_env( 'UPG_HOME', '.' );
            $ctx->mark_as_pathenv('UPG_HOME');
        };
        PL
    my $abi   = Xeno::ABI->host_abi;
    my $store = Xeno::Store->new( root_dir => $sdir );
    my $xeno  = Xeno->new( store => $store, target_abi => $abi, host_abi => $abi, xeno_dirs => [$rdir], repo_dir => '', no_system => true );
    my ( $out, $err ) = ( '', '' );
    open my $out_fh, '>', \$out;
    open my $err_fh, '>', \$err;
    my ( $ran_sh, $ran_env );
    my $cli = Xeno::CLI->new(
        stdout       => $out_fh,
        stderr       => $err_fh,
        xeno         => $xeno,
        shell_runner => sub ( $sh, $env ) { $ran_sh = $sh; $ran_env = { $env->%* }; return 0; }
    );
    is $cli->run( 'install', 'upgpkg' ), 0, 'initial install succeeds';

    # xeno shell
    is $cli->run( 'shell', '--shell', '/bin/sh', 'upgpkg' ), 0,         'xeno shell exited 0';
    is $ran_sh,                                              '/bin/sh', 'xeno shell invoked requested shell';
    is $ran_env->{XENO_SHELL_ACTIVE},                        1,         'XENO_SHELL_ACTIVE set in shell env';
    ok defined( $ran_env->{UPG_HOME} ) && -d $ran_env->{UPG_HOME}, 'package env active inside shell';

    # xeno cache push
    is $cli->run( 'cache', 'push', 'upgpkg', $bcache ), 0, 'xeno cache push exited 0';
    like $out, qr/Pushed upgpkg/, 'cache push printed confirmation';

    # Add version 2.0.0 to xenofile -> xeno upgrade upgrades pinned root
    write_text( File::Spec->catfile( $rdir, 'upgpkg.pl' ), <<~'PL' );
        use File::Spec::Functions ();
        name 'upgpkg';
        kind 'header_only';
        add_version '2.0.0' => {};
        add_version '1.0.0' => {};
        on_install sub ($ctx) {
            my $bin = File::Spec::Functions::catdir( $ctx->stage_dir, 'bin' );
            Xeno::Util::ensure_dir($bin);
        };
        PL
    reset_out();
    is $cli->run( 'upgrade', '--no-update', '--dry-run' ), 0, 'xeno upgrade --dry-run exited 0';
    like $out, qr[upgrade\s+upgpkg\s+2\.0\.0], 'dry-run detects available upgrade to 2.0.0';
    reset_out();
    is $cli->run( 'upgrade', '--no-update' ), 0, 'xeno upgrade exited 0';
    like $out, qr[Upgraded upgpkg\@2\.0\.0], 'upgraded pinned root to 2.0.0';
};
subtest 'per-command --help, -h, help <cmd>, and exec -- --help passthrough' => sub {
    my $cli = Xeno::CLI->new( stdout => $out_fh, stderr => $err_fh );
    reset_out();
    is $cli->run( 'clean', '--help' ), 0, 'xeno clean --help exits 0';
    like $out, qr[Usage: xeno clean \[options\]], 'clean usage printed';
    like $out, qr[Command options \(clean\):],    'clean command options printed';
    like $out, qr[--cache],                       'clean --cache documented';
    reset_out();
    is $cli->run( 'install', '-h' ), 0, 'xeno install -h exits 0';
    like $out, qr[Usage: xeno install], 'install usage printed';
    like $out, qr[--binary-cache],      'install --binary-cache documented';
    reset_out();
    is $cli->run( 'help', 'rm' ), 0, 'xeno help rm resolves alias to remove';
    like $out, qr[Usage: xeno remove], 'remove usage printed for rm alias';
    reset_err();
    is $cli->run( 'help', 'no_such_cmd' ), 2, 'unknown help topic exits 2';
    like $err, qr[Unknown help topic], 'unknown help topic error printed';

    # Ensure '--help' after '--' in exec is NOT swallowed by CLI help
    my $tmp  = tempdir( CLEANUP => 1 );
    my $rdir = File::Spec->catdir( $tmp, 'xenofiles' );
    ensure_dir($rdir);
    write_text( File::Spec->catfile( $rdir, 'dummy.pl' ), "name 'dummy';\nkind 'header_only';\nadd_version '1.0' => {};\n" );
    my $x = Xeno->new(
        store     => Xeno::Store->new( root_dir => File::Spec->catdir( $tmp, 'store' ) ),
        xeno_dirs => [$rdir],
        repo_dir  => '',
        no_system => true
    );
    my $ec     = Xeno::CLI->new( stdout => $out_fh, stderr => $err_fh, xeno => $x );
    my $script = File::Spec->catfile( $tmp, 'check_help.pl' );
    write_text( $script, "exit( (\$ARGV[0] // '') eq '--help' ? 42 : 1 );\n" );
    reset_out();
    reset_err();
    is $ec->run( 'exec', 'dummy', '--', $^X, $script, '--help' ), 42, 'exec forwards --help after -- to child command';
    unlike $out, qr[Usage: xeno exec], 'xeno exec did not intercept child --help';
};
#
done_testing;
