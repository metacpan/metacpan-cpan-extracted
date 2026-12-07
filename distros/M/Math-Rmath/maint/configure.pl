# Binding author: Dr Suman Khanal. Extracted R kernels retain upstream authorship.
use v5.36;
use File::Path qw(make_path);

sub slurp ($path) {
    open my $f, '<', $path or die "$path: $!";
    local $/; return <$f>;
}
sub emit ($path, $content) {
    open my $f, '>', $path or die "$path: $!";
    print {$f} $content or die "$path: $!";
    close $f or die "$path: $!";
}
sub rmath_sources {
    my $make = slurp('vendor/R/src/nmath/standalone/Makefile.in');
    $make =~ /SOURCES_NMATH\s*=\s*\\(.*?)\nSOURCES =/s or die 'Upstream source manifest changed';
    return $1 =~ /(\w+\.c)/g;
}
sub configure_rmath {
    make_path('build');
    my $version = slurp('vendor/R/VERSION');
    $version =~ s/\s+\z//;
    die 'Invalid vendored R release version' unless $version =~ /\A\d+\.\d+\.\d+\z/;
    my $h = slurp('vendor/R/src/include/Rmath.h0.in');
    $h =~ s/\@PACKAGE_VERSION\@/$version/g;
    $h =~ s/\@RMATH_HAVE_WORKING_LOG1P\@/#define HAVE_WORKING_LOG1P 1/g;
    emit('build/Rmath.h', $h);
    my $config = <<'C';
#ifndef MATH_RMATH_CONFIG_H
#define MATH_RMATH_CONFIG_H
#define IEEE_754 1
#define HAVE_LOG1P 1
#define HAVE_WORKING_LOG1P 1
#define HAVE_EXPM1 1
#define HAVE_HYPOT 1
#define HAVE_NEARBYINT 1
#define HAVE_WORKING_ISFINITE 1
#define HAVE_LONG_DOUBLE 1
#define HAVE_VISIBILITY_ATTRIBUTE 1
#define HAVE_FLOOR 1
#define HAVE_FMOD 1
#define HAVE_LOG 1
#define HAVE_SQRT 1
#define HAVE_POW 1
#define SIZEOF_SIZE_T __SIZEOF_SIZE_T__
#endif
C
    emit('build/config.h', $config);
    emit('build/Rconfig.h', "#define HAVE_F77_UNDERSCORE 1\n#define IEEE_754 1\n#define R_INLINE inline\n");

    # The computational kernels are retained verbatim. Only interpreter glue
    # and the callback ABI are replaced; original source and notices are vendored.
    my $rng = slurp('vendor/R/src/main/RNG.c');
    my ($uniform) = $rng =~ /(double unif_rand\(void\).*?)(?=\/\* we must mask)/s;
    my ($fixup) = $rng =~ /(static double fixup\(double x\).*?)(?=\n\ndouble unif_rand)/s;
    my ($seeds) = $rng =~ /(static void FixupSeeds.*?)(?=\nstatic void RNG_Init)/s;
    my ($init) = $rng =~ /(static void RNG_Init\(RNGtype kind, Int32 seed\).*?)(?=\n    case USER_UNIF:)/s;
    $init .= "\n    default: croak(\"User RNG requires a callback\");\n    }\n}\n";
    my ($mt) = $rng =~ /(\/\* Period parameters \*\/.*?)(?=\nstatic void RNG_Init_R_KT\(Int32 seed\))/s;
    my ($index) = $rng =~ /(static R_INLINE double ru\(void\).*)/s;
    for ($fixup, $uniform, $seeds, $init, $mt, $index) {
        die "R $version RNG kernel extraction failed; review upstream changes" unless defined && length;
    }
    # The final index routine refers to Sample_kind; always R's modern rejection.
    $uniform =~ s/return \*\(\(double \*\) User_unif_fun\(\)\);/return mv_user_uniform();/;
    emit('build/rng-kernels.h', join("\n",
        "/* Kernels extracted from R $version RNG.c (GPL-2-or-later). */",
        $fixup, $uniform, $seeds, $init, $mt, $index));

    my $parallel = slurp('vendor/R/src/library/parallel/src/rngstream.c');
    my ($matrices) = $parallel =~ /(typedef uint_least64_t Uint64;.*?)(?=\nSEXP nextStream)/s;
    die "R $version jump matrix extraction failed" unless defined($matrices) && length($matrices);
    emit('build/jump-matrices.h', "/* R Core Team, GPL-2-or-later; see vendor source. */\n$matrices\n");

    require './lib/Math/Rmath/Registry.pm';
    my @spec = Math::Rmath::Registry::specs();
    my $dispatch = "/* Generated from the public API registry. */\n";
    $dispatch .= "static int mv_dispatch_arity(int op) {\n switch(op) {\n";
    for my $i (0 .. $#spec) {
        $dispatch .= "case $i: return ".scalar(@{$spec[$i]{params}}).";\n";
    }
    $dispatch .= "default: return -1;\n }\n}\n";
    $dispatch .= "static int mv_dispatch_random(int op) {\n switch(op) {\n";
    for my $i (0 .. $#spec) {
        $dispatch .= "case $i: return ".($spec[$i]{mode} eq 'r' ? 1 : 0).";\n";
    }
    $dispatch .= "default: return 0;\n }\n}\n";
    $dispatch .= "static double mv_dispatch(int op, const double *a, int lt, int lp) {\n switch(op) {\n";
    for my $i (0 .. $#spec) {
        my $s = $spec[$i];
        my @args = map { "a[$_]" } 0 .. $#{$s->{params}};
        push @args, 'lp' if $s->{mode} eq 'd';
        push @args, 'lt', 'lp' if $s->{mode} eq 'p' || $s->{mode} eq 'q';
        my $prepare = $s->{family} eq 'wilcox' && $s->{mode} ne 'r' ?
            'mv_wilcox_prepare(a[1],a[2]); ' : '';
        my $call = $s->{family} eq 'unif' ? "mv_$s->{c}" : $s->{c};
        $dispatch .= "case $i: ${prepare}return $call(" . join(',', @args) . ");\n";
    }
    $dispatch .= "default: croak(\"Unknown native operation\");\n }\n return NAN;\n}\n";
    emit('build/dispatch.h', $dispatch);
}
1;
