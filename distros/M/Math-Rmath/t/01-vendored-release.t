use v5.36;
use Test::More;

sub read_text ($path) {
    open my $file, '<', $path or die "$path: $!";
    local $/;
    return <$file>;
}

my $version = read_text('vendor/R/VERSION');
$version =~ s/\s+\z//;
is($version,'4.6.2','vendored source identifies the requested release');
like(read_text('vendor/R/SVN-REVISION'),qr/^Revision: 90784$/m,'upstream revision retained');
like(read_text('build/Rmath.h'),qr/^#define R_VERSION_STRING "\Q$version\E"$/m,
    'generated Mathlib header uses the vendored version');
like(read_text('build/rng-kernels.h'),qr/Kernels extracted from R \Q$version\E RNG\.c/,
    'generated RNG kernels identify the vendored version');
ok(!-e 'vendor/R/src/include/R_ext/PrtUtil.h','removed upstream header is not retained');
ok(!-e 'vendor/R/src/include/R_ext/ObjectTable.h','unused interpreter header is excluded');
my @headers=qw(Boolean.h Print.h Random.h RS.h);
my %present_headers=map {m{([^/]+)\z}; $1=>1}
    glob 'vendor/R/src/include/R_ext/*.h';
is_deeply(\%present_headers,{map {$_=>1} @headers},
    'only the four standalone R_ext dependencies are retained');
ok(-f 'vendor/R/src/include/R_ext/Makefile.in','upstream Makefile reference retained separately');
ok(-f 'vendor/R/src/nmath/standalone/test.c','upstream standalone test program retained as requested');
ok(-f 'vendor/R/src/nmath/standalone/sunif.c','upstream standalone RNG retained as requested');
require './maint/configure.pl';
my @kernels=rmath_sources();
my %kernels=map {$_=>1} @kernels;
my @present=glob 'vendor/R/src/nmath/*.c';
is(scalar(@present),scalar(@kernels),'top-level C files match upstream standalone kernel count');
my @unexpected=grep {my ($name)=m{([^/]+)\z}; !$kernels{$name}} @present;
is_deeply(\@unexpected,[],'no unused top-level C files outside the kernel manifest');
ok(!(grep {!-f "vendor/R/src/nmath/$_"} @kernels),'all required kernel sources retained');
ok(-f 'vendor/R/src/nmath/snorm.c','included normal-generator source retained');
ok(-f 'vendor/R/src/main/RNG.c','extracted uniform-generator source retained');
ok(-f 'vendor/R/src/library/parallel/src/rngstream.c','extracted stream-jump source retained');
done_testing;
