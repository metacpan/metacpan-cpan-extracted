use v5.36;
use Test::More;
use File::Temp qw(tempfile);
use Math::Rmath;

my $R = $ENV{RMATH_RSCRIPT};
plan skip_all => 'Set RMATH_RSCRIPT to run comparisons against an installed R' unless $R && -x $R;
my @cases;
sub rvalue ($v) {
    return 'c('.join(',',map { defined($_) ? $_ : 'NA_real_' } @$v).')' if ref($v) eq 'ARRAY';
    return $v;
}
sub add ($name,$input,$parameters) {
    my @pairs = map { ($_,$parameters->{$_}) } keys %$parameters;
    my $rargs = join(',',rvalue($input),map {
        my $name = $_; $name =~ s/_/./g;
        "$name=".rvalue($parameters->{$_});
    } keys %$parameters);
    push @cases,["$name($rargs)",sub { no strict 'refs'; &{"Math::Rmath::$name"}($input,@pairs)->to_arrayref }];
}
my @families = (
    ['norm',{mean=>[0,2],sd=>[1,3]}], ['unif',{min=>-2,max=>4}],
    ['gamma',{shape=>2,rate=>.5}], ['beta',{shape1=>2,shape2=>4}],
    ['lnorm',{meanlog=>.5,sdlog=>.7}], ['chisq',{df=>3}],
    ['f',{df1=>3,df2=>8}], ['t',{df=>7}],
    ['binom',{size=>10,prob=>.4}], ['cauchy',{location=>.5,scale=>2}],
    ['exp',{rate=>2}], ['geom',{prob=>.3}],
    ['hyper',{m=>8,n=>12,k=>5}], ['nbinom',{size=>3,prob=>.4}],
    ['pois',{lambda=>3}], ['weibull',{shape=>2,scale=>3}],
    ['logis',{location=>.5,scale=>2}], ['wilcox',{m=>4,n=>6}],
    ['signrank',{n=>5}], ['chisq',{df=>3,ncp=>2}],
    ['beta',{shape1=>2,shape2=>4,ncp=>1}], ['f',{df1=>3,df2=>8,ncp=>2}],
    ['t',{df=>7,ncp=>-.5}], ['nbinom',{size=>3,mu=>4}],
);
for my $f (@families) {
    add("d$f->[0]",[0,1,2,3],$f->[1]);
    add("p$f->[0]",[0,1,2,3],$f->[1]);
    add("q$f->[0]",[.05,.25,.75,.95],$f->[1]);
    add("p$f->[0]",[0,1,2,3],{%{$f->[1]},lower_tail=>0,log_p=>1});
    add("r$f->[0]",4,$f->[1]);
}
add('rmultinom',4,{size=>10,prob=>[.2,.3,.5]});
# R's own enormous raw-weight sum is not portable either. Use analytically
# equivalent small weights for those references, and compare counts AND the
# full post-draw state exactly. Ordinary weights remain unscaled in R.
for my $case (
    [[.2,.3,.5],'c(.2,.3,.5)'],
    [[2,3,5],'c(2,3,5)'],
    [[0,.2,0,.3,.5],'c(0,.2,0,.3,.5)'],
    [[1e308,1e308],'c(1,1)'],
    [[1e308,0,5e307,1e308,5e-324],'c(1,0,.5,1,0)'],
    [[0,5e-324,1e-323],'c(0,5e-324,1e-323)'],
    [[0,1e308,1e-308,0],'c(0,1,0,0)'],
    [[1e308],'1'],
) {
    my ($weights,$rprob) = @$case;
    for my $kind ('Mersenne-Twister',"L'Ecuyer-CMRG") {
        push @cases,[
            "{RNGkind(\"$kind\");set.seed(987);x<-rmultinom(8,100,$rprob);c(x,.Random.seed)}",
            sub {
                my $rng = Math::Rmath::RNG->new(kind=>$kind,seed=>987);
                my $x = rmultinom(8,size=>100,prob=>$weights,rng=>$rng);
                [@{$x->to_arrayref},@{$rng->state}];
            },
            'exact',
        ];
    }
}
add('ptukey',[1,2,3,4],{nmeans=>4,df=>20});
add('qtukey',[.05,.25,.75,.95],{nmeans=>4,df=>20});
add('tanpi',[-2,-1.5,-1,-.5,-.25,0,.25,.5,1,1.5,2],{});
for my $s (
    ['gamma',[.5,1,2,3],{}], ['lgamma',[.5,1,2,3],{}],
    ['digamma',[.5,1,2,3],{}], ['trigamma',[.5,1,2,3],{}],
    ['psigamma',[.5,1,2,3],{deriv=>2}],
    ['beta',[1,2,3,4],{b=>3}], ['lbeta',[1,2,3,4],{b=>3}],
    ['choose',[4,5,6,7],{k=>2}], ['lchoose',[4,5,6,7],{k=>2}],
    ['besselI',[.5,1,2,3],{nu=>.5}], ['besselK',[.5,1,2,3],{nu=>.5,expon_scaled=>1}],
    ['besselJ',[.5,1,2,3],{nu=>.5}], ['besselY',[.5,1,2,3],{nu=>.5}],
    ['round',[1.235,2.125,-1.235,4.444],{digits=>2}],
    ['signif',[123.4,.001234,-123.4,4.444],{digits=>3}],
) { add(@$s) }

