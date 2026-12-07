#!/usr/bin/env perl
# Report the real native compiler format; never emulate long double's ABI.
use v5.36;
use Config;
use ExtUtils::CBuilder;
use File::Spec;
use File::Temp qw(tempdir);

my $dir = tempdir(CLEANUP=>1);
my $source = File::Spec->catfile($dir,'fp-format.c');
open my $out, '>', $source or die "$source: $!";
print {$out} <<'C';
#include <float.h>
#include <stdio.h>
int main(void) {
    printf("Native floating-point formats (not the reduction-only narrow probe):\n");
    printf("FLT_RADIX=%d FLT_EVAL_METHOD=%d\n", FLT_RADIX, FLT_EVAL_METHOD);
    printf("double: sizeof=%zu DBL_MANT_DIG=%d DBL_MIN_EXP=%d DBL_MAX_EXP=%d\n",
        sizeof(double), DBL_MANT_DIG, DBL_MIN_EXP, DBL_MAX_EXP);
    printf("long double: sizeof=%zu LDBL_MANT_DIG=%d LDBL_MIN_EXP=%d LDBL_MAX_EXP=%d\n",
        sizeof(long double), LDBL_MANT_DIG, LDBL_MIN_EXP, LDBL_MAX_EXP);
    printf("LDBL_MANT_DIG == DBL_MANT_DIG: %s\n",
        LDBL_MANT_DIG == DBL_MANT_DIG ? "yes" : "no");
    return 0;
}
C
close $out or die "$source: $!";
# Match Makefile.PL's compiler and arithmetic-related flags, including Nix.
my $cc = $ENV{CC} // $Config{cc};
say "Native format report: OS=$^O Perl=$] arch=$Config{archname} compiler=$cc";
my $builder = ExtUtils::CBuilder->new(quiet=>1, config=>{cc=>$cc,ld=>$cc});
my $object = $builder->compile(source=>$source,
    extra_compiler_flags=>join(' ', '-std=c11 -fno-fast-math',
        $ENV{CFLAGS} // '', $ENV{CPPFLAGS} // '', $ENV{NIX_CFLAGS_COMPILE} // ''));
my $exe = $builder->link_executable(objects=>$object,
    exe_file=>File::Spec->catfile($dir,'fp-format'));
system($exe) == 0 or die "Native floating-point format report failed\n";
