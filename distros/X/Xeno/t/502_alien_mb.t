use v5.40;
use experimental qw[builtin];
use Test2::V0;
use Config     qw[%Config];
use File::Path qw[make_path];
use File::Spec;
use File::Temp qw[tempdir];
use blib;
use Xeno;
use Xeno::Alien;
use Xeno::Probe;
use Xeno::Store;
use Xeno::Util;
#
BEGIN {
    plan skip_all => 'ExtUtils::CBuilder is required' unless eval { require ExtUtils::CBuilder; 1 };
    my $cb = ExtUtils::CBuilder->new( quiet => 1 );
    plan skip_all => 'No working C compiler detected' unless $cb->have_compiler;
}
my $tmp       = tempdir( CLEANUP => 1 );
my $store_dir = File::Spec->catdir( $tmp, 'store' );
my $xeno_dir  = File::Spec->catdir( $tmp, 'xenofiles' );
make_path($xeno_dir);

# Build a small library with both shared + static archives
my $xenofile_pl = File::Spec->catfile( $xeno_dir, 'almath.pl' );
open my $rfh, '>:raw', $xenofile_pl or die $!;
print {$rfh} <<~'RECIPE';
    use v5.40;
    use Config     qw[%Config];
    use File::Path qw[make_path];
    use File::Spec ();
    use Xeno::Recipe;

    name 'almath';
    kind 'library';
    driver 'custom';
    add_version '2.1.0' => {};

    on_install sub ($ctx) {
        require ExtUtils::CBuilder;
        my $inc = File::Spec->catdir( $ctx->stage_dir, 'include' );
        my $lib = File::Spec->catdir( $ctx->stage_dir, 'lib' );
        my $bin = File::Spec->catdir( $ctx->stage_dir, 'bin' );
        make_path( $inc, $lib, $bin );

        open my $hfh, '>:raw', File::Spec->catfile( $inc, 'almath.h' ) or die $!;
        print {$hfh} "int al_square(int x);\n";
        close $hfh;

        my $src = File::Spec->catfile( $ctx->build_dir, 'almath.c' );
        open my $sfh, '>:raw', $src or die $!;
        print {$sfh} "#include \"almath.h\"\nint al_square(int x) { return x * x; }\n";
        close $sfh;

        my $cb  = ExtUtils::CBuilder->new( quiet => 1 );
        my $obj = $cb->compile( source => $src, include_dirs => [$inc] );

        my $dll_ext = $ctx->is_windows ? 'dll' : $ctx->is_apple ? 'dylib' : 'so';
        my $shared  = File::Spec->catfile(
            ( $ctx->is_windows ? $bin : $lib ),
            ( $ctx->is_windows ? "almath.$dll_ext" : "libalmath.$dll_ext" )
        );
        my $static  = File::Spec->catfile( $lib, $ctx->is_msvc ? 'almath.lib' : 'libalmath.a' );

        if ( $ctx->is_msvc ) {
            $ctx->run( 'link', '/nologo', '/DLL', "/OUT:$shared", $obj );
            $ctx->run( 'lib', '/nologo', "/OUT:$static", $obj );
        }
        else {
            my $cc = $Config{cc} // 'gcc';
            my @cmd = ( $cc, ( $ctx->is_apple ? '-dynamiclib' : '-shared' ), $obj, '-o', $shared );
            push @cmd, '-Wl,--out-implib,' . File::Spec->catfile( $lib, 'libalmath.dll.a' ) if $ctx->is_windows;
            $ctx->run(@cmd);
            my $ar = $Config{ar} // 'ar';
            $ctx->run( $ar, 'rcs', $static, $obj );
        }
        $ctx->add_defines('ALMATH_AVAILABLE=1');
    };
    RECIPE
close $rfh;
my $xeno = Xeno->new(
    store      => Xeno::Store->new( root_dir => $store_dir ),
    target_abi => Xeno->perl_abi,
    host_abi   => Xeno->perl_abi,
    xeno_dirs  => [$xeno_dir],
    repo_dir   => '',
    no_system  => true
);

