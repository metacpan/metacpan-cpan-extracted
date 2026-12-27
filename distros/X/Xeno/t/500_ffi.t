use v5.40;
use experimental qw[builtin];
use Test2::V0;
use Config     qw[%Config];
use File::Path qw[make_path];
use File::Spec;
use File::Temp qw[tempdir];
use blib;
use Xeno;
use Xeno::Store;

BEGIN {
    plan skip_all => 'Affix is not installed'         unless eval { require Affix;              1 };
    plan skip_all => 'ExtUtils::CBuilder is required' unless eval { require ExtUtils::CBuilder; 1 };
    my $cb = ExtUtils::CBuilder->new( quiet => 1 );
    plan skip_all => 'No working C compiler detected' unless $cb->have_compiler;
}
my $tmp       = tempdir( CLEANUP => 1 );
my $store_dir = File::Spec->catdir( $tmp, 'store' );
my $xeno_dir  = File::Spec->catdir( $tmp, 'xenofiles' );
make_path($xeno_dir);

# Base C shared library xenofile (tinymath)
my $tinymath_pl = File::Spec->catfile( $xeno_dir, 'tinymath.pl' );
open my $fh1, '>:raw', $tinymath_pl or die $!;
print {$fh1} <<~'RECIPE';
        use v5.40;
        use Config     qw[%Config];
        use File::Path qw[make_path];
        use File::Spec ();
        use Xeno::Recipe;

        name 'tinymath';
        kind 'library';
        driver 'custom';
        add_version '1.0.0' => {};

        on_install sub ($ctx) {
            require ExtUtils::CBuilder;
            my $inc = File::Spec->catdir( $ctx->stage_dir, 'include' );
            my $lib = File::Spec->catdir( $ctx->stage_dir, 'lib' );
            my $bin = File::Spec->catdir( $ctx->stage_dir, 'bin' );
            make_path( $inc, $lib, $bin );

            open my $hfh, '>:raw', File::Spec->catfile( $inc, 'tinymath.h' ) or die $!;
            print {$hfh} <<'H';
        #ifndef TINYMATH_H
        #define TINYMATH_H
        #ifdef _WIN32
        #  define TINY_API __declspec(dllexport)
        #else
        #  define TINY_API
        #endif
        TINY_API int tiny_add(int a, int b);
        #endif
        H
            close $hfh;

            my $src = File::Spec->catfile( $ctx->build_dir, 'tinymath.c' );
            open my $sfh, '>:raw', $src or die $!;
            print {$sfh} <<'C';
        #include "tinymath.h"
        int tiny_add(int a, int b) {
            return a + b;
        }
        C
            close $sfh;

            my $cb      = ExtUtils::CBuilder->new( quiet => 1 );
            my $obj     = $cb->compile( source => $src, include_dirs => [$inc] );
            my $is_pe   = $ctx->is_windows || $ctx->is_plat(qw[cygwin msys]);
            my $dll_ext = $is_pe ? 'dll' : $ctx->is_apple ? 'dylib' : 'so';
            my $out_lib = File::Spec->catfile(
                ( $is_pe ? $bin : $lib ),
                ( $is_pe ? "tinymath.$dll_ext" : "libtinymath.$dll_ext" )
            );

            if ( $ctx->is_msvc ) {
                my $implib = File::Spec->catfile( $lib, 'tinymath.lib' );
                $ctx->run( 'link', '/nologo', '/DLL', "/OUT:$out_lib", "/IMPLIB:$implib", $obj );
            }
            else {
                my $cc = $Config{cc} // 'gcc';
                my @cmd = ( $cc, ( $ctx->is_apple ? '-dynamiclib' : '-shared' ), $obj, '-o', $out_lib );
                push @cmd, '-Wl,--out-implib,' . File::Spec->catfile( $lib, 'libtinymath.dll.a' ) if $is_pe;
                $ctx->run(@cmd);
            }
        };
        RECIPE
close $fh1;

