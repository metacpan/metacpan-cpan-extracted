use v5.36;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;
use Cwd qw(abs_path);
use ExtUtils::CBuilder;
use Scalar::Util qw(refaddr);
use Math::Rmath;
is(dexp(1,rate=>2)->to_scalar,2*exp(-2),'exponential R rate parameter');
cmp_ok(abs(pgamma(3,shape=>2,rate=>2)->to_scalar-pgamma(3,shape=>2,scale=>.5)->to_scalar),'<',1e-15,'gamma rate alias');
is_deeply(dnorm([0,1,2,3],mean=>[0,1])->to_arrayref,
    dnorm([0,0,2,2])->to_arrayref,'vectorized parameters');
cmp_ok(abs(qnorm(.975)->to_scalar-1.959963984540054),'<',1e-14,'normal quantile');
cmp_ok(abs(qnorm(log(.025),lower_tail=>0,log_p=>1)->to_scalar-1.959963984540054),'<',1e-14,'tail and log probability');
my $v = rnorm(100_000)->dnorm(log=>1)->pnorm;
is($v->length,100_000,'large native pipeline');
ok(!defined(dnorm(mv(NaN,NA))->at(1)),'NA remains bitmap missing');
ok(dnorm(NaN)->is_nan->to_scalar,'NaN remains a valid numeric NaN');
is_deeply((mv(NA,NaN)**0)->to_arrayref,[1,1],'R missing-value power identities');
is_deeply((mv(NA,NaN)&0)->to_arrayref,[0,0],'three-valued logical AND');
is_deeply((mv(NA,NaN)|1)->to_arrayref,[1,1],'three-valued logical OR');
is_deeply(abs(mv(-1,2))->to_arrayref,[1,2],'builtin abs overload stays native');
is_deeply(sqrt(mv(4,9))->to_arrayref,[2,3],'builtin sqrt overload stays native');
my $out = mv(9,9);
my $rng = Math::Rmath::RNG->new(seed=>42);
my $before = $rng->state;
eval { rnorm(2,sd=>[1,-1],out=>$out,rng=>$rng) };
isa_ok($@,'X::Rmath::Domain');
is_deeply($out->to_arrayref,[9,9],'parameter validation precedes out mutation');
is_deeply($rng->state,$before,'parameter validation precedes RNG consumption');
eval { $out->set(indices=>[0,99],values=>[1,1]) };
like("$@",qr/bounds/,'assignment invalid position');
is_deeply($out->to_arrayref,[9,9],'assignment validates all indices before writing');
my $counts = rmultinom(5,size=>100,prob=>[2,3,5]);
is($counts->length,15,'flat multinomial storage');
for my $i (0..4) {
    is($counts->slice(($i*3)..($i*3+2))->sum->to_scalar,100,"multinomial sample $i sums to size");
}
subtest 'shared probability slices preserve discrete draws and RNG state' => sub {
    local $Math::Rmath::RNG = Math::Rmath::RNG->new(seed=>456);
    my $active_state = scalar Random_seed();
    for my $offset (1,7,9) {
        # Ten elements cross a bitmap byte boundary even when the view starts
        # after the first byte. Poison values outside the slice must be ignored.
        my @plain = (.1,.2,.3,.4,.5,.6,.7,.8,.9,1);
        my @boundary = grep {
            ($offset+$_)%8 == 7 || ($offset+$_)%8 == 0
        } 0..$#plain;
        for my $missing (0,1) {
            my @prob = @plain;
            $prob[$_] = NA for $missing ? @boundary : ();
            my $parent = mv([(NA) x $offset,@prob,-1,NA]);
            # Slice a slice as well, so the native offset must accumulate.
            my $outer = $parent->slice('1:'.($offset+9));
            my $view = $offset == 1 ? $outer :
                $outer->slice(($offset-1).':'.($offset+8));
            my $saved = $parent->to_arrayref;
            is($view->as_native->{data_ptr},
                $parent->as_native->{data_ptr}+8*$offset,'fixture shares offset data');
            is($view->as_native->{validity_bit_offset},$offset%8,'fixture bitmap offset');
            for my $case (
                ['rbinom',sub ($p,$r,$out) { rbinom(30,size=>12,prob=>$p,rng=>$r,out=>$out) }],
                ['rnbinom',sub ($p,$r,$out) { rnbinom(30,size=>4,prob=>$p,rng=>$r,out=>$out) }],
                ['rgeom',sub ($p,$r,$out) { rgeom(30,prob=>$p,rng=>$r,out=>$out) }],
            ) {
                my ($name,$draw) = @$case;
                my $label = "$name offset $offset missing $missing";
                my $r = Math::Rmath::RNG->new(seed=>1234);
                my $reference = $r->copy;
                my $out = mv([(99) x 30]);
                my $result = $draw->($view,$r,$out);
                is(refaddr($result),refaddr($out),"$label: supplied output");
                is_deeply($result->to_arrayref,
                    $draw->(\@prob,$reference,undef)->to_arrayref,"$label: same seeded draws");
                is_deeply($r->state,$reference->state,"$label: same post-call state");
                is_deeply($result->is_na->to_arrayref,
                    [map { defined($prob[$_%10]) ? 0 : 1 } 0..29],
                    "$label: missing bitmap recycles exactly");
                is_deeply($parent->to_arrayref,$saved,"$label: parent unchanged");
            }
        }
        my $parent = mv([(NA) x $offset,@plain,-1,NA]);
        my $view = $parent->slice("$offset:".($offset+9));
        my $saved = $parent->to_arrayref;
        my $r = Math::Rmath::RNG->new(seed=>1234);
        my $reference = $r->copy;
        my $out = mv([(99) x 30]);
        is(refaddr(rmultinom(3,size=>40,prob=>$view,rng=>$r,out=>$out)),
            refaddr($out),"multinomial offset $offset: supplied output");
        is_deeply($out->to_arrayref,
            rmultinom(3,size=>40,prob=>\@plain,rng=>$reference)->to_arrayref,
            "multinomial offset $offset: same seeded draws");
        is_deeply($r->state,$reference->state,"multinomial offset $offset: same post-call state");
        is_deeply($parent->to_arrayref,$saved,"multinomial offset $offset: parent unchanged");

        for my $case (
            (map { [$_,NA] } @boundary),
            [9,-.1], [9,1.1], [9,Inf], [9,-Inf], [9,NaN],
        ) {
            my ($position,$bad) = @$case;
            my @prob = @plain;
            $prob[$position] = $bad;
            my $parent = mv([(0.5) x $offset,@prob,.5]);
            my $view = $parent->slice("$offset:".($offset+9));
            my $saved = $parent->to_arrayref;
            # NA is propagated by scalar discrete generators, but rejected by
            # multinomial. Weights above one are legal only for multinomial.
            my @calls = (
                ['rmultinom',sub ($p,$r,$o) { rmultinom(3,size=>40,prob=>$p,rng=>$r,out=>$o) }],
            );
            @calls = () if defined($bad) && $bad == 1.1;
            if (defined($bad) && $bad == $bad) {
                push @calls,
                    ['rbinom',sub ($p,$r,$o) { rbinom(30,size=>12,prob=>$p,rng=>$r,out=>$o) }],
                    ['rnbinom',sub ($p,$r,$o) { rnbinom(30,size=>4,prob=>$p,rng=>$r,out=>$o) }],
                    ['rgeom',sub ($p,$r,$o) { rgeom(30,prob=>$p,rng=>$r,out=>$o) }];
            }
            for my $call (@calls) {
                my ($name,$draw) = @$call;
                my $label = "$name offset $offset bad ".(defined($bad) ? $bad : 'NA')." at $position";
                my @errors;
                for my $input (\@prob,$view) {
                    my $r = Math::Rmath::RNG->new(seed=>1234);
                    my $state = $r->state;
                    my $out = mv([(99) x 30]);
                    $out->set(indices=>[7,8,15,16],values=>NA);
                    my $saved_out = $out->to_arrayref;
                    eval { $draw->($input,$r,$out) };
                    my $error = $@;
                    isa_ok($error,'X::Rmath',"$label: rejected");
                    push @errors,ref($error);
                    is_deeply($out->to_arrayref,$saved_out,"$label: output and bitmap untouched");
                    is_deeply($r->state,$state,"$label: RNG untouched");
                }
                is($errors[1],$errors[0],"$label: same exception class as array");
            }
            is_deeply($parent->to_arrayref,$saved,'invalid probability parent unchanged');
        }
    }
    is_deeply(scalar Random_seed(),$active_state,'explicit RNG calls leave active RNG untouched');
};
for my $case (
    [[1e308,1e308],[1,1],'equal huge weights'],
    [[1e308,0,5e307,1e308,5e-324],[1,0,.5,1,0],'huge, zero and negligible weights'],
    [[0,5e-324,1e-323],[0,1,2],'subnormal weights'],
    [[0,1e308,1e-308,0],[0,1,0,0],'single dominant weight'],
) {
    my ($weights,$scaled,$label) = @$case;
    my $r = Math::Rmath::RNG->new(seed=>987);
    my $reference = Math::Rmath::RNG->new(seed=>987);
    my $input = mv($weights);
    my $out = MathVector->zeros(8*@$weights);
    my $result = rmultinom(8,size=>100,prob=>$input,rng=>$r,out=>$out);
    is(refaddr($result),refaddr($out),"$label: uses supplied output");
    is_deeply($result->to_arrayref,
        rmultinom(8,size=>100,prob=>$scaled,rng=>$reference)->to_arrayref,
        "$label: analytical rescaling agrees exactly");
    is_deeply($r->state,$reference->state,"$label: identical RNG consumption");
    is_deeply($input->to_arrayref,$weights,"$label: input is not mutated");
    my $values = $result->to_arrayref;
    for my $j (0..7) {
        my $sum = 0;
        for my $i (0..$#$weights) {
            my $value = $values->[$j*@$weights+$i];
            ok($value >= 0 && int($value) == $value,"$label: nonnegative integer count");
            is($value,0,"$label: zero-weight category") if !$scaled->[$i];
            $sum += $value;
        }
        is($sum,100,"$label: sample sums to size");
    }
}
my $zero_rng = Math::Rmath::RNG->new(seed=>123);
my $zero_state = $zero_rng->state;
is_deeply(rmultinom(2,size=>0,prob=>[1e308,1e308],rng=>$zero_rng)->to_arrayref,
    [0,0,0,0],'size zero returns zero counts with huge weights');
