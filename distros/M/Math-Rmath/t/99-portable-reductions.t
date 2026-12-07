use v5.36;
use Test::More;
use Math::Rmath;
use Config;
use Cwd qw(abs_path);
use ExtUtils::CBuilder;
use File::Spec;
use File::Temp qw(tempdir);

# Only these standalone executables may use long-double format flags. Never
# rebuild Perl, the XS module, or libm with an emulated floating-point ABI.
subtest 'standalone reduction probes' => sub {
    my $dir = tempdir(CLEANUP=>1);
    my $cc = $ENV{CC} // $Config{cc};
    my $builder = ExtUtils::CBuilder->new(quiet=>1,config=>{cc=>$cc,ld=>$cc});
    my $flags = join(' ', '-std=c11 -fno-fast-math',
        $ENV{CFLAGS} // '', $ENV{CPPFLAGS} // '', $ENV{NIX_CFLAGS_COMPILE} // '');
    my $run_probe = sub ($name,$extra) {
        my $object = $builder->compile(
            source=>'maint/reduction-probe.c',
            object_file=>File::Spec->catfile($dir,"reduction-$name$Config{obj_ext}"),
            include_dirs=>[abs_path('include')],
            extra_compiler_flags=>"$flags $extra");
        my $exe = $builder->link_executable(objects=>$object,
            extra_linker_flags=>$^O eq 'MSWin32' ? '' : '-lm',
            exe_file=>File::Spec->catfile($dir,"reduction-$name"));
        is(system($exe),0,"$name reduction assertions pass");
    };
    $run_probe->('native','');

    # Test compiler capability separately: an error in the real reduction
    # probe must fail, not be mistaken for an unsupported compiler option.
    my $source = File::Spec->catfile($dir,'narrow-format.c');
    open my $out, '>', $source or die "$source: $!";
    print {$out} <<'C';
#include <float.h>
int main(void) {
    return !(LDBL_MAX_EXP == DBL_MAX_EXP && LDBL_MIN_EXP == DBL_MIN_EXP &&
        LDBL_MANT_DIG == DBL_MANT_DIG && sizeof(long double) == sizeof(double));
}
C
    close $out or die "$source: $!";
    my $narrow;
    for my $option ('','-mlong-double-64') {
        my $supported = eval {
            my $object = $builder->compile(source=>$source,
                object_file=>File::Spec->catfile($dir,"narrow-format$Config{obj_ext}"),
                extra_compiler_flags=>"$flags $option");
            my $exe = $builder->link_executable(objects=>$object,
                exe_file=>File::Spec->catfile($dir,'narrow-format'));
            system($exe) == 0 or die "Double-range long double unavailable with '$option'\n";
            1;
        };
        if ($supported) { $narrow = $option; last }
        note('Narrow-format capability check: '.$@);
    }
    if (defined $narrow) {
        $run_probe->('double-range',"$narrow -DRMATH_EXPECT_NARROW_LONG_DOUBLE");
    } elsif ($ENV{RMATH_REQUIRE_NARROW_REDUCTIONS}) {
        fail('required double-range long-double configuration is available');
    } else {
        SKIP: {
            skip 'compiler cannot build a standalone double-range long-double executable',1;
        }
    }
    done_testing;
};

sub near ($actual,$expected,$label) {
    cmp_ok(abs($actual/$expected-1),'<',5e-15,$label);
}
my $maximum = unpack('d>',pack('H*','7fefffffffffffff'));
for my $x ($maximum,-$maximum,1e308,-1e308,1e-308,-1e-308,5e-324,-5e-324) {
    for my $n (2,3,5,17) {
        my $v = mv([($x) x $n]);
        is($v->mean->to_scalar,$x,"constant mean $x, count $n");
        is($v->median->to_scalar,$x,"constant median $x, count $n");
        is($v->var->to_scalar,0,"constant variance $x, count $n");
        is($v->sd->to_scalar,0,"constant SD $x, count $n");
    }
}
is(mv(1e308,1e308)->sum->to_scalar,Inf,'true sum overflow remains infinity');
is(mv(-1e308,-1e308)->sum->to_scalar,-Inf,'negative true overflow');
for my $values (
    [1e308,1e308,-1e308],
    [-1e308,1e308,1e308],
    [1e308,-1e308,1e308],
) {
    is(mv($values)->sum->to_scalar,1e308,'finite sum after overflowing partial sum');
    near(mv($values)->mean->to_scalar,1e308/3,'finite cancellation mean');
}
for my $tiny (1,1e-308,5e-324) {
    for my $values ([1e308,$tiny,-1e308],[-1e308,1e308,$tiny],[$tiny,1e308,-1e308]) {
        is(mv($values)->sum->to_scalar,$tiny,'exact cancellation retains tiny residual');
        is(mv($values)->mean->to_scalar,$tiny/3,'mean retains or correctly rounds tiny residual');
    }
}
is(mv(1e16,1,-1e16)->sum->to_scalar,1,'ordinary cancellation accuracy');
is(mv(1e308,1.5e308)->median->to_scalar,1.25e308,'finite large even median');
is(mv(-1.5e308,-1e308)->median->to_scalar,-1.25e308,'finite negative even median');
is(mv(-1e308,1e308)->median->to_scalar,0,'opposite-sign median');
is(mv(5e-324,1e-323)->median->to_scalar,1e-323,'subnormal midpoint rounds once, ties even');
is(mv(0,5e-324)->median->to_scalar,0,'smallest midpoint rounds to even zero');
is(mv(5e-324,1e-323)->mean->to_scalar,1e-323,'subnormal mean ties even');
near(mv(-1e308,1e308)->sd->to_scalar,sqrt(2)*1e308,'huge but representable SD');
near(mv(0,1e-308)->sd->to_scalar,sqrt(.5)*1e-308,'subnormal nonzero SD');
near(mv(0,1e-200)->sd->to_scalar,sqrt(.5)*1e-200,'tiny SD without squaring underflow');
is(mv(-1e308,1e308)->var->to_scalar,Inf,'unrepresentable variance is infinity');
is(mv(0,1e-308)->var->to_scalar,0,'unrepresentable tiny variance is zero');
near(mv(1e16,1e16+2,1e16+2)->var->to_scalar,4/3,'analytical large-offset variance preserved');
for my $op (qw(sum mean median)) {
    is(mv(Inf,1)->$op->to_scalar,Inf,"$op positive infinity");
    is(mv(-Inf,1)->$op->to_scalar,-Inf,"$op negative infinity");
    ok(mv(-Inf,Inf)->$op->is_nan->to_scalar,"$op opposing infinities");
}
for my $op (qw(var sd)) {
    ok(mv(Inf,Inf)->$op->is_nan->to_scalar,"$op infinite observations remain NaN");
    ok(!defined(mv(1)->$op->to_scalar),"$op singleton remains NA");
}
for my $op (qw(sum mean median var sd)) {
    ok(!defined(mv(NA,NaN,1,3)->$op->to_scalar),"$op NA dominates NaN");
    ok(mv(NaN,1,3)->$op->is_nan->to_scalar,"$op NaN propagation");
}
is(mv(NA,NaN,1e308,1e308)->mean(na_rm=>1)->to_scalar,1e308,'missing removal with extreme mean');
is(mv()->sum->to_scalar,0,'empty sum');
ok(mv()->mean->is_nan->to_scalar,'empty mean');
done_testing;
