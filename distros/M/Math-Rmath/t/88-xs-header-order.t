use v5.36;
use Test::More;
use Config;
use Cwd qw(abs_path);
use File::Spec;
use File::Temp qw(tempdir);
use ExtUtils::ParseXS;
use ExtUtils::CBuilder;

sub contents ($path) {
    open my $fh,'<:raw',$path or die "$path: $!";
    local $/; return <$fh>;
}
for my $path ('Rmath.xs','include/vector.h') {
    my $source=contents($path);
    my $perl=index($source,'#include "perl.h"');
    my ($system)=$source =~ /^(#include <[^>]+>)/m;
    ok($perl >= 0 && defined($system) && $perl < index($source,$system),
        "$path includes Perl before system/Rmath headers");
}

subtest 'strict C11 XS compilation without incidental feature flags' => sub {
    plan skip_all=>'GNU libc feature-visibility regression'
        unless $Config{d_gnulibc} && $Config{d_gnulibc} eq 'define';
    my $dir=tempdir(CLEANUP=>1);
    my $source=File::Spec->catfile($dir,'strict-xs.c');
    ExtUtils::ParseXS::process_file(filename=>'Rmath.xs',output=>$source,prototypes=>0);
    my $cc=$ENV{CC} // $Config{cc};
    my $undefs='-U_GNU_SOURCE -U_REENTRANT -U_THREAD_SAFE '.
        '-U_POSIX_C_SOURCE -U_XOPEN_SOURCE -U_DEFAULT_SOURCE';
    my $builder;
    {
        # CBuilder places its configured ccflags AFTER extra_compiler_flags.
        # Cancel feature flags there, or the host's -D_GNU_SOURCE wins again.
        local $ENV{CFLAGS}='';
        $builder=ExtUtils::CBuilder->new(quiet=>1,
            config=>{cc=>$cc,ccflags=>"$Config{ccflags} $undefs"});
    }
    # Compile only: keep the host Perl ABI/config intact, but remove command-line
    # feature exposure that a threaded build happens to supply. Perl's config.h
    # must get a chance to enable its features before libc's first header.
    my $flags=join(' ',$ENV{CFLAGS}//'',$ENV{CPPFLAGS}//'',
        $ENV{NIX_CFLAGS_COMPILE}//'',
        '-std=c11 -fno-fast-math -DMATHLIB_STANDALONE -DHAVE_CONFIG_H');
    my $ok=eval {
        $builder->compile(source=>$source,
            object_file=>File::Spec->catfile($dir,"strict-xs$Config{obj_ext}"),
            include_dirs=>[map {abs_path($_)} qw(build include vendor/R/src/include vendor/R/src/nmath)],
            extra_compiler_flags=>$flags);
        1;
    };
    ok($ok,'actual XS compiles when Perl establishes feature visibility') or diag($@);
    done_testing;
};
done_testing;
