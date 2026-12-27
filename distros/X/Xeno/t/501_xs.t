use v5.40;
use experimental qw[builtin];
use Test2::V0;
use Config qw[%Config];
use DynaLoader;
use File::Path qw[make_path];
use File::Spec;
use File::Temp qw[tempdir];
use blib;
use Xeno;
use Xeno::Store;
use Xeno::Util;
#
BEGIN {
    plan skip_all => 'ExtUtils::CBuilder is required' unless eval { require ExtUtils::CBuilder; 1 };
    plan skip_all => 'ExtUtils::ParseXS is required'  unless eval { require ExtUtils::ParseXS;  1 };
    my $cb = ExtUtils::CBuilder->new( quiet => 1 );
    plan skip_all => 'No working C compiler detected' unless $cb->have_compiler;
}
my $tmp       = tempdir( CLEANUP => 1 );
my $store_dir = File::Spec->catdir( $tmp, 'store' );
my $xeno_dir  = File::Spec->catdir( $tmp, 'xenofiles' );
my $xs_work   = File::Spec->catdir( $tmp, 'xs_ext' );
make_path( $xeno_dir, $xs_work );

# Create a tiny C shared library xenofile
my $xenofile_pl = File::Spec->catfile( $xeno_dir, 'xsmath.pl' );
open my $rfh, '>:raw', $xenofile_pl or die $!;
print {$rfh} <<~'RECIPE';
    use v5.40;
    use Config     qw[%Config];
    use File::Path qw[make_path];
    use File::Spec ();
    use Xeno::Recipe;

    name 'xsmath';
    kind 'library';
    driver 'custom';
    add_version '1.0.0' => {};

    on_install sub ($ctx) {
        require ExtUtils::CBuilder;
        my $inc = File::Spec->catdir( $ctx->stage_dir, 'include' );
        my $lib = File::Spec->catdir( $ctx->stage_dir, 'lib' );
        my $bin = File::Spec->catdir( $ctx->stage_dir, 'bin' );
        make_path( $inc, $lib, $bin );

        open my $hfh, '>:raw', File::Spec->catfile( $inc, 'xsmath.h' ) or die $!;
        print {$hfh} <<~'H';
            #ifndef XSMATH_H
            #define XSMATH_H
            #ifdef _WIN32
            #  define XSM_API __declspec(dllexport)
            #else
            #  define XSM_API
            #endif
            XSM_API int xsm_mul(int a, int b);
            #endif
            H
        close $hfh;

        my $src = File::Spec->catfile( $ctx->build_dir, 'xsmath.c' );
        open my $sfh, '>:raw', $src or die $!;
        print {$sfh} <<~'C';
            #include "xsmath.h"
            int xsm_mul(int a, int b) {
                return a * b;
            }
            C
        close $sfh;

        my $cb      = ExtUtils::CBuilder->new( quiet => 1 );
        my $obj     = $cb->compile( source => $src, include_dirs => [$inc] );
        my $is_dll_plat = $ctx->is_windows || $ctx->os eq 'cygwin' || $ctx->os eq 'msys';
        my $dll_ext     = $is_dll_plat ? 'dll' : $ctx->is_apple ? 'dylib' : 'so';
        my $dll_prefix  = $ctx->os eq 'cygwin' ? 'cyg' : $ctx->is_windows ? '' : 'lib';
        my $out_lib     = File::Spec->catfile(
            ( $is_dll_plat ? $bin : $lib ),
            "${dll_prefix}xsmath.$dll_ext"
        );

        if ( $ctx->is_msvc ) {
            my $implib = File::Spec->catfile( $lib, 'xsmath.lib' );
            $ctx->run( 'link', '/nologo', '/DLL', "/OUT:$out_lib", "/IMPLIB:$implib", $obj );
        }
        else {
            my $cc = $Config{cc} // 'gcc';
            my @cmd = ( $cc, ( $ctx->is_apple ? '-dynamiclib' : '-shared' ), $obj, '-o', $out_lib );
            push @cmd, '-Wl,--out-implib,' . File::Spec->catfile( $lib, 'libxsmath.dll.a' ) if $is_dll_plat;
            chmod 0755, $out_lib if $ctx->os eq 'cygwin';
            $ctx->run(@cmd);
        }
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

# Verify xs_args & xs_args_from_meta
my %xs_args = $xeno->xs_args('xsmath');
like( $xs_args{INC}, qr/include/, 'xs_args returns INC path' );
ok( ref( $xs_args{LIBS} ) eq 'ARRAY' && @{ $xs_args{LIBS} }, 'xs_args returns LIBS arrayref' );
my $meta_path = File::Spec->catfile( $tmp, 'META.json' );
Xeno::Util::write_json( $meta_path,
    { name => 'Test-XS', version => '0.01', 'meta-spec' => { version => 2 }, x_xeno => { schema_version => 1, requires => ['xsmath'] } } );
my %meta_xs = $xeno->xs_args_from_meta($meta_path);
is( $meta_xs{INC},  $xs_args{INC},  'xs_args_from_meta INC matches xs_args' );
is( $meta_xs{LIBS}, $xs_args{LIBS}, 'xs_args_from_meta LIBS matches xs_args' );

# Compile and load a real Perl XS extension linked against xsmath
my $xs_file = File::Spec->catfile( $xs_work, 'TinyXS.xs' );
my $c_file  = File::Spec->catfile( $xs_work, 'TinyXS.c' );
open my $xfh, '>:raw', $xs_file or die $!;
print {$xfh} <<~'XS';
    #define PERL_NO_GET_CONTEXT
    #include "EXTERN.h"
    #include "perl.h"
    #include "XSUB.h"
    #include "xsmath.h"

    MODULE = Xeno::Test::TinyXS  PACKAGE = Xeno::Test::TinyXS

    PROTOTYPES: DISABLE

    int
    xsm_mul(int a, int b)
        CODE:
            RETVAL = xsm_mul(a, b);
        OUTPUT:
            RETVAL
    XS
close $xfh;
ExtUtils::ParseXS->new->process_file( filename => $xs_file, output => $c_file );
is -f $c_file, T(), 'Generated TinyXS.c via ExtUtils::ParseXS';
my $r       = $xeno->receipt( 'xsmath', abi => Xeno->perl_abi );
my $is_msvc = ( Xeno->perl_abi->is_windows && !Xeno->perl_abi->is_mingw ) ? true : false;
my $cb      = ExtUtils::CBuilder->new( quiet => 1 );
my @cflags  = ( ( map { $is_msvc ? "/D$_" : "-D$_" } $r->defines ), $r->cflags );
my @lflags  = $r->link_flags_list( msvc => $is_msvc, os => Xeno->perl_abi->os );
my $obj     = $cb->compile( source => $c_file, include_dirs => [ $r->include_dirs ], extra_compiler_flags => \@cflags );
my $xs_dll  = $cb->link( objects => [$obj], module_name => 'Xeno::Test::TinyXS', extra_linker_flags => \@lflags );
is defined $xs_dll && -f $xs_dll, T(), 'Linked XS shared library: ' . $xs_dll;
local %ENV = %ENV;
$xeno->activate_env('xsmath');
my $libref = DynaLoader::dl_load_file( $xs_dll, 0 ) or die "dl_load_file($xs_dll) failed: " . DynaLoader::dl_error();
END { DynaLoader::dl_unload_file($libref) if defined $libref; }
my $boot = DynaLoader::dl_find_symbol( $libref, 'boot_Xeno__Test__TinyXS' ) or die "Missing boot symbol: " . DynaLoader::dl_error();
DynaLoader::dl_install_xsub( 'Xeno::Test::TinyXS::bootstrap', $boot, $xs_dll );
Xeno::Test::TinyXS::bootstrap();
is Xeno::Test::TinyXS::xsm_mul( 6, 7 ), 42, 'XS extension linked against Xeno library returned 42';
#
done_testing();
