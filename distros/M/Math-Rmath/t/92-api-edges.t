use v5.36;
use Test::More;
use Scalar::Util qw(refaddr);
use Math::Rmath;

sub fails ($code,$label,$class='X::Rmath') {
    my $ok = eval { $code->(); 1 };
    ok(!$ok && ref($@) && $@->isa($class),$label);
}
sub near ($x,$y,$label) {
    cmp_ok(abs($x-$y),'<',1e-12*(1+abs($y)),$label);
}
sub invoke ($name,@args) {
    no strict 'refs'; &{"Math::Rmath::$name"}(@args);
}
subtest 'analytical special-function identities and boundaries' => sub {
    for my $case (
        [gamma=>5,24], [lgamma=>5,log(24)],
        [digamma=>1,-.5772156649015329], [trigamma=>1,1.6449340668482264],
        [psigamma=>1,1.6449340668482264,deriv=>1],
        [beta=>2,1/12,b=>3], [lbeta=>2,log(1/12),b=>3],
        [choose=>5,10,k=>2], [lchoose=>5,log(10),k=>2],
        [besselI=>0,1,nu=>0], [besselJ=>0,1,nu=>0],
        [besselK=>1,.4210244382407083,nu=>0],
        [besselY=>1,.08825696421567696,nu=>0],
        [round=>2.5,2], [signif=>1234,1200,digits=>2],
        [trunc=>-1.9,-1], [floor=>-1.9,-2], [ceiling=>-1.9,-1],
        [sign=>-2,-1], [sinpi=>.5,1], [cospi=>1,-1], [tanpi=>.25,1],
        [log1pmx=>1,log(2)-1], [log1pexp=>1000,1000],
        [log1mexp=>2,log(1-exp(-2))], [lgamma1p=>2,log(2)],
        [logspace_add=>log(.2),log(.5),logy=>log(.3)],
        [logspace_sub=>log(.5),log(.3),logy=>log(.2)],
        [pow1p=>.5,2.25,y=>2], [abs=>-2,2], [sqrt=>4,2],
        [exp=>1,exp(1)], [log=>2,log(2)],
        [log1p=>1,log(2)], [expm1=>1,exp(1)-1],
    ) {
        my ($name,$x,$expected,@args) = @$case;
        near(invoke($name,$x,@args)->to_scalar,$expected,"$name analytical fixture");
    }
    is(log1mexp(0)->to_scalar,-Inf,'log1mexp zero boundary');
    is(log1mexp(Inf)->to_scalar,0,'log1mexp infinite boundary');
    ok(log1mexp(-1)->is_nan->to_scalar,'negative log1mexp input is NaN');
    ok(tanpi(.5)->is_nan->to_scalar,'tanpi half-integer pole');
    ok(Math::Rmath::sqrt(-1)->is_nan->to_scalar,'negative sqrt is numeric NaN');
    is(Math::Rmath::log(0)->to_scalar,-Inf,'log zero boundary');
    ok(gamma(0)->is_nan->to_scalar,'gamma pole is NaN under Mathlib rules');
    fails(sub { psigamma(1,deriv=>-1) },'negative derivative');
    fails(sub { psigamma(1,deriv=>.5) },'fractional derivative');
};