# Consumer shared library xenofile (tinycalc) dynamically linked to tinymath
my $tinycalc_pl = File::Spec->catfile( $xeno_dir, 'tinycalc.pl' );
open my $fh2, '>:raw', $tinycalc_pl or die $!;
print {$fh2} <<~'RECIPE';
        use v5.40;
        use Config     qw[%Config];
        use File::Path qw[make_path];
        use File::Spec ();
        use Xeno::Recipe;

        name 'tinycalc';
        kind 'library';
        driver 'custom';
        add_version '1.0.0' => {};
        add_deps 'tinymath';

        on_install sub ($ctx) {
            require ExtUtils::CBuilder;
            my $dep = $ctx->dep('tinymath') // die "Missing tinymath dep\n";
            my $inc = File::Spec->catdir( $ctx->stage_dir, 'include' );
            my $lib = File::Spec->catdir( $ctx->stage_dir, 'lib' );
            my $bin = File::Spec->catdir( $ctx->stage_dir, 'bin' );
            make_path( $inc, $lib, $bin );

            my $src = File::Spec->catfile( $ctx->build_dir, 'tinycalc.c' );
            open my $sfh, '>:raw', $src or die $!;
            print {$sfh} <<'C';
        #ifdef _WIN32
        #  define CALC_API __declspec(dllexport)
        #else
        #  define CALC_API
        #endif
        int tiny_add(int a, int b);
        CALC_API int tiny_double_sum(int a, int b) {
            return tiny_add(a, b) * 2;
        }
        C
            close $sfh;

            my $cb      = ExtUtils::CBuilder->new( quiet => 1 );
            my $obj     = $cb->compile( source => $src, include_dirs => [ $dep->include_dirs ] );
            my $is_pe   = $ctx->is_windows || $ctx->is_plat(qw[cygwin msys]);
            my $dll_ext = $is_pe ? 'dll' : $ctx->is_apple ? 'dylib' : 'so';
            my $out_lib = File::Spec->catfile(
                ( $is_pe ? $bin : $lib ),
                ( $is_pe ? "tinycalc.$dll_ext" : "libtinycalc.$dll_ext" )
            );
            my @lflags = $dep->link_flags_list(
                msvc  => $ctx->is_msvc,
                os    => $ctx->os,
                rpath => !$is_pe,
            );

            if ( $ctx->is_msvc ) {
                my $implib = File::Spec->catfile( $lib, 'tinycalc.lib' );
                $ctx->run( 'link', '/nologo', '/DLL', "/OUT:$out_lib", "/IMPLIB:$implib", $obj, @lflags );
            }
            else {
                my $cc = $Config{cc} // 'gcc';
                my @cmd = ( $cc, ( $ctx->is_apple ? '-dynamiclib' : '-shared' ), $obj, '-o', $out_lib );
                push @cmd, '-Wl,--out-implib,' . File::Spec->catfile( $lib, 'libtinycalc.dll.a' ) if $is_pe;
                push @cmd, @lflags;
                $ctx->run(@cmd);
            }
        };
        RECIPE
close $fh2;

# Install via Xeno, activate runtime env, and call via Affix
my $xeno = Xeno->new(
    store      => Xeno::Store->new( root_dir => $store_dir ),
    target_abi => Xeno->perl_abi,
    host_abi   => Xeno->perl_abi,
    xeno_dirs  => [$xeno_dir],
    repo_dir   => '',
    no_system  => true
);
my $receipt = $xeno->install('tinycalc');
ok $receipt isa Xeno::Receipt, 'Installed tinycalc receipt';
my ($dll) = grep {/tinycalc\.(?:dll|so|dylib)\z/i} $receipt->ffi_libs;
ok defined $dll && -f $dll, "Found tinycalc shared library: " . ( $dll // 'undef' );
local %ENV = %ENV;
$xeno->activate_env($receipt);
my $lib_handle = Affix::load_library($dll);
is $lib_handle, D(), 'Affix::load_library succeeded with transitive dep env active';
my $fn = Affix::wrap( $lib_handle, 'tiny_double_sum', [ Affix::Int(), Affix::Int() ], Affix::Int() );
is $fn->( 8, 13 ), 42, 'Affix FFI call across two sandboxed shared libraries returned 42';
#
done_testing();
