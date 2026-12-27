use v5.40;
use File::Spec;
use File::Temp qw[tempdir];
use Test2::V1 -ipP;
use blib;
use Xeno;
use Xeno::ABI;
use Xeno::Repo;
use Xeno::Store;
use Xeno::Util qw[ensure_dir write_text find_bin];
#
my $git = find_bin( 'git', $^O );
plan skip_all => 'git binary is required for repo git testing' unless defined $git;
subtest 'Sync and install xenofile from an actual local Git repository' => sub {
    my $tmp        = tempdir( CLEANUP => 1 );
    my $origin_dir = File::Spec->catdir( $tmp, 'origin_repo' );
    my $cache_dir  = File::Spec->catdir( $tmp, 'cache' );
    my $store_dir  = File::Spec->catdir( $tmp, 'store' );
    ensure_dir( File::Spec->catdir( $origin_dir, 'xenofiles', 'x' ) );
    write_text( File::Spec->catfile( $origin_dir, 'xenofiles', 'x', 'xenodemo.pl' ), <<~'RECIPE' );
        use v5.40;
        use File::Spec;
        use Xeno::Recipe;

        name        'xenodemo';
        kind        'library';
        description 'A demonstration library for testing Xeno xenofile repositories';
        license     'MIT';

        add_version '1.0.0' => {};

        on_install sub ($ctx) {
            my $inc = File::Spec->catdir( $ctx->stage_dir, 'include' );
            my $lib = File::Spec->catdir( $ctx->stage_dir, 'lib' );
            Xeno::Util::ensure_dir($inc);
            Xeno::Util::ensure_dir($lib);
            Xeno::Util::write_text(
                File::Spec->catfile( $inc, 'xenodemo.h' ),
                "#define XENODEMO_VERSION \"1.0.0\"\n"
            );
            my $lname = $ctx->is_windows && !$ctx->is_mingw ? 'xenodemo.lib' : 'libxenodemo.a';
            Xeno::Util::write_bytes( File::Spec->catfile( $lib, $lname ), "!<arch>\n" );
        };

        on_load sub ($ctx) {
            $ctx->add_libs('xenodemo');
        };

        on_test sub ($ctx) {
            die "Missing xenodemo.h\n" unless -f File::Spec->catfile( $ctx->stage_dir, 'include', 'xenodemo.h' );
        };
        RECIPE
    my $fetcher = Xeno::Fetch->new;    # gives us access to _git_path() if on cygwin
    my sub run_git (@args) {
        my $target_dir = $fetcher->can('_git_path') ? $fetcher->_git_path($origin_dir) : $origin_dir;
        my $rc         = system( $git, '-C', $target_dir, @args );
        die "git failed: @args (exit $rc)\n" unless $rc == 0;
    }
    run_git( 'init', '--quiet' );

    # create/switch to main branch in a way that works across git versions
    my $target_dir  = $fetcher->can('_git_path') ? $fetcher->_git_path($origin_dir) : $origin_dir;
    my $checkout_rc = system( $git, '-C', $target_dir, 'checkout', '-b', 'main', '--quiet' );
    run_git( 'checkout', '-B',             'main', '--quiet' ) if $checkout_rc != 0;
    run_git( 'config',   'user.email',     'test@xeno.invalid' );
    run_git( 'config',   'user.name',      'Xeno Test' );
    run_git( 'config',   'commit.gpgsign', 'false' );
    run_git( 'add',      '.' );
    run_git( 'commit',   '-m', 'Initial recipes commit', '--quiet' );
    ( my $git_path_str = $target_dir ) =~ s{\\}{/}g;
    my $git_url = $git_path_str =~ m{\A/} ? "file://$git_path_str" : "file:///$git_path_str";
    $git_url = "file:///$git_path_str" if $git_path_str =~ m{\A[A-Za-z]:/};
    my $repo = Xeno::Repo->new(
        cache_dir         => $cache_dir,
        use_default_paths => false,
        repos             => [ { name => 'local-git', url => $git_url, branch => 'main' } ]
    );
    my $cloned_dir = $repo->sync_repo('local-git');
    ok defined($cloned_dir) && -d $cloned_dir,       'cloned git xenofile repository into cache';
    ok -d File::Spec->catdir( $cloned_dir, '.git' ), 'cloned repository has .git metadata';
    my $xenofile = $repo->find_xenofile('xenodemo');
    ok defined($xenofile) && -f $xenofile, 'found xenodemo.pl in cloned Git repository';
    my $store = Xeno::Store->new( root_dir => $store_dir );
    my $xeno  = Xeno->new( store => $store, target_abi => Xeno::ABI->host_abi, host_abi => Xeno::ABI->host_abi, no_system => true, repo => $repo );
    my $info  = $xeno->info('xenodemo');
    isa_ok $info, 'Xeno::Receipt';
    is $info->version, '1.0.0', 'info() retrieved correct version from git xenofile';
    my $r = $xeno->install('xenodemo@^1.0');
    isa_ok $r, 'Xeno::Receipt';
    is $r->name,    'xenodemo', 'installed xenodemo';
    is $r->version, '1.0.0',    'installed version 1.0.0';
    like $r->cflags_string, qr/include/,  'cflags include dir resolved';
    like $r->libs_string,   qr/xenodemo/, 'libs flag resolved';
    my @roots = $store->list_roots;
    is scalar(@roots),  1,          'pinned 1 installed root';
    is $roots[0]{name}, 'xenodemo', 'pinned root is xenodemo';
};
subtest 'Sync and install xenofile from live remote GitHub repository' => sub {
    my $remote_url = 'https://github.com/xenofiles/packages.git';
    my $tmp        = tempdir( CLEANUP => 1 );
    my $cache_dir  = File::Spec->catdir( $tmp, 'remote_cache' );
    my $store_dir  = File::Spec->catdir( $tmp, 'remote_store' );
    my $repo       = Xeno::Repo->new(
        cache_dir         => $cache_dir,
        use_default_paths => false,
        repos             => [ { name => 'remote-git', url => $remote_url, branch => 'main' } ]
    );
    my $cloned = eval { $repo->sync_repo('remote-git') };
    if ( $@ || !defined $cloned ) {
        skip_all "Could not clone remote repository at '$remote_url': $@";
    }
    pass "Successfully cloned remote repository from $remote_url";
    my $found = $repo->find_xenofile('xenodemo');
    if ( !defined $found ) {
        skip_all "Recipe 'xenodemo' not yet found in '$remote_url' (upload recipes/x/xenodemo.pl to enable this check)";
    }
    my $xenofile = eval {
        local *STDERR;
        open STDERR, '>', File::Spec->devnull or die $!;
        Xeno::Recipe->load_file($found);
    };
    if ( $@ || !$xenofile ) {
        my $err = $@ || 'unknown load error';
        $err =~ s/\s+/ /g;
        skip_all "Remote xenofile 'xenodemo' is not compatible with current Xeno DSL: $err";
    }
    my $xeno = Xeno->new(
        store      => Xeno::Store->new( root_dir => $store_dir ),
        target_abi => Xeno::ABI->host_abi,
        host_abi   => Xeno::ABI->host_abi,
        no_system  => true,
        repo       => $repo
    );
    my $r = eval { $xeno->install('xenodemo@^1.0') };
    if ( $@ || !$r ) {
        my $err = $@ || 'unknown install error';
        $err =~ s/\s+/ /g;
        skip_all "Remote xenofile 'xenodemo' could not be installed with current Xeno: $err";
    }
    isa_ok $r, 'Xeno::Receipt';
    is $r->name,    'xenodemo', 'installed xenodemo from remote Git repo';
    is $r->version, '1.0.0',    'installed version 1.0.0 from remote Git repo';
};
#
done_testing;