# Test mb_args & mb_args_from_meta
my %mb = $xeno->mb_args('almath');
ok ref( $mb{include_dirs} ) eq 'ARRAY' && @{ $mb{include_dirs} },        'mb_args returns include_dirs';
ok scalar( grep {/ALMATH_AVAILABLE=1/} @{ $mb{extra_compiler_flags} } ), 'mb_args forwards defines in extra_compiler_flags';
ok scalar( grep {/almath/} @{ $mb{extra_linker_flags} } ),               'mb_args returns library in extra_linker_flags';
my $meta_path = File::Spec->catfile( $tmp, 'META.json' );
Xeno::Util::write_json( $meta_path,
    { name => 'Test-MB', version => '0.01', 'meta-spec' => { version => 2 }, x_xeno => { schema_version => 1, requires => ['almath'] } } );
my %meta_mb = $xeno->mb_args_from_meta($meta_path);
is \%meta_mb, \%mb, 'mb_args_from_meta matches mb_args';

# Test Xeno::Alien->for(...) instance API
my $alien = Xeno::Alien->for( 'almath', xeno => $xeno );
is $alien->version,      '2.1.0', 'Xeno::Alien version matches';
is $alien->install_type, 'share', 'Xeno::Alien install_type is share for sandbox';
ok $alien->is_share, 'is_share true';
like $alien->cflags,      qr[ALMATH_AVAILABLE=1],       'Alien cflags includes define';
like $alien->libs,        qr[almath],                   'Alien libs includes almath';
like $alien->libs_static, qr[libalmath\.a|almath\.lib], 'Alien libs_static resolves static archive';
ok scalar( $alien->dynamic_libs ) >= 1, 'Alien dynamic_libs returns shared library';
ok scalar( $alien->bin_dir ) >= 1,      'Alien bin_dir returns bin directory';
my $inline = $alien->Inline('C');
ok defined $inline->{INC} && defined $inline->{LIBS}, 'Inline() returns INC and LIBS';

# Test subclassed Alien::Test::ALMath + Xeno::Probe->probe_alien discovery
{

    package Alien::Test::ALMath {
        use parent 'Xeno::Alien';
        sub xeno_spec     {'almath@^2.0'}
        sub xeno_instance {$xeno}
    }
}
is Alien::Test::ALMath->version, '2.1.0', 'Subclassed Alien::Test::ALMath->version works';
like Alien::Test::ALMath->cflags, qr[ALMATH_AVAILABLE=1], 'Subclassed Alien cflags works';
my %eumm = Alien::Test::ALMath->xs_args;
ok defined $eumm{INC} && ref( $eumm{LIBS} ) eq 'ARRAY', 'Alien xs_args works for ExtUtils::MakeMaker';
my %mb_from_alien = Alien::Test::ALMath->mb_args;
is \%mb_from_alien, \%mb, 'Alien mb_args works for Module::Build';
my $probe  = Xeno::Probe->new( target_abi => Xeno->perl_abi, host_abi => Xeno->perl_abi );
my $probed = $probe->probe('alien::Test::ALMath');
is $probed,          D(),     'Xeno::Probe discovers Xeno::Alien subclasses via alien::';
is $probed->version, '2.1.0', 'Probed Alien version matches';

# Optional live Module::Build smoke test if Module::Build is installed
if ( eval { require Module::Build; 1 } ) {
    my $mb_dir = File::Spec->catdir( $tmp, 'mb_dist' );
    make_path( File::Spec->catdir( $mb_dir, 'lib', 'MBTest' ) );
    open my $mfh, '>:raw', File::Spec->catfile( $mb_dir, 'lib', 'MBTest.pm' ) or die $!;
    print {$mfh} "package MBTest; our \$VERSION = '0.01'; 1;\n";
    close $mfh;
    my $build = Module::Build->new(
        module_name   => 'MBTest',
        dist_abstract => 'Test',
        dist_author   => 'Test <test@example.com>',
        dist_version  => '0.01',
        license       => 'perl',
        quiet         => 1,
        %mb
    );
    ok $build isa Module::Build, 'Module::Build->new accepts Xeno->mb_args cleanly';
}
#
done_testing();