for my $kind ('Mersenne-Twister',"L'Ecuyer-CMRG",'Wichmann-Hill','Marsaglia-Multicarry',
    'Super-Duper','Knuth-TAOCP','Knuth-TAOCP-2002') {
    my $rkind = $kind;
    my $rng = Math::Rmath::RNG->new(kind=>$kind,seed=>123);
    for my $s (['runif',{},14],['rnorm',{},14],['rbinom',{size=>10,prob=>.4},12],
        ['rgamma',{shape=>2,scale=>3},12], ['rpois',{lambda=>4},12]) {
        my ($name,$p,$n) = @$s;
        my @pairs = map { ($_,$p->{$_}) } keys %$p;
        my $args = join(',', $n,map { "$_=$p->{$_}" } keys %$p);
        # Each case independently initializes and consumes the same prefix.
        push @cases, [
            "{RNGkind(\"$rkind\");set.seed(123);$name($args)}",
            sub { no strict 'refs'; $rng->set_seed(123); &{"Math::Rmath::$name"}($n,@pairs,rng=>$rng)->to_arrayref }
        ];
    }
    push @cases, [
        "{RNGkind(\"$rkind\");set.seed(123);runif(7);.Random.seed}",
        sub { $rng->set_seed(123); runif(7,rng=>$rng); $rng->state }
    ];
}
for my $sub (0,1) {
    my $method = $sub ? 'nextRNGSubStream' : 'nextRNGStream';
    push @cases,["{RNGkind(\"L'Ecuyer-CMRG\");set.seed(123);parallel::$method(.Random.seed)}",
        sub { my $r = Math::Rmath::RNG->new(kind=>"L'Ecuyer-CMRG",seed=>123); $sub ? $r->next_substream : $r->next_stream; $r->state }];
}
# All random-distribution cases independently use a fixed seed in both languages.
for my $case (@cases) {
    next unless $case->[0] =~ /\Ar\w+\(/;
    my $original = $case->[1];
    $case->[0] = "{RNGkind(\"Mersenne-Twister\");set.seed(987);$case->[0]}";
    $case->[1] = sub {
        local $Math::Rmath::RNG = Math::Rmath::RNG->new(seed=>987);
        $original->();
    };
}
for my $kind ('Mersenne-Twister',"L'Ecuyer-CMRG",'Knuth-TAOCP-2002') {
    push @cases,[
        "{RNGkind(\"Mersenne-Twister\");set.seed(314);RNGkind(\"$kind\");.Random.seed}",
        sub {
            local $Math::Rmath::RNG = Math::Rmath::RNG->new(seed=>314);
            RNGkind($kind); scalar Random_seed();
        }
    ];
}
for my $name (qw(dnorm pnorm qnorm)) {
    add($name,[NA,NaN,.5],{});
}
push @cases, [
    'c(1 %% Inf,-1 %% -Inf,-1 %% Inf,1 %% 1e-308)',
    sub { (mv(1,-1,-1,1) % mv(Inf,-Inf,Inf,1e-308))->to_arrayref },
], [
    'median(c(5e-324,1e-323))',
    sub { mv(5e-324,1e-323)->median->to_arrayref },
];
# Quotient-boundary comparisons are circular at the divisor's endpoints.
# A host with LDBL_MANT_DIG == DBL_MANT_DIG need not agree bitwise with R
# built with wider intermediates. Interior and binary boundary cases below
# still require exact results; only these four decimal endpoints use a bound.
push @cases, [
    'c(1,-1,1,-1) %% c(.1,.1,-.1,-.1)',
    sub { (mv(1,-1,1,-1)%mv(.1,.1,-.1,-.1))->to_arrayref },
    'modulo-boundary',
], [
    'c(1-2^-53,1,1+2^-52,-(1-2^-53),-(1+2^-52)) %% .25',
    sub { (mv(1-2**-53,1,1+2**-52,-(1-2**-53),-(1+2**-52))%.25)->to_arrayref },
    'exact',
], [
    'c(NA_real_,NaN,Inf,-Inf,1,1) %% c(1,1,1,1,0,NaN)',
    sub { (mv(NA,NaN,Inf,-Inf,1,1)%mv(1,1,1,1,0,NaN))->to_arrayref },
];
for my $case (
    ['c(1000,1000)',[1000,1000],0],
    ['c(-1000,-1000)',[-1000,-1000],0],
    ['c(1e308,1e308,-1e308)',[1e308,1e308,-1e308],0],
    ['c(-1e308,-1e308)',[-1e308,-1e308],0],
    ['c(0,-37)',[0,-37],0],
    ['c(-log(2),-log(2))',[-log(2),-log(2)],0],
    ['numeric(0)',[],0],
    ['c(-Inf,-Inf)',[-Inf,-Inf],0],
    ['c(Inf,-Inf)',[Inf,-Inf],0],
    ['c(NA_real_,NaN,Inf)',[NA,NaN,Inf],0],
    ['c(NaN,Inf)',[NaN,Inf],0],
    ['c(NA_real_,NaN,1000,1000)',[NA,NaN,1000,1000],1],
    ['c(NA_real_,NaN)',[NA,NaN],1],
) {
    my ($expression,$input,$remove) = @$case;
    my $filter = $remove ? 'x<-x[!is.na(x)];' : '';
    push @cases, [
        "{x<-$expression;${filter}m<-max(x);if(is.finite(m)) m+log(sum(exp(x-m))) else m}",
        sub { mv($input)->logspace_sum(na_rm=>$remove)->to_arrayref },
        'logsum',
    ];
}
# Base R has no public logspace_add/sub functions. Use stable expressions,
# never log(exp(x) +/- exp(y)), which loses tiny corrections or overflows.
# Keep missing/infinite semantics in the independent analytical API fixtures.
for my $name (qw(logspace_add logspace_sub)) {
    my $add = $name eq 'logspace_add';
    my $x = [0,0,0,0,0,1000,-1000,1e308,-1e308,1e308];
    my $y = [-2**-52,-1e-20,-1e-300,-37,-700,
        1000-2**-40,-1000-2**-40,1e308,-1e308,-1e308];
    # Preserve the actual binary inputs, especially a tiny gap near 1000;
    # Perl's default stringification can round both operands to 1000.
    my ($rx,$ry) = map {
        'c('.join(',',map { sprintf('%.17g',$_) } @$_).')'
    } ($x,$y);
    my $expression = $add ? 'pmax(x,y)+log1p(exp(-abs(x-y)))' :
        # Select BEFORE evaluation: unlike ifelse(), this does not evaluate
        # the cancellation-prone branch for the dominant-operand fixtures.
        '{d<-y-x;z<-d;k<-d > -log(2);z[k]<-log(-expm1(d[k]));'.
        'z[!k]<-log1p(-exp(d[!k]));x+z}';
    push @cases,[
        "{x<-$rx;y<-$ry;$expression}",
        sub {
            no strict 'refs';
            &{"Math::Rmath::$name"}($x,logy=>$y)->to_arrayref;
        },
        'logspace',
    ];
}
my $strict_start = scalar @cases;
add('pnorm',[-38,-20,0,8,38],{});
add('pnorm',[8,20,38,50],{lower_tail=>0,log_p=>1});
add('qnorm',[-1000,-700,-10,-1e-20],{log_p=>1});
add('qgamma',[1e-300,1e-20,.5,1-1e-15],{shape=>.01});
add('pbeta',[1e-300,1e-100,.5,1-1e-15],{shape1=>.1,shape2=>100});
add('dpois',[0,1,1000000],{lambda=>1000000});
add('besselI',[1e-10,1,1000],{nu=>.5,expon_scaled=>1});
push @cases, [
    '{x<-c(-1e-12,0,1e-12);-x^2/2+x^3/3-x^4/4}',
    sub { log1pmx([-1e-12,0,1e-12])->to_arrayref },
];
for my $i ($strict_start..$#cases) { $cases[$i][2] = 1 }
for my $kind ('Wichmann-Hill','Marsaglia-Multicarry','Super-Duper',
        'Mersenne-Twister','Knuth-TAOCP','Knuth-TAOCP-2002',"L'Ecuyer-CMRG") {
    for my $seed (-2147483647,2147483647) {
        push @cases,[
            "{RNGkind(\"$kind\");set.seed($seed);runif(8)}",
            sub { runif(8,rng=>Math::Rmath::RNG->new(kind=>$kind,seed=>$seed))->to_arrayref },
            1,
        ];
    }
}
for my $uniform ('Mersenne-Twister',"L'Ecuyer-CMRG",'Wichmann-Hill',
        'Marsaglia-Multicarry','Super-Duper','Knuth-TAOCP','Knuth-TAOCP-2002') {
    for my $normal ('Inversion','Box-Muller','Ahrens-Dieter',
            'Kinderman-Ramage','Buggy Kinderman-Ramage') {
        for my $call (
            ['rnorm(17)',sub ($r) { rnorm(17,rng=>$r)->to_arrayref }],
            ['{rnorm(1);runif(3);rnorm(8)}',sub ($r) {
                rnorm(1,rng=>$r); runif(3,rng=>$r); rnorm(8,rng=>$r)->to_arrayref;
            }],
            ['rgamma(13,shape=2)',sub ($r) { rgamma(13,shape=>2,rng=>$r)->to_arrayref }],
            ['rt(11,df=8)',sub ($r) { rt(11,df=>8,rng=>$r)->to_arrayref }],
            ['{rnorm(1);.Random.seed}',sub ($r) { rnorm(1,rng=>$r); $r->state }],
            ['{rnorm(1);set.seed(123);rnorm(5)}',sub ($r) {
                rnorm(1,rng=>$r); $r->set_seed(123); rnorm(5,rng=>$r)->to_arrayref;
            }],
            ["{rnorm(1);RNGkind(normal.kind=\"$normal\");rnorm(5)}",sub ($r) {
                rnorm(1,rng=>$r); $r->normal_kind($normal); rnorm(5,rng=>$r)->to_arrayref;
            }],
        ) {
            my ($expression,$callback) = @$call;
            push @cases,[
                "{RNGkind(\"$uniform\",\"$normal\",\"Rejection\");set.seed(123);$expression}",
                sub { $callback->(Math::Rmath::RNG->new(
                    kind=>$uniform,normal_kind=>$normal,seed=>123)) },
                1,
            ];
        }
    }
}
push @cases, [
    'dunif(0,-1,1)/1e308',
    sub { dunif(0,min=>-1e308,max=>1e308)->to_arrayref },
    1,
], [
    'punif(c(-.5,0,.5),-1,1)',
    sub { punif([-5e307,0,5e307],min=>-1e308,max=>1e308)->to_arrayref },
    1,
], [
    'qunif(c(0,.25,.5,.75,1),-1,1)*1e308',
    sub { qunif([0,.25,.5,.75,1],min=>-1e308,max=>1e308)->to_arrayref },
    1,
];
my ($script,$path) = tempfile(SUFFIX=>'.R',UNLINK=>1);
# R's vectorized Wilcoxon cache itself can be wrong for changing dimensions.
# Separate scalar calls are the reference here, not the defective vector call.
push @cases, [
    'c(dwilcox(2,4,4),dwilcox(2,1,4))',
    sub { dwilcox([2,2],m=>[4,1],n=>4)->to_arrayref },
], [
    'c(pwilcox(2,4,4),pwilcox(2,1,4))',
    sub { pwilcox([2,2],m=>[4,1],n=>4)->to_arrayref },
], [
    'c(qwilcox(.5,4,4),qwilcox(.5,1,4))',
    sub { qwilcox([.5,.5],m=>[4,1],n=>4)->to_arrayref },
], [
    # Scaling keeps R's intermediate variance representable. Direct sd()
    # returns Inf/0 in R 4.6.2; those are not the desired binding results.
    'sd(c(-1,1))*1e200',
    sub { mv(-1e200,1e200)->sd->to_arrayref },
    1,
], [
    'sd(c(0,1))*1e-200',
    sub { mv(0,1e-200)->sd->to_arrayref },
    1,
];
print {$script} 'cat(as.character(getRversion()),"\\n",sep="")',"\n";
for my $i (0..$#cases) {
    print {$script} 'cat("',$i,'\\t",paste(sprintf("%.17g",suppressWarnings(',
        $cases[$i][0],')),collapse=","),"\\n",sep="")',"\n";
}
close $script;
open my $pipe,'-|',$R,'--vanilla',$path or die "Cannot run R: $!";
my @lines = <$pipe>;
close $pipe or die 'R reference process failed';
chomp(my $reference_version = shift @lines);
diag("Reference R runtime: $reference_version (separate from the vendored source version)");
is($reference_version,'4.6.2','pinned R reference runtime');
is(scalar @lines,scalar @cases,'reference case count');
for my $line (@lines) {
    chomp $line;
    my ($id,$csv) = split /\t/,$line,2;
    my @expected = split /,/,$csv;
    my $actual = $cases[$id][1]->();
    my $ok = @$actual == @expected;
    for my $j (0..$#expected) {
        if ($expected[$j] eq 'NA') { $ok &&= !defined($actual->[$j]) }
        elsif ($expected[$j] eq 'NaN') { $ok &&= defined($actual->[$j]) && $actual->[$j] != $actual->[$j] }
        elsif ($expected[$j] =~ /Inf/) { $ok &&= defined($actual->[$j]) && "$actual->[$j]" eq $expected[$j] }
        elsif (($cases[$id][2] // '') eq 'exact') {
            $ok &&= defined($actual->[$j]) && $actual->[$j] == $expected[$j];
        }
        elsif (($cases[$id][2] // '') eq 'modulo-boundary') {
            my $a = $actual->[$j];
            my $e = 0+$expected[$j];
            my $sign = $j < 2 ? 1 : -1;
            my $bound = 8*2**-52*.1;
            $ok &&= defined($a) && $a*$sign >= 0 && $a*$sign <= .1 &&
                abs($e) <= .1 &&
                (abs($a-$e) <= $bound || abs(abs($a-$e)-.1) <= $bound);
        }
        elsif (($cases[$id][2] // '') eq 'logspace') {
            # Relative only: an absolute floor near epsilon would accept
            # zero instead of the representable ~1e-305 corrections.
            $ok &&= defined($actual->[$j]) &&
                abs($actual->[$j]-$expected[$j]) <=
                    16*2**-52*abs($expected[$j])+5e-324;
        }
        elsif (($cases[$id][2] // '') eq 'logsum') {
            my $scale = abs($expected[$j]) > 1 ? abs($expected[$j]) : 1;
            $ok &&= defined($actual->[$j]) &&
                abs($actual->[$j]-$expected[$j]) <= 8*2**-52*$scale;
        }
        else {
            my $tolerance = $cases[$id][2] ?
                5e-12*abs($expected[$j])+5e-324 : 5e-12*(1+abs($expected[$j]));
            $ok &&= defined($actual->[$j]) && abs($actual->[$j]-$expected[$j]) <= $tolerance;
        }
    }
    ok($ok,$cases[$id][0]) or diag("R: $csv\nPerl: ".join(',',map { $_ // 'NA' } @$actual));
}
done_testing;
