use v5.40;
use experimental qw[builtin];
use Test2::V0;
use Config     qw[%Config];
use Cwd        qw[getcwd];
use File::Path qw[make_path];
use File::Spec;
use File::Temp qw[tempdir];
use blib;
#
my $TMP;
#
BEGIN {
    plan skip_all => 'ExtUtils::Builder::Planner is required' unless eval { require ExtUtils::Builder::Planner; 1 };
    #
    $TMP                 = tempdir( CLEANUP => 1 );
    $ENV{XENO_DATA_HOME} = File::Spec->catdir( $TMP, 'data' );
    $ENV{XENO_CACHE}     = File::Spec->catdir( $TMP, 'cache' );
    $ENV{XENO_RECIPES}   = File::Spec->catdir( $TMP, 'xenofiles' );
    $ENV{XENO_NO_SYSTEM} = 1;
    $ENV{XENO_OFFLINE}   = 1;
    make_path( $ENV{XENO_RECIPES} );
}
#
use Xeno::ABI;
use Xeno::Util;
use Dist::Build::Xeno;
#
sub write_file ( $path, $content ) {
    Xeno::Util::write_text( $path, $content );
}
subtest 'import and split_like_shell' => sub {

    # Even number of exports must still export (regression test for @args % 2 == 0 bug)
    {

        package Local::ExportTest;
        Dist::Build::Xeno->import(qw[split_like_shell add_methods]);
    }
    ok defined &Local::ExportTest::split_like_shell, 'exported split_like_shell (even arg list)';
    ok defined &Local::ExportTest::add_methods,      'exported add_methods (even arg list)';
    #
    like dies { Dist::Build::Xeno->import('no_such_symbol') }, qr/not exported by Dist::Build::Xeno/, 'unknown export croaks';
    #
    is [ Dist::Build::Xeno::split_like_shell(undef) ], [], 'undef -> empty';
    is [ Dist::Build::Xeno::split_like_shell('') ],    [], 'empty string -> empty';
    is [ Dist::Build::Xeno::split_like_shell(q{-I"/path with spaces/inc" -DFOO='bar baz' -lfoo\ bar}) ],
        [ '-I/path with spaces/inc', '-DFOO=bar baz', '-lfoo bar' ], 'handles double quotes, single quotes, and escaped spaces';
};
subtest 'use_xeno resolves Xeno xenofile and returns Dist::Build::XS options' => sub {
    my $xenofile_path = File::Spec->catfile( $ENV{XENO_RECIPES}, 'mylib.pl' );
    write_file( $xenofile_path, <<~'RECIPE' );
        use v5.40;
        use File::Path qw[make_path];
        use File::Spec ();
        use Xeno::Recipe;

        name 'mylib';
        kind 'library';
        driver 'custom';
        add_version '1.2.3' => {};

        on_install sub ($ctx) {
            my $inc = File::Spec->catdir( $ctx->stage_dir, 'include' );
            my $lib = File::Spec->catdir( $ctx->stage_dir, 'lib' );
            make_path( $inc, $lib );
            open my $h, '>', File::Spec->catfile( $inc, 'mylib.h' ) or die $!;
            print {$h} "int mylib_fn(void);\n";
            close $h;
            for my $f (qw[libmylib.a libmylib.dylib mylib.lib]) {
                open my $a, '>', File::Spec->catfile( $lib, $f ) or die $!;
                print {$a} "stub";
                close $a;
            }
            $ctx->add_defines( 'MYLIB_BARE', 'MYLIB_VER=42', '-DFOO=bar' );
            $ctx->add_cflags('-O2');
            $ctx->add_ldflags('-Wl,--custom-flag');
            $ctx->add_frameworks('CoreFoundation') if $ctx->is_apple;
        };
        RECIPE

    # Linux-style sandboxed ABI (verifies rpath, defines normalization, flags)
    my $linux_abi = Xeno::ABI->parse('linux-x64');
    my $p1        = ExtUtils::Builder::Planner->new;
    $p1->load_extension('Dist::Build::Xeno');
    #
    my %opts = $p1->use_xeno( 'mylib', xs_abi => $linux_abi, extra_compiler_flags => ['-Wall'], extra_linker_flags => ['-Wl,-z,now'] );
    #
    ok @{ $opts{include_dirs} // [] } >= 1,        'include_dirs populated';
    ok grep( {/mylib/} @{ $opts{include_dirs} } ), 'include_dirs points into mylib slot';
    ok grep( {/mylib/} @{ $opts{library_dirs} } ), 'library_dirs points into mylib slot';
    is $opts{libraries},                                                         ['mylib'], 'libraries scanned';
    is $opts{defines}, { MYLIB_BARE => undef, MYLIB_VER => '42', FOO => 'bar' }, 'defines normalized across bare, K=V, and -D-prefixed entries';
    is $opts{extra_compiler_flags},                                              [ '-O2', '-Wall' ], 'extra_compiler_flags merged';
    ok grep( { $_ eq '-Wl,--custom-flag' } @{ $opts{extra_linker_flags} } ), 'receipt ldflags preserved';
    ok grep( { $_ eq '-Wl,-z,now' } @{ $opts{extra_linker_flags} } ),        'caller extra_linker_flags appended';
    ok grep( {/\A-Wl,-rpath,/} @{ $opts{extra_linker_flags} } ),             'rpath generated for sandboxed Linux build';

    # Apple ABI (verifies -framework preserved)
    my $mac_abi = Xeno::ABI->parse('macosx-a64');
    my $p2      = ExtUtils::Builder::Planner->new;
    $p2->load_extension('Dist::Build::Xeno');
    my %mac_opts = $p2->use_xeno( 'mylib', xs_abi => $mac_abi );
    my @lf       = @{ $mac_opts{extra_linker_flags} // [] };
    ok grep( { $_ eq '-framework' } @lf ),     'Apple -framework flag emitted';
    ok grep( { $_ eq 'CoreFoundation' } @lf ), 'Apple CoreFoundation framework name emitted';
};
subtest 'meta reads x_xeno, honors when predicates, and resolves requires_tool on host_abi' => sub {
    my $dist_dir  = File::Spec->catdir( $TMP,      'dist_proj' );
    my $dist_rdir = File::Spec->catdir( $dist_dir, 'local_xenofiles' );
    make_path($dist_rdir);
    write_file( File::Spec->catfile( $dist_rdir, 'localdep.pl' ), <<~'RECIPE' );
        use v5.40;
        use File::Path qw[make_path];
        use File::Spec ();
        use Xeno::Recipe;
        #
        name 'localdep';
        kind 'library';
        driver 'custom';
        add_version '0.1.0' => {};
        #
        on_install sub ($ctx) {
            my $inc = File::Spec->catdir( $ctx->stage_dir, 'include' );
            my $lib = File::Spec->catdir( $ctx->stage_dir, 'lib' );
            make_path( $inc, $lib );
            open my $a, '>', File::Spec->catfile( $lib, ( $ctx->is_windows ? 'localdep.lib' : 'liblocaldep.a' ) ) or die $!;
            print {$a} "stub";
            close $a;
        };
        RECIPE
    write_file( File::Spec->catfile( $dist_rdir, 'mytool.pl' ), <<~'RECIPE' );
        use v5.40;
        use File::Path qw[make_path];
        use File::Spec ;
        use Xeno::Recipe;

        name 'mytool';
        kind 'binary';
        driver 'custom';
        add_version '0.1.0' => {};

        on_install sub ($ctx) {
            my $bin = File::Spec->catdir( $ctx->stage_dir, 'bin' );
            make_path($bin);
            my $exe = File::Spec->catfile( $bin, $ctx->is_windows ? 'mytool.exe' : 'mytool' );
            open my $fh, '>', $exe or die $!;
            print {$fh} "#!/bin/sh\necho ok\n";
            close $fh;
            chmod 0755, $exe unless $ctx->is_windows;
        };
        RECIPE

    # Deliberately omit a xenofile for winonly_pkg: it must NOT be evaluated on linux-x64
    my $meta_file = File::Spec->catfile( $dist_dir, 'META.json' );
    Xeno::Util::write_json(
        $meta_file,
        {   name    => 'Dist-Test',
            version => '0.01',
            x_xeno  => {
                schema_version => 1,
                xeno_dir       => 'local_xenofiles',
                requires       => [ 'localdep', { spec => 'winonly_pkg', when => { plat => 'windows' } } ],
                requires_tool  => ['mytool']
            }
        }
    );
    #
    my $orig_cwd = getcwd();
    local $ENV{PATH} = $ENV{PATH};
    my $ok = eval {
        chdir $dist_dir or die $!;
        my $planner = ExtUtils::Builder::Planner->new;
        $planner->load_extension('Dist::Build::Xeno');

        # Test meta => 'META.json' (relative file path) with xs_abi=linux-x64
        my %opts = $planner->use_xeno( meta => 'META.json', xs_abi => Xeno::ABI->parse('linux-x64') );
        is $opts{libraries}, ['localdep'], 'only matching target requires installed (not winonly_pkg or requires_tool)';
        ok defined( Xeno::Util::find_in_env_path( 'mytool', \%ENV, Xeno::ABI->host_abi ) ), 'requires_tool bin_dir added to PATH';

        # Also test meta => '.'
        my $p_dot = ExtUtils::Builder::Planner->new;
        $p_dot->load_extension('Dist::Build::Xeno');
        my %dot_opts = $p_dot->use_xeno( meta => '.', xs_abi => Xeno::ABI->parse('linux-x64') );
        is $dot_opts{libraries}, ['localdep'], 'meta => "." locates META.json';
        1;
    };
    my $err = $@;
    chdir $orig_cwd;
    die $err unless $ok;
};
subtest 'alien integration loads Alien::* module and merges static flags' => sub {
    {

        package Alien::MockXeno;
        $INC{'Alien/MockXeno.pm'} = __FILE__;
        sub install_type  {'share'}
        sub cflags        {'-I/mock/shared/inc'}
        sub cflags_static {'-I/mock/static/inc -DMOCK_STATIC -DMOCK_VAL=7'}
        sub libs          {'-L/mock/shared/lib -lmock_dyn'}
        sub libs_static   {'-L/mock/static/lib -lmock_stat -Wl,-rpath,/mock/static/lib'}
    }
    #
    my $planner = ExtUtils::Builder::Planner->new;
    $planner->load_extension('Dist::Build::Xeno');
    #
    my %opts = $planner->use_xeno( skip_install => 1, alien => 'MockXeno' );
    is $opts{include_dirs},                                       ['/mock/static/inc'], 'used cflags_static for share install';
    is $opts{library_dirs},                                       ['/mock/static/lib'], 'used libs_static -L dir';
    is $opts{libraries},                                          ['mock_stat'],        'used libs_static -l lib';
    is $opts{defines}, { MOCK_STATIC => undef, MOCK_VAL => '7' }, 'parsed Alien defines';
    is $opts{extra_linker_flags},                                 ['-Wl,-rpath,/mock/static/lib'], 'preserved Alien linker flags';
};
subtest 'pkg_config integration parses flags and enforces min_version' => sub {
    my $pc_bin = File::Spec->catdir( $TMP, 'pc_bin' );
    make_path($pc_bin);
    if ( Xeno::Util::is_windows_os($^O) ) {
        my $bat = File::Spec->catfile( $pc_bin, 'pkg-config.cmd' );
        write_file( $bat, <<~'BAT' );
            @echo off
            echo %* | findstr /C:"--atleast-version=99.0" >nul && exit /b 1
            echo %* | findstr /C:"--atleast-version=1.0" >nul && exit /b 0
            echo -I/pc/inc -isystem/pc/sys -DPC_DEF -DPC_VER=2 -pthread -L/pc/lib -lpcfoo
            BAT
    }
    else {
        my $sh = File::Spec->catfile( $pc_bin, 'pkg-config' );
        write_file( $sh, <<~'SH' );
            #!/bin/sh
            for arg in "$@"; do
                case "$arg" in
                    --atleast-version=99.0) exit 1 ;;
                    --atleast-version=*) exit 0 ;;
                esac
            done
            echo "-I/pc/inc -isystem/pc/sys -DPC_DEF -DPC_VER=2 -pthread -L/pc/lib -lpcfoo"
            SH
        chmod 0755, $sh;
    }
    #
    my $sep = Xeno::Util::is_windows_os($^O) ? ';' : $Config{path_sep};
    local $ENV{PATH} = "$pc_bin$sep$ENV{PATH}";
    #
    my $planner = ExtUtils::Builder::Planner->new;
    $planner->load_extension('Dist::Build::Xeno');
    #
    my %opts = $planner->use_xeno( skip_install => 1, pkg_config => { library => 'pcfoo', min_version => '1.0' } );
    #
    is $opts{include_dirs},                                [ '/pc/inc', '/pc/sys' ], 'parsed -I and -isystem';
    is $opts{defines}, { PC_DEF => undef, PC_VER => '2' }, 'parsed -D into defines';
    is $opts{library_dirs},                                ['/pc/lib'],  'parsed -L';
    is $opts{libraries},                                   ['pcfoo'],    'parsed -l';
    is $opts{extra_linker_flags},                          ['-pthread'], 'routed -pthread to linker flags';
    ok !grep( {/\A-D/} @{ $opts{extra_linker_flags} // [] } ), 'defines NOT leaked into extra_linker_flags';
    #
    like dies {
        $planner->use_xeno( skip_install => 1, pkg_config => { library => 'pcfoo', min_version => '99.0' } );
    }, qr/does not satisfy version >= 99\.0/, 'min_version failure croaks';
};
subtest 'xeno_xs merges accumulated flags and inline xeno spec' => sub {
    my @captured_add_xs;
    my $planner = ExtUtils::Builder::Planner->new;
    $planner->add_delegate( add_xs => sub ( $p, %args ) { push @captured_add_xs, \%args; return 'xs_node' } );
    $planner->load_extension('Dist::Build::Xeno');

    # First call accumulates into planner state
    $planner->use_xeno( skip_install => 1, pkg_config => undef, extra_compiler_flags => ['-DFIRST=1'] );

    # Second call via xeno_xs with inline xeno => 'mylib' + extra args
    my $res = $planner->xeno_xs(
        module               => 'Demo::XS',
        xeno                 => [ 'mylib', { xs_abi => Xeno::ABI->parse('linux-x64') } ],
        libraries            => ['extra_lib'],
        extra_compiler_flags => ['-Wall']
    );
    #
    is $res,                     'xs_node', 'xeno_xs forwards return value from add_xs';
    is scalar(@captured_add_xs), 1,         'add_xs invoked once';
    my $args = $captured_add_xs[0];
    is $args->{module}, 'Demo::XS', 'module passed through';
    ok grep( { $_ eq 'mylib' } @{ $args->{libraries} } ),                'mylib merged into libraries';
    ok grep( { $_ eq 'extra_lib' } @{ $args->{libraries} } ),            'inline libraries merged';
    ok grep( { $_ eq '-DFIRST=1' } @{ $args->{extra_compiler_flags} } ), 'prior use_xeno flags retained';
    ok grep( { $_ eq '-Wall' } @{ $args->{extra_compiler_flags} } ),     'inline compiler flags merged';

    # Custom/mock planner with add_* delegates still receives delegate calls
    my %mock_calls;
    my $mock = ExtUtils::Builder::Planner->new;
    for my $m (qw[add_include_dirs add_cflags add_defines add_library_dirs add_libraries add_ldflags]) {
        $mock->add_delegate( $m => sub ( $p, @v ) { $mock_calls{$m} = \@v } );
    }
    $mock->load_extension('Dist::Build::Xeno');
    $mock->use_xeno( 'mylib', xs_abi => Xeno::ABI->parse('linux-x64') );
    is $mock_calls{add_include_dirs}, E(), 'custom planner add_include_dirs called';
    is $mock_calls{add_libraries},    E(), 'custom planner add_libraries called';
    is $mock_calls{add_defines},      E(), 'custom planner add_defines called';
};
#
done_testing;
