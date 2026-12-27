use v5.40;
use experimental qw[class];
use File::Spec   ();
use File::Temp   qw[tempdir];
use Test2::V1 -ipP;
use blib;
use Xeno;
use Xeno::ABI;
use Xeno::Alien;
use Xeno::Store;
use Xeno::Util qw[ensure_dir write_text write_bytes];
#
my $tmp  = tempdir( CLEANUP => 1 );
my $rdir = File::Spec->catdir( $tmp, 'xenofiles' );
my $sdir = File::Spec->catdir( $tmp, 'store' );
ensure_dir($rdir);
#
write_text( File::Spec->catfile( $rdir, 'demolib.pl' ), <<~'PL' );
    use File::Spec::Functions;
    name 'demolib';
    add_version '2.3.1' => {};
    add_component core => ( links => ['democore'], defines => ['DEMO_CORE=1'] );
    add_component net  => ( links => ['demonet'],  requires => ['core'], defines => ['DEMO_NET=1'] );
    on_install sub ($ctx) {
        my $inc = File::Spec::Functions::catdir( $ctx->stage_dir, 'include' );
        my $lib = File::Spec::Functions::catdir( $ctx->stage_dir, 'lib' );
        my $bin = File::Spec::Functions::catdir( $ctx->stage_dir, 'bin' );
        Xeno::Util::ensure_dir($_) for ( $inc, $lib, $bin );
        Xeno::Util::write_text( File::Spec::Functions::catfile( $inc, 'demolib.h' ), "/* ok */\n" );
        my $so = $ctx->is_windows ? File::Spec::Functions::catfile( $bin, 'demolib.dll' )
               : $ctx->is_apple   ? File::Spec::Functions::catfile( $lib, 'libdemolib.dylib' )
               :                    File::Spec::Functions::catfile( $lib, 'libdemolib.so' );
        my $ar = $ctx->is_windows && !$ctx->is_mingw ? 'demolib.lib' : 'libdemolib.a';
        Xeno::Util::write_bytes( $so, 'SO' );
        Xeno::Util::write_bytes( File::Spec::Functions::catfile( $lib, $ar ), 'AR' );
    };
    PL
