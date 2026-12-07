use v5.36;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;
use ExtUtils::CBuilder;
use Config;
use Math::Rmath;

my ($spec)=grep { $_->{name} eq 'tanpi' } Math::Rmath::Registry::specs();
is($spec->{c},'Rtanpi','tanpi dispatch explicitly selects the upstream R implementation');

subtest 'R tangent pole and quarter-period semantics' => sub {
    for my $x (-2.5,-1.5,-.5,.5,1.5,2.5) {
        ok(tanpi($x)->is_nan->to_scalar,"tanpi($x) is NaN, not a system-libm infinity");
    }
    is_deeply(tanpi([-1.25,-.25,.25,1.25])->to_arrayref,[-1,-1,1,1],
        'quarter-period values are exact');
    is_deeply(tanpi([-2,-1,0,1,2])->to_arrayref,[(0)x5],'integer values are zero');
    ok(tanpi(undef)->is_na->to_scalar,'NA remains NA');
    ok(tanpi(NaN)->is_nan->to_scalar,'numeric NaN remains NaN');
    done_testing;
};

subtest 'an earlier-loaded system tanpi cannot replace R semantics' => sub {
    plan skip_all=>'LD_PRELOAD regression is specific to the Linux loader'
        unless $^O eq 'linux';
    my $dir=tempdir('rmath-system-math-XXXXXX',TMPDIR=>1,CLEANUP=>1);
    my $source=File::Spec->catfile($dir,'system_tanpi.c');
    open my $out,'>:raw',$source or die "$source: $!";
    print {$out} <<'C' or die $!;
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
/* A deliberately incompatible earlier-loaded libm symbol. */
double tanpi(double x) { (void)x; return INFINITY; }
__attribute__((constructor)) static void record_preload(void) {
    const char *path = getenv("RMATH_TANPI_TEST_MARKER");
    if (path) {
        FILE *out = fopen(path, "wb");
        if (out) { fputs("preloaded\n", out); fclose(out); }
    }
}
C
    close $out or die $!;
    my $builder=ExtUtils::CBuilder->new(quiet=>1);
    my $object=$builder->compile(source=>$source);
    my $library=$builder->link(objects=>$object,module_name=>'RmathSystemTanpi',
        lib_file=>File::Spec->catfile($dir,"system_tanpi.$Config{dlext}"));
    my $script=File::Spec->catfile($dir,'check system tanpi.pl');
    open $out,'>:raw',$script or die "$script: $!";
    print {$out} <<'PERL' or die $!;
use v5.36;
use Math::Rmath;
for my $x (-1.5,-.5,.5,1.5) {
    die "System tanpi replaced R semantics at $x\n"
        unless tanpi($x)->is_nan->to_scalar;
}
die "System tanpi replaced a quarter-period value\n"
    unless tanpi(.25)->to_scalar == 1 && tanpi(-.25)->to_scalar == -1;
PERL
    close $out or die $!;
    my $marker=File::Spec->catfile($dir,'preloaded.txt');
    {
        local $ENV{RMATH_TANPI_TEST_MARKER}=$marker;
        # Scope the interposer to this child only. No ABI/precision flags are
        # changed for Perl, XS, Mathlib or any other test process.
        local $ENV{LD_PRELOAD}=join(' ',
            defined($ENV{LD_PRELOAD}) && length($ENV{LD_PRELOAD}) ? $ENV{LD_PRELOAD} : (),
            $library);
        is(system($^X,'-Mblib',$script),0,'R tangent semantics survive real ELF interposition');
    }
    my $loaded='';
    if (open my $in,'<:raw',$marker) { local $/; $loaded=<$in>; close $in }
    is($loaded,"preloaded\n",'control confirms the incompatible library was actually preloaded');
    done_testing;
};
done_testing;