is_deeply(rmultinom(0,size=>10,prob=>[1e308,1e308],rng=>$zero_rng)->to_arrayref,
    [],'zero draws return empty storage with huge weights');
is_deeply($zero_rng->state,$zero_state,'zero size and zero draws consume no randomness');
is_deeply(rmultinom(2,size=>10,prob=>[1e308],rng=>$zero_rng)->to_arrayref,
    [10,10],'one huge category receives every count');
is_deeply($zero_rng->state,$zero_state,'one category consumes no randomness');

# Invalid inputs must fail before touching the output, RNG, or callbacks.
for my $weights ([],[0,0],[1,NA],[1,NaN],[1,Inf],[1,-Inf],[1,-1],
        [1e308,1e308,-1],[1e308,1e308,NA],[1e308,1e308,Inf]) {
    my $r = Math::Rmath::RNG->new(seed=>42);
    my $state = $r->state;
    my $out = mv([(9) x (2*@$weights)]);
    eval { rmultinom(2,size=>10,prob=>$weights,rng=>$r,out=>$out) };
    isa_ok($@,'X::Rmath::InvalidArgument','invalid multinomial weights');
    is_deeply($out->to_arrayref,[(9) x (2*@$weights)],'invalid weights leave output untouched');
    is_deeply($r->state,$state,'invalid weights leave RNG untouched');
}
for my $size (-1,.5,2147483648,Inf,NaN,NA) {
    eval { rmultinom(2,size=>$size,prob=>[1e308,1e308],rng=>$zero_rng) };
    like("$@",qr/size must be an integer/,'invalid size rejected with huge weights');
    is_deeply($zero_rng->state,$zero_state,'invalid size leaves RNG untouched');
}
my $shared_parent = mv(9,9,9,9);
for my $out (mv(9),$shared_parent->slice('0:3')) {
    my $saved = $out->to_arrayref;
    eval { rmultinom(2,size=>10,prob=>[1e308,1e308],rng=>$zero_rng,out=>$out) };
    like("$@",qr/wrong length|shared views/,'invalid output rejected with huge weights');
    is_deeply($out->to_arrayref,$saved,'invalid output remains untouched');
    is_deeply($zero_rng->state,$zero_state,'invalid output leaves RNG untouched');
}
my @callback_calls = (0,0);
my @callback_results;
for my $i (0,1) {
    my $r = Math::Rmath::RNG->new(kind=>'user-supplied',
        uniform=>sub { $callback_calls[$i]++; .25 });
    push @callback_results,rmultinom(3,size=>10,
        prob=>$i ? [1,1] : [1e308,1e308],rng=>$r)->to_arrayref;
}
is_deeply($callback_results[0],$callback_results[1],'huge weights preserve callback results');
is($callback_calls[0],$callback_calls[1],'huge weights preserve callback consumption');
ok($callback_calls[0] > 0,'callback was used');
my $bad_calls = 0;
my $bad_rng = Math::Rmath::RNG->new(kind=>'user-supplied',
    uniform=>sub { $bad_calls++; die "multinomial callback failed\n" });