#
my $test_xeno = Xeno->new(
    store      => Xeno::Store->new( root_dir => $sdir ),
    target_abi => Xeno::ABI->perl_abi,
    host_abi   => Xeno::ABI->host_abi,
    xeno_dirs  => [$rdir],
    repo_dir   => '',
    no_system  => true
);
#
subtest 'Declarative package subclass: use Xeno::Alien <spec>' => sub {
    {

        package Alien::DemoPkg;
        Xeno::Alien->import( 'demolib@^2.0', xeno => $test_xeno, inline_auto_include => ['demolib.h'] );
    }

    # Ensure calling import on the subclass does not clobber xeno_spec
    Alien::DemoPkg->import('should_not_override');
    is Alien::DemoPkg->xeno_spec, 'demolib@^2.0', 'subclass import() does not overwrite xeno_spec';
    #
    is Alien::DemoPkg->version,      '2.3.1', 'version resolved via non-class package subclass';
    is Alien::DemoPkg->install_type, 'share', 'install_type returns share';
    ok Alien::DemoPkg->install_type('share'),   'install_type(share) is true';
    ok !Alien::DemoPkg->install_type('system'), 'install_type(system) is false';
    ok Alien::DemoPkg->is_share_install,        'is_share_install true';
    ok !Alien::DemoPkg->is_system_install,      'is_system_install false';
    ok -d Alien::DemoPkg->dist_dir,             'dist_dir exists';
    #
    ok Alien::DemoPkg->atleast_version('2.3.0'),  'atleast_version passes';
    ok !Alien::DemoPkg->atleast_version('2.4.0'), 'atleast_version fails for higher';
    ok Alien::DemoPkg->exact_version('2.3.1'),    'exact_version passes';
    ok !Alien::DemoPkg->exact_version('2.3.0'),   'exact_version fails';
    ok Alien::DemoPkg->max_version('2.3.1'),      'max_version passes';
    ok !Alien::DemoPkg->max_version('2.0.0'),     'max_version fails';
    is Alien::DemoPkg->version_cmp( '2.10', '2.3' ), 1, 'version_cmp compares semantically';
    #
    like Alien::DemoPkg->cflags,        qr/include/, 'cflags includes include dir';
    like Alien::DemoPkg->cflags_static, qr/include/, 'cflags_static includes include dir';
    like Alien::DemoPkg->libs,          qr/demolib/, 'libs references demolib';
    like Alien::DemoPkg->libs_static,   qr/demolib/, 'libs_static references demolib';
    ok scalar( Alien::DemoPkg->dynamic_libs ) >= 1, 'dynamic_libs non-empty';
    ok scalar( Alien::DemoPkg->dynamic_dir ) >= 1,  'dynamic_dir returns shared lib dir';
    ok scalar( Alien::DemoPkg->bin_dir ) >= 1,      'bin_dir non-empty';
    #
    my %mm = Alien::DemoPkg->mm_args;
    my %xs = Alien::DemoPkg->xs_args;
    is \%mm, \%xs, 'mm_args aliases xs_args';
    #
    my %mb = Alien::DemoPkg->mb_args;
    ok ref( $mb{include_dirs} ) eq 'ARRAY', 'mb_args returns include_dirs';
    #
    my $inl = Alien::DemoPkg->Inline('C');
    like $inl->{INC},  qr/include/, 'Inline INC populated';
    like $inl->{LIBS}, qr/demolib/, 'Inline LIBS populated';
    is $inl->{AUTO_INCLUDE}, '#include <demolib.h>', 'Inline AUTO_INCLUDE populated';
    #
    my $rp = Alien::DemoPkg->runtime_prop;
    is $rp->{version},                    '2.3.1', 'runtime_prop version';
    is $rp->{install_type},               'share', 'runtime_prop install_type';
    is Alien::DemoPkg->config('version'), '2.3.1', 'config(version) delegates to runtime_prop';

    # Component projection via alt()
    is [ Alien::DemoPkg->alt_names ], [ 'core', 'net' ], 'alt_names lists xenofile components';
    ok Alien::DemoPkg->alt_exists('net'),   'alt_exists(net) true';
    ok !Alien::DemoPkg->alt_exists('nope'), 'alt_exists(nope) false';
    my $net = Alien::DemoPkg->alt('net');
    isa_ok $net, 'Xeno::Alien';
    like $net->libs,   qr/demonet.*democore/, 'alt(net)->libs projects transitive component order';
    like $net->cflags, qr/DEMO_NET=1/,        'alt(net)->cflags projects component define';
};
#
subtest 'class Alien::DemoCls : isa(Xeno::Alien)' => sub {
    {
        no warnings qw[experimental::class];

        class Alien::DemoCls : isa(Xeno::Alien) {
            sub xeno_spec     ($class) {'demolib@^2.0'}
            sub xeno_instance ($class) {$test_xeno}
        }
    }
    is Alien::DemoCls->version, '2.3.1', 'class subclass resolves version';
    ok Alien::DemoCls->is_share, 'class subclass reports share install';
};
subtest 'Alien::Build alienfile integration (share + post-gc independence)' => sub {
    skip_all 'Alien::Build and Test::Alien::Build are required for alienfile test'
        unless eval { require Alien::Build; require Test::Alien::Build; 1 };
    my $af_tmp    = tempdir( CLEANUP => 1 );
    my $af_rdir   = File::Spec->catdir( $af_tmp, 'xenofiles' );
    my $af_sdir   = File::Spec->catdir( $af_tmp, 'store' );
    my $ab_root   = File::Spec->catdir( $af_tmp, '_alien' );
    my $ab_stage  = File::Spec->catdir( $af_tmp, 'stage' );
    my $ab_prefix = File::Spec->catdir( $af_tmp, 'prefix' );
    ensure_dir($_) for ( $af_rdir, $ab_stage, $ab_prefix );
    write_text( File::Spec->catfile( $af_rdir, 'afdemo.pl' ), <<~'PL' );
        use File::Spec::Functions ();
        name 'afdemo';
        add_version '1.4.2' => {};
        on_install sub ($ctx) {
            my $inc = File::Spec::Functions::catdir( $ctx->stage_dir, 'include' );
            my $lib = File::Spec::Functions::catdir( $ctx->stage_dir, 'lib' );
            Xeno::Util::ensure_dir($_) for ( $inc, $lib );
            Xeno::Util::write_text( File::Spec::Functions::catfile( $inc, 'afdemo.h' ), "/* ok */\n" );
            my $ar = $ctx->is_windows && !$ctx->is_mingw ? 'afdemo.lib' : 'libafdemo.a';
            Xeno::Util::write_bytes( File::Spec::Functions::catfile( $lib, $ar ), 'AR' );
        };
        PL
    ( my $rdir_fwd = $af_rdir ) =~ s{\\}{/}g;
    ( my $sdir_fwd = $af_sdir ) =~ s{\\}{/}g;
    my $af_path = File::Spec->catfile( $af_tmp, 'alienfile' );
    write_text( $af_path, sprintf( <<~'AF', $sdir_fwd, $rdir_fwd ) );
        use v5.40;
        use alienfile;
        use Xeno;
        use Xeno::Alien;
        use Xeno::Store;

        configure { requires 'Xeno' => 'v0.0.1' };

        Xeno::Alien->for(
            'afdemo@^1.4',
            xeno => Xeno->new(
            store       => Xeno::Store->new( root_dir => '%s' ),
            xeno_dirs => ['%s'],
            repo_dir    => '',
            no_system   => true
            )
        )->bind_alienfile;
        AF
    my $build = Test::Alien::Build::alienfile_ok( filename => $af_path, root => $ab_root, stage => $ab_stage, prefix => $ab_prefix );
    ok defined($build), 'alienfile loaded via Alien::Build';
    my $alien = Test::Alien::Build::alien_build_ok('afdemo alienfile build');
    ok defined($alien), 'alien_build_ok succeeded';
    is $alien->version,      '1.4.2', 'Alien::Base got version from Xeno receipt';
    is $alien->install_type, 'share', 'Alien::Base recorded share install';
    like $alien->cflags, qr/include/, 'Alien::Base cflags populated';
    like $alien->libs,   qr/afdemo/,  'Alien::Base libs populated';

    # Confirm the staged Alien::Base tree is independent of the Xeno store
    my $af_store = Xeno::Store->new( root_dir => $af_sdir );
    my ($slot_entry) = $af_store->list_installed('afdemo');
    ok defined($slot_entry), 'Xeno store slot existed before gc';
    my $old_prefix = $slot_entry->{receipt}->prefix;
    $af_store->remove( $slot_entry->{receipt}, gc => true );
    is scalar( $af_store->list_installed('afdemo') ), 0, 'Xeno store slot removed by gc';
    unlike $alien->cflags, qr/\Q$old_prefix\E/, 'Alien::Base cflags do not point into deleted Xeno store slot';
    ok -f File::Spec->catfile( $ab_stage, 'include', 'afdemo.h' ), 'staged header survives Xeno gc';
};
#
done_testing;