subtest 'logspace pair accuracy and special-value precedence' => sub {
    my $eps = 2**-52;
    my $ln2 = log(2);
    my $maximum = unpack('d>',pack('H*','7fefffffffffffff'));
    for my $name (qw(logspace_add logspace_sub)) {
        my $add = $name eq 'logspace_add';
        # Each fixture is [description, logx, logy, expected, absolute bound].
        # Bounds allow a few libm ulps, not the ordinary near() helper's
        # absolute floor: returning zero for a tiny correction MUST fail.
        my @cases;
        for my $x (0,1000,-1000,1e308,-1e308,$maximum,-$maximum) {
            my $expected = $add ? $x+$ln2 : -Inf;
            push @cases,["equal finite logs $x",$x,$x,$expected,
                $add ? 8*$eps*(1+abs($expected)) : 0];
        }
        for my $gap (2**-52,1e-20,1e-300,5e-324) {
            # log(1-exp(-d)) = log(d)-d/2+O(d^2), while
            # log(1+exp(-d)) = log(2)-d/2+O(d^2).
            # Here d <= 2^-52, so the omitted term is below these bounds.
            my $expected = ($add ? $ln2 : log($gap))-$gap/2;
            push @cases,["nearly equal logs, gap $gap",0,-$gap,$expected,
                8*$eps*(1+abs($expected))];
        }
        for my $gap (37,700) {
            # With p=exp(-gap), log(1 +/- p) = +/- p+O(p^2).
            # Even at gap=37 the relative truncation error is < 2^-54.
            my $p = exp(-$gap);
            push @cases,["dominant first operand, gap $gap",0,-$gap,
                $add ? $p : -$p,8*$eps*$p];
            push @cases,["dominant second operand, gap $gap",-$gap,0,
                $add ? $p : NaN,8*$eps*$p];
        }
        for my $x (1000,-1000) {
            push @cases,["shifted nearly equal logs $x",$x,$x-2**-40,
                $x+($add ? $ln2 : log(2**-40))-2**-41,8*$eps*abs($x)];
        }
        for my $delta (-2**-50,0,2**-50) {
            # Straddle R_Log1_Exp's -log(2) branch boundary.
            push @cases,["half-mass boundary $delta",0,-$ln2+$delta,
                $add ? log(1.5)+$delta/3 : -$ln2-$delta,16*$eps];
        }
        push @cases,
            ['extreme finite separation',$maximum,-$maximum,$maximum,0],
            ['reversed extreme separation',-$maximum,$maximum,
                $add ? $maximum : NaN,0],
            ['tiny reversed subtraction',0,2**-52,
                $add ? $ln2+2**-53 : NaN,8*$eps];

        # Lock down the binding's bitmap NA precedence, separately from
        # numeric NaN. Equal infinities produce NaN in the vendored kernels;
        # do not replace that behavior with a mathematical limiting value.
        my @values = (NA,NaN,-Inf,0,Inf);
        my @labels = qw(NA NaN -Inf zero +Inf);
        my $expected = $add ? [
            [NA,NA,NA,NA,NA],
            [NA,NaN,NaN,NaN,NaN],
            [NA,NaN,NaN,0,Inf],
            [NA,NaN,0,$ln2,Inf],
            [NA,NaN,Inf,Inf,NaN],
        ] : [
            [NA,NA,NA,NA,NA],
            [NA,NaN,NaN,NaN,NaN],
            [NA,NaN,NaN,NaN,NaN],
            [NA,NaN,0,-Inf,NaN],
            [NA,NaN,Inf,Inf,NaN],
        ];
        for my $i (0..$#values) {
            for my $j (0..$#values) {
                push @cases,["$labels[$i] with $labels[$j]",
                    $values[$i],$values[$j],$expected->[$i][$j],8*$eps];
            }
        }
        my $check = sub ($result,$fixtures,$form) {
            is($result->length,scalar @$fixtures,"$name $form length");
            is_deeply($result->is_na->to_arrayref,
                [map { !defined($_->[3]) || $_->[3] != $_->[3] ? 1 : 0 } @$fixtures],
                "$name $form missing mask");
            is_deeply($result->is_nan->to_arrayref,
                [map { defined($_->[3]) && $_->[3] != $_->[3] ? 1 : 0 } @$fixtures],
                "$name $form numeric NaN mask excludes NA");
            for my $i (0..$#$fixtures) {
                my ($label,undef,undef,$want,$bound) = @{$fixtures->[$i]};
                my $got = $result->at($i);
                next if !defined($want) || $want != $want; # masks checked above
                if (abs($want) == Inf) {
                    is($got,$want,"$name $form $label infinity sign");
                } else {
                    ok(defined($got) && $got == $got && abs($got) != Inf &&
                        abs($got-$want) <= $bound,"$name $form $label")
                        or diag('got '.($got // 'NA')."; expected $want +/- $bound");
                }
            }
        };
        for my $case (@cases) {
            my ($label,$x,$y) = @$case;
            $check->(invoke($name,$x,logy=>$y),[$case],"scalar $label");
            $check->(invoke($name,logx=>$x,logy=>$y),[$case],"named $label");
            $check->(mv($x)->$name(logy=>$y),[$case],"scalar method $label");
        }
        my $x = mv([map { $_->[1] } @cases]);
        my $y = mv([map { $_->[2] } @cases]);
        $check->(invoke($name,$x,logy=>$y),\@cases,'paired vectors');
        $check->($x->$name(logy=>$y),\@cases,'vector method');
        my @zero_x = grep { defined($_->[1]) && $_->[1] == 0 } @cases;
        $check->(invoke($name,0,logy=>[map { $_->[2] } @zero_x]),
            \@zero_x,'scalar logx broadcast');
        my @zero_y = grep { defined($_->[2]) && $_->[2] == 0 } @cases;
        $check->(invoke($name,[map { $_->[1] } @zero_y],logy=>0),
            \@zero_y,'scalar logy broadcast');
    }
};

subtest 'every summary free function and method' => sub {
    my %expected = (sum=>10,mean=>2.5,min=>1,max=>4,median=>2.5,
        var=>5/3,sd=>sqrt(5/3),logspace_sum=>log(exp(1)+exp(2)+exp(3)+exp(4)));
    for my $name (qw(sum mean min max median var sd logspace_sum)) {
        near(mv(1,2,3,4)->$name->to_scalar,$expected{$name},"$name normal");
        near(invoke($name,mv(1,2,3,4))->to_scalar,$expected{$name},"$name free form");
        ok(!defined(mv(1,NA,NaN)->$name->to_scalar),"$name NA takes precedence");
        ok(mv(1,NaN)->$name->is_nan->to_scalar,"$name NaN propagation");
        near(mv(1,NA,NaN,2,3,4)->$name(na_rm=>1)->to_scalar,
            $expected{$name},"$name missing removal");
        is(mv()->$name->length,1,"$name empty reduction is scalar");
        fails(sub { mv(1)->$name(unknown=>1) },"$name rejects unknown option");
        fails(sub { mv(1)->$name(na_rm=>2) },"$name validates flag");
    }
    for my $name (qw(quantile quantiles)) {
        is_deeply(mv(1,2,3,4)->$name(probs=>[0,.5,1])->to_arrayref,[1,2.5,4],"$name endpoints");
        is_deeply(invoke($name,mv(1,2),probs=>[0,1])->to_arrayref,[1,2],"$name free form");
        ok(mv(1,NA)->$name(.5)->is_na->to_scalar,"$name missing observations");
        is(mv(1,NA)->$name(.5,na_rm=>1)->to_scalar,1,"$name remove missing");
        ok(mv()->$name(.5)->is_na->to_scalar,"$name empty observations");
        for my $bad (-1,2,NA,NaN) {
            fails(sub { mv(1,2)->$name(probs=>[$bad]) },"$name invalid probability");
        }
        fails(sub { mv(1,2)->$name(type=>1) },"$name rejects unsupported type",'X::Rmath::Unsupported');
    }
    is(IQR([1,2,3,4])->to_scalar,1.5,'IQR free form');
    is(mv(1,NA,2,3,4)->IQR(na_rm=>1)->to_scalar,1.5,'IQR removes missing');
    ok(mv()->IQR->is_na->to_scalar,'empty IQR');
    fails(sub { mv(1,2)->IQR(type=>9) },'IQR unsupported type');
};

subtest 'quantile probability validation respects shared slice offsets' => sub {
    local $Math::Rmath::RNG = Math::Rmath::RNG->new(seed=>731);
    my $state = scalar Random_seed();
    for my $offset (1,7,9) {
        for my $log_p (0,1) {
            my @prob = $log_p ? (-Inf,-4,-3,-2,-1,-.5,-.2,-.1,-.01,0) :
                (0,.01,.1,.2,.3,.4,.5,.8,.9,1);
            # Distribution quantiles propagate NA/NaN; summary quantiles
            # instead reject them. Exercise both sides of each bitmap boundary.
            for my $missing (0,1,2) {
                my @plain = @prob;
                $plain[$_] = $missing == 1 ? NA : NaN for $missing ? grep {
                    ($offset+$_)%8 == 7 || ($offset+$_)%8 == 0
                } 0..$#plain : ();
                my $parent = mv([(NA) x $offset,@plain,2,NA]);
                my $view = $parent->slice("$offset:".($offset+9));
                my $saved = $parent->to_arrayref;
                for my $name (qw(qnorm qbinom)) {
                    my @options = (log_p=>$log_p,lower_tail=>0,
                        $name eq 'qbinom' ? (size=>10,prob=>.4) : ());
                    my $out = mv([(99) x 10]);
                    is(refaddr(invoke($name,$view,@options,out=>$out)),refaddr($out),
                        "$name offset $offset log $log_p missing $missing: supplied output");
                    is_deeply($out->to_arrayref,invoke($name,\@plain,@options)->to_arrayref,
                        "$name offset $offset log $log_p missing $missing: array parity");
                    is_deeply($out->is_na->to_arrayref,mv(\@plain)->is_na->to_arrayref,
                        "$name preserves bitmap missingness");
                    is_deeply($out->is_nan->to_arrayref,mv(\@plain)->is_nan->to_arrayref,
                        "$name preserves numeric NaN distinction");
                }
                is_deeply($parent->to_arrayref,$saved,'distribution quantiles preserve parent');
            }
            for my $bad ($log_p ? (.1,Inf) : (-.1,1.1,-Inf,Inf)) {
                my @plain = @prob;
                $plain[9] = $bad; # Late failure must not partially fill out.
                my $parent = mv([(0) x $offset,@plain,0]);
                my $view = $parent->slice("$offset:".($offset+9));
                my $saved = $parent->to_arrayref;
                for my $name (qw(qnorm qbinom)) {
                    my @errors;
                    for my $input (\@plain,$view) {
                        my $out = mv(99,99,99,99,99,99,99,NA,NA,99);
                        my $saved_out = $out->to_arrayref;
                        eval { invoke($name,$input,log_p=>$log_p,out=>$out,
                            $name eq 'qbinom' ? (size=>10,prob=>.4) : ()) };
                        my $error = $@;
                        isa_ok($error,'X::Rmath::InvalidArgument',"$name invalid probability rejected");
                        push @errors,ref($error);
                        is_deeply($out->to_arrayref,$saved_out,"$name invalid probability leaves output untouched");
                        is_deeply(scalar Random_seed(),$state,"$name invalid probability leaves RNG untouched");
                    }
                    is($errors[1],$errors[0],"$name sliced and plain exception classes match");
                }
                is_deeply($parent->to_arrayref,$saved,'invalid distribution quantiles preserve parent');
            }
        }
        for my $name (qw(quantile quantiles)) {
            my @plain = (0,.01,.1,.2,.3,.4,.5,.8,.9,1);
            my $parent = mv([(NA) x $offset,@plain,2,NA]);
            my $view = $parent->slice("$offset:".($offset+9));
            my $data = mv(9,1,5,3,7);
            my $saved = $data->to_arrayref;
            is_deeply($data->$name(probs=>$view)->to_arrayref,
                $data->$name(probs=>\@plain)->to_arrayref,"$name offset $offset: array parity");
            is_deeply(invoke($name,$data,probs=>$view)->to_arrayref,
                $data->$name(probs=>\@plain)->to_arrayref,"$name offset $offset: free form parity");
            for my $position (grep {
                ($offset+$_)%8 == 7 || ($offset+$_)%8 == 0
            } 0..9) {
                for my $bad (NA,NaN,-.1,1.1,-Inf,Inf) {
                    my @invalid = @plain;
                    $invalid[$position] = $bad;
                    my $parent = mv([(0.5) x $offset,@invalid,.5]);
                    my $view = $parent->slice("$offset:".($offset+9));
                    for my $input (\@invalid,$view) {
                        fails(sub { $data->$name(probs=>$input) },
                            "$name rejects invalid probability at offset $offset position $position",
                            'X::Rmath::InvalidArgument');
                    }
                    is_deeply($view->is_na->to_arrayref,mv(\@invalid)->is_na->to_arrayref,
                        "$name validation preserves missing bitmap");
                    is_deeply($view->is_nan->to_arrayref,mv(\@invalid)->is_nan->to_arrayref,
                        "$name validation preserves numeric NaN distinction");
                }
            }
            is_deeply($data->to_arrayref,$saved,"$name preserves observations");
            is_deeply($parent->to_arrayref,[(NA) x $offset,@plain,2,NA],
                "$name preserves valid probability parent");
        }
    }
    is_deeply(scalar Random_seed(),$state,'all quantile calls leave active RNG untouched');
};

subtest 'constructors, conversions, mutation, filtering, sorting' => sub {
    ok(!defined(NA),'NA constant'); ok(NaN != NaN,'NaN constant');
    is(Inf,9**9**9,'Inf constant'); is(true,1,'true constant'); is(false,0,'false constant');
    is_deeply(MathVector->zeros(0)->to_arrayref,[],'empty zeros');
    fails(sub { MathVector->zeros(-1) },'invalid zeros size');
    is_deeply(MathVector->from(NA,1)->to_arrayref,[NA,1],'from preserves NA');
    fails(sub { MathVector->from({}) },'from rejects hash');
    is(mv()->length,0,'empty length');
    is_deeply([mv()->to_list],[],'empty explicit list');
    fails(sub { mv()->to_scalar },'empty scalar conversion');
    is(mv(NA)->to_scalar,NA,'missing scalar conversion');
    is(mv(NA)->at(-1),NA,'negative scalar index preserves NA');
    fails(sub { mv(1)->at(.5) },'fractional index');
    my $v = mv(1,2,3);
    my $copy = $v->copy;
    $copy->set(indices=>0,values=>NA);
    is($v->at(0),1,'copy independent of source');
    is_deeply($v->slice([])->to_arrayref,[],'empty gather');
    fails(sub { $v->slice('0:2:0') },'zero slice stride');
    fails(sub { $v->set(indices=>[0,99],values=>NA) },'assignment checks every index');
    is_deeply($v->to_arrayref,[1,2,3],'failed assignment did not write');
    is_deeply($v->where([0,NA,1])->to_arrayref,[NA,3],'unknown condition selects NA');
    fails(sub { $v->where([1,0]) },'inexact mask recycling');
    is_deeply(select($v,sub($x,$i){$i==1})->to_arrayref,[2],'select free form');
    is_deeply($v->select(sub{0})->to_arrayref,[],'select none');
    is_deeply($v->select_map(sub($x,$i){$i==1 ? NA : $x*2})->to_arrayref,
        [2,NA,6],'select_map maps missing');
    for my $name (qw(select select_map)) {
        fails(sub { $v->$name('not callback') },"$name validates callback");
        eval { $v->$name(sub { die "original callback exception\n" }) };
        like("$@",qr/original callback exception/,"$name propagates exception");
        is(mv()->$name(sub { die 'must not run' })->length,0,"$name empty vector");
    }
    my $owned = mv(1,2);
    is(refaddr($owned->inplace),refaddr($owned),'inplace returns self');
    is(refaddr($owned->not_inplace),refaddr($owned),'not_inplace returns self');
    is_deeply($owned->dnorm->to_arrayref,dnorm([1,2])->to_arrayref,'not_inplace transform');
    is_deeply($owned->to_arrayref,[1,2],'not_inplace prevents writes');
    my $descriptor = $owned->as_native;
    is($descriptor->{length},2,'as_native descriptor length');
    ok(-f Math::Rmath::include_dir().'/Native.h','include_dir points to shipped header');
    for my $name (qw(sort argsort order)) {
        my $result = $name eq 'sort' ? [1,2,2] : [1,0,2];
        is_deeply(mv(2,1,2)->$name->to_arrayref,$result,"$name stable normal values");
        is_deeply(invoke($name,[2,1,2])->to_arrayref,$result,"$name qualified free form");
        is(mv(NA,NaN)->$name->length,0,"$name all missing default");
        is(mv(NA,NaN)->$name(na_last=>1)->length,2,"$name retain missing");
        is(mv()->$name->length,0,"$name empty");
        fails(sub { $v->$name(decreasing=>2) },"$name invalid flag");
    }
    for my $option ('length','length_out') {
        is_deeply(seq(3,9,$option=>0)->to_arrayref,[],"seq $option zero");
        is_deeply(seq(3,9,$option=>1)->to_arrayref,[3],"seq $option one");
    }
    fails(sub { seq(0,1,by=>0) },'seq rejects zero step');
    fails(sub { seq(0,Inf,length=>2) },'seq rejects infinite endpoint');
};

subtest 'RNG controls and multinomial boundaries' => sub {
    for my $kind ('Mersenne-Twister',"L'Ecuyer-CMRG",'Wichmann-Hill','Marsaglia-Multicarry',
        'Super-Duper','Knuth-TAOCP','Knuth-TAOCP-2002') {
        my $rng = Math::Rmath::RNG->new(kind=>$kind,seed=>0);
        is($rng->kind,$kind,"$kind kind");
        ok($rng->supports('state'),"$kind supports state");
        ok(!$rng->supports('unknown'),"$kind unknown capability false");
        is(refaddr($rng->set_seed(-2147483647)),refaddr($rng),"$kind seed setter returns self");
        my $saved = $rng->state; my $copy = $rng->copy;
        is_deeply(runif(4,rng=>$rng)->to_arrayref,runif(4,rng=>$copy)->to_arrayref,"$kind copy replay");
        is_deeply($rng->state($saved),$saved,"$kind restore result");
        fails(sub { $rng->state([0]) },"$kind rejects malformed state");
        fails(sub { $rng->set_seed(2147483648) },"$kind rejects oversized seed");
        if ($kind eq "L'Ecuyer-CMRG") {
            ok($rng->supports('streams') && $rng->supports('substreams'),'CMRG supports jumps');
            is(refaddr($rng->next_stream),refaddr($rng),'next_stream returns self');
            is(refaddr($rng->next_substream),refaddr($rng),'next_substream returns self');
        } else {
            fails(sub { $rng->next_substream },'non-CMRG substream rejected','X::Rmath::Unsupported');
        }
    }
    local $Math::Rmath::RNG = Math::Rmath::RNG->new(seed=>123);
    set_seed(42); my $saved = scalar Random_seed();
    my $expected = runif(3)->to_arrayref;
    Random_seed($saved);
    is_deeply(runif(3)->to_arrayref,$expected,'Random_seed restores full stream');
    is(RNGkind(),"Mersenne-Twister",'RNGkind getter');
    RNGkind("L'Ecuyer-CMRG"); set_seed(42);
    $saved = scalar Random_seed();
    is_deeply(scalar nextRNGStream($saved),scalar nextRNGStream($saved),'functional stream deterministic');
    is_deeply(scalar nextRNGSubStream($saved),scalar nextRNGSubStream($saved),'functional substream deterministic');
    is_deeply(scalar Random_seed(),$saved,'functional jumps leave active state intact');
    fails(sub { RNGkind('not a kind') },'unknown generator kind');
    my $custom = Math::Rmath::RNG->new(kind=>'user-supplied',uniform=>sub{.5});
    ok(!$custom->supports('state'),'callback does not advertise state');
    fails(sub { $custom->copy },'callback clone unsupported','X::Rmath::Unsupported');
    fails(sub { $custom->state },'callback state unsupported','X::Rmath::Unsupported');
    for my $u (0,1,-.1,1.1,NA,NaN,Inf) {
        my $bad = Math::Rmath::RNG->new(kind=>'user-supplied',uniform=>sub{$u});
        fails(sub { runif(1,rng=>$bad) },'callback must return finite open-unit value');
    }
    is_deeply(rmultinom(2,size=>0,prob=>[1,0])->to_arrayref,[0,0,0,0],'zero-size multinomial');
    is_deeply(rmultinom(2,size=>3,prob=>[1])->to_arrayref,[3,3],'one category multinomial');
    is(rmultinom(0,size=>3,prob=>[1,2])->length,0,'zero draws multinomial');
    for my $prob ([],[0,0],[1,-1],[1,NA],[1,NaN],[Inf,1]) {
        fails(sub { rmultinom(1,size=>3,prob=>$prob) },'invalid multinomial weights');
    }
    fails(sub { rmultinom(1,size=>.5,prob=>[1]) },'noninteger multinomial size');
};
done_testing;