eval { rmultinom(1,size=>10,prob=>[1e308,1e308,-1],rng=>$bad_rng) };
like("$@",qr/finite and nonnegative/,'invalid weights rejected before callback');
is($bad_calls,0,'invalid weights never invoke callback');
my $failed_out = mv(9,9);
eval { rmultinom(1,size=>10,prob=>[1e308,1e308],rng=>$bad_rng,out=>$failed_out) };
like("$@",qr/multinomial callback failed/,'multinomial callback exception propagated');
is_deeply($failed_out->to_arrayref,[9,9],'failed first draw is not committed');
is_deeply($zero_rng->state,$zero_state,'callback failure leaves separate RNG untouched');
my $recursive = Math::Rmath::RNG->new(kind=>'user-supplied',
    uniform=>sub { dnorm(0)->to_scalar });
eval { rmultinom(1,size=>10,prob=>[1e308,1e308],rng=>$recursive) };
like("$@",qr/Reentrant/,'multinomial callback reentrancy rejected');
is_deeply(runif(3,rng=>$zero_rng)->to_arrayref,
    runif(3,rng=>Math::Rmath::RNG->new(seed=>123))->to_arrayref,
    'native lock and RNG selection restored after callback failures');

# Compile the same normalization code with both the native accumulator and
# double alone. This exercises the overflow branch even on wide-long-double
# hosts, without altering Perl/libm's ABI or any vendored R source.
my $probe_dir = tempdir(CLEANUP=>1);
my $builder = ExtUtils::CBuilder->new(quiet=>1);
for my $narrow (0,1) {
    my $object = $builder->compile(
        source=>'maint/multinomial-probe.c',
        object_file=>File::Spec->catfile($probe_dir,"multinomial-$narrow.o"),
        include_dirs=>[abs_path('include')],
        extra_compiler_flags=>$narrow ? ['-DMV_TEST_DOUBLE_TOTAL'] : []);
    my $executable = $builder->link_executable(objects=>$object,
        exe_file=>File::Spec->catfile($probe_dir,"multinomial-$narrow"));
    is(system($executable),0,$narrow ?
        'production normalization passes with double-only range' :
        'production normalization passes with native long-double range');
}
for my $call (
    sub { runif(2,min=>2,max=>1) },
    sub { rmultinom(3,size=>10,prob=>[0,0]) },
    sub { rmultinom(3,size=>10,prob=>[1,NA]) },
    sub { rhyper(2,m=>1,n=>2,k=>4) },
    sub { qbeta(.5,shape1=>-1,shape2=>2) },
) { eval { $call->() }; ok($@,'invalid parameter rejected') }
done_testing;
