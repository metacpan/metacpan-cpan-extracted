#!/usr/bin/env perl
use v5.36;
use Test::More;
use Scalar::Util qw(refaddr);
use Math::Rmath;

# Corrected, self-checking version of the supplied examples.
# Run from the distribution directory: perl -Mblib examples/EXAMPLES.pl
# R is not required to execute this script. Seeded fixtures below were obtained
# from the actual R 4.6.2 runtime with the indicated RNG kind and set.seed(123).
#
# Ordinary transforms borrow native inputs but allocate native outputs.
# inplace/out reuse storage. Perl array import/export and concatenation copy.

sub vector_is ($actual, $expected, $label) {
    my $matches = ref($actual) && $actual->isa('MathVector') &&
        $actual->length == @$expected;
    if ($matches) {
        for my $i (0..$#$expected) {
            my $want = $expected->[$i];
            my $got = $actual->at($i);
            if (!defined $want) {
                $matches &&= !defined $got;
            } elsif ($want != $want) {
                $matches &&= defined($got) && $got != $got;
            } elsif (abs($want) == Inf) {
                $matches &&= defined($got) && $got == $want;
            } else {
                $matches &&= defined($got) &&
                    abs($got-$want) <= 5e-12*(1+abs($want));
            }
        }
    }
    ok($matches,$label);
    diag('Actual: ', $actual // 'undef') unless $matches;
}

sub throws ($callback, $class, $label) {
    my $completed = eval { $callback->(); 1 };
    my $error = $@;
    ok(!$completed && ref($error) && $error->isa($class), $label);
    diag('Unexpected error: ', "$error") if !$completed && !ref($error);
}

set_seed(123);

# Construction, scalar inputs, explicit list conversion, and concatenation.
{
    my @observations = (0,1,1.96,2,3);
    my $v = MathVector->from(@observations);
    vector_is($v,\@observations,'MathVector->from imports observations');
    vector_is(mv(1,2,3,4,5),[1,2,3,4,5],'mv constructs a numeric vector');

    my $density = dnorm(\@observations);     # one MathVector, not a Perl list
    my $probability = pnorm(\@observations);
    is($density->length,5,'density output length');
    is($probability->length,5,'CDF output length');
    my @density_values = $density->to_list; # explicit native-to-Perl conversion
    is(scalar(@density_values),5,'to_list exports five density values');
    my @objects = dnorm(\@observations);
    is(scalar(@objects),1,'list context still returns one MathVector');
    isa_ok($objects[0],'MathVector','object returned in list context');

    # Quantiles take probabilities, not observation values such as 1.96 or 3.
    vector_is(qnorm([.025,.5,.975]),
        [-1.959963984540054,0,1.959963984540054],'valid quantile probabilities');
    vector_is(dnorm(0),[0.3989422804014327],'scalar input returns length-one vector');

    my $a = mv(1,2);
    my $b = mv(3,4);
    vector_is(mv($a,$b),[1,2,3,4],'concatenate vectors');
    my $x = mv(1,2,3,4);
    my $y = mv($x,5,6);
    vector_is($y,[1,2,3,4,5,6],'concatenate vector and scalars');
    vector_is(mv($x,$y,7),[1,2,3,4,1,2,3,4,5,6,7],'nested concatenation');
}

# NA is a validity bit; NaN is a valid numeric value.
{
    my $v = mv(1.5,undef,NaN);
    vector_is($v->is_na,[0,1,1],'is_na includes both NA and NaN');
    vector_is($v->is_nan,[0,0,1],'is_nan excludes NA');
    vector_is(sum(mv(1,2,NA)),[NA],'sum propagates NA');
    vector_is(sum(mv(1,2,NaN)),[NaN],'sum propagates numeric NaN');
    vector_is(sum(mv(1,2,NA),na_rm=>true),[3],'na_rm removes NA');
    vector_is(sum(mv(1,2,NA,NaN),na_rm=>true),[3],'na_rm removes NA and NaN');
    vector_is($v->dnorm(log=>true)->pnorm,
        [pnorm(dnorm(1.5,log=>true))->to_scalar,NA,NaN],
        'chaining retains distinct NA and NaN');
    is($v->is_na->sum->to_scalar,2,'count missing values');
    is($v->is_nan->sum->to_scalar,1,'count numeric NaNs only');
}

# Default chains keep native data but allocate outputs; inplace reuses storage.
{
    my $samples = rnorm(100_000,mean=>2,sd=>.5);
    is($samples->length,100_000,'generate caller-selected sample count');
    my $p = rnorm(100_000)->dnorm(log=>true)->pnorm;
    is($p->length,100_000,'default chained result length');
    my $total = rnorm(100_000)->dnorm(log=>true)->pnorm->sum;
    is($total->length,1,'chained reduction returns a length-one vector');
    ok($total->to_scalar >= 0 && $total->to_scalar <= 100_000,
        'sum of CDF values is within its bounds');

    my $v = rnorm(100_000)->inplace;
    my $address = $v->as_native->{data_ptr};
    my $density = $v->dnorm;
    is(refaddr($density),refaddr($v),'inplace density returns the original object');
    is($density->as_native->{data_ptr},$address,'inplace density retains allocation');
    my $result = $density->pnorm;
    is(refaddr($result),refaddr($v),'inplace CDF returns the original object');
    is($result->as_native->{data_ptr},$address,'inplace chain retains allocation');
    $v->not_inplace;
    isnt(refaddr($v->dnorm),refaddr($v),'not_inplace restores allocating transforms');
}

# R-style parameter names, including log probabilities and vector recycling.
{
    vector_is(qnorm(log(.975),lower_tail=>false,log_p=>true),
        [-1.959963984540054],'upper-tail quantile from log(.975)');
    vector_is(qnorm(log(.025),lower_tail=>false,log_p=>true),
        [1.959963984540054],'upper-tail quantile from log(.025)');
    my $d = dnorm(seq(-3,3,length=>600),mean=>mv(-1,1));
    is($d->length,600,'length-two means recycle exactly into length 600');
    is(rnorm(1)->length,1,'generate one observation');
    is(rnorm(10)->length,10,'generate ten observations');
    is(rnorm(10,mean=>5,sd=>2)->length,10,'normal with mean 5 and standard deviation 2');
    is(rnorm(4,mean=>[0,1,2,3],sd=>[1,1,2,2])->length,4,
        'random generation with vectorized parameters');
    my $counts = rbinom(16,size=>10,prob=>.25);
    is((($counts>=0)&($counts<=10))->sum->to_scalar,16,'binomial draws respect size');
}

# Zero-based indices; negative indices; quoted inclusive colon ranges.
{
    my $x = mv(10,20,30,40,50);
    vector_is($x->slice(0,2,4),[10,30,50],'gather specified indices');
    vector_is($x->slice(-2,-4),[40,20],'negative indices count from the end');
    my $range = $x->slice('1:3');         # inclusive indices 1, 2, 3
    my $step = $x->slice('0:-1:2');       # start:end:step
    my $reverse = $x->slice('-1:0');      # reverse direction inferred
    vector_is($range,[20,30,40],'quoted contiguous range');
    vector_is($step,[10,30,50],'quoted stepped range');
    vector_is($reverse,[50,40,30,20,10],'quoted reverse range');
    is($x->at(-1),50,'at extracts a scalar using negative indexing');

    vector_is($x->where($x>25),[30,40,50],'native condition filtering');
    my $ab = mv(10,20,30,NaN,NA,50);
    vector_is($ab->where($ab>25),[30,NA,NA,50],'unknown conditions emit NA');
    vector_is($x->select(sub ($value,$index) { $value>=30 }),
        [30,40,50],'explicit Perl callback filtering');

    $x->set(indices=>mv(1,3),values=>mv(100,300));
    vector_is($x,[10,100,30,300,50],'indexed assignment');
    vector_is($range,[100,30,300],'contiguous range shares parent storage');
    vector_is($step,[10,30,50],'stepped gather remains independent');
}

# Statistics, missing placement, and native sorting (never Perl's built-in sort).
{
    my $values = mv(2,2,3,NaN,NA);
    vector_is(sd($values,na_rm=>true),[sqrt(1/3)],'free-function sample SD');
    vector_is($values->sd(na_rm=>true),[sqrt(1/3)],'method sample SD');
    vector_is(mv(89,1,2,NA,NaN)->sort,[1,2,89],'sort drops missing by default');
    vector_is(Math::Rmath::sort(mv(89,1,2,NA,NaN)),[1,2,89],'qualified numeric sort');
    vector_is(mv(1,NaN,NA,5)->max,[NA],'NA dominates NaN in maximum');
    vector_is(mv(NaN,1,5)->min,[NaN],'minimum propagates NaN');
    my $v = mv(3,NA,6,NaN,2,1);
    vector_is($v->sort(na_last=>true),[1,2,3,6,NA,NaN],'NA then NaN after numeric values');
    vector_is($v->order(na_last=>true),[5,4,0,2,1,3],'Perl-style zero-based order');
    vector_is($v->argsort(na_last=>true),[5,4,0,2,1,3],'zero-based argsort');
    vector_is(mv(-Inf,Inf,NaN,NA)->sort,[-Inf,Inf],'sort retains numeric infinities');
    vector_is(mv(1,2,3,4)->quantiles,[1,1.75,2.5,3.25,4],'default type-7 quantiles');
    vector_is(mv(1,2,3,4)->IQR,[1.5],'interquartile range');
    vector_is(mv(1,2,3,4)->var,[5/3],'sample variance');
    vector_is(mv(1,2,3,4)->mean,[2.5],'mean');
    vector_is(mv(1,2,3,4)->median,[2.5],'median');
}

# Native arithmetic and ordinary scalar arithmetic on exported constants.
{
    my $x = mv(1,2,3,4);
    vector_is($x+5,[6,7,8,9],'vector plus scalar');
    vector_is($x*2,[2,4,6,8],'vector times scalar');
    vector_is($x/10,[.1,.2,.3,.4],'vector divided by scalar');
    vector_is($x**2,[1,4,9,16],'vector powers');
    vector_is(mv(Inf)+mv(-Inf),[NaN],'native Inf plus negative Inf');
    vector_is(mv(Inf)-mv(Inf),[NaN],'native Inf minus Inf');
    vector_is(mv(Inf)*0,[NaN],'native Inf times zero');
    # Explicit calls avoid Perl parsing a following unary minus as an argument.
    for my $value (Inf()+(-Inf()),Inf()-Inf(),Inf()*0) {
        ok($value!=$value,'ordinary scalar infinity arithmetic yields NaN');
    }
    vector_is(pnorm(0),[.5],'scalar CDF input');
    vector_is(pnorm(mv(-2,-1,0,1,2),lower_tail=>false),
        [.9772498680518208,.8413447460685429,.5,.1586552539314571,.02275013194817921],
        'upper-tail CDF');
}

# Intentional errors are caught so execution continues through all examples.
{
    throws(sub { dnorm([qw(rs lyang suma)]) },'X::Rmath::InvalidArgument','reject character observations');
    throws(sub { dnorm(0,sd=>-1) },'X::Rmath::Domain','reject invalid distribution parameters');
    throws(sub { dnorm([0,1,2],mean=>[0,1]) },'X::Rmath::InvalidArgument','reject fractional recycling');
    throws(sub { dnorm(0,unknown=>1) },'X::Rmath::InvalidArgument','reject unknown argument names');
    throws(sub { mv(1,2)->at(9) },'X::Rmath::InvalidArgument','reject out-of-bounds indexing');
    throws(sub { dnorm({}) },'X::Rmath::InvalidArgument','reject unsupported input types');
    throws(sub { qnorm([0,1,1.96,2,3]) },'X::Rmath::InvalidArgument','reject observations used as probabilities');
    throws(sub { qnorm(.975,log_p=>true) },'X::Rmath::InvalidArgument','reject positive log probability');
    # Deliberate allocation failures require isolated resource limits: see
    # t/70-adversarial.t. This walkthrough does not exhaust the user's memory.
}

# Explicit conversion boundary, owning native descriptor, and deep copy.
{
    my $v = mv(1,2,3);
    is_deeply($v->to_arrayref,[1,2,3],'convert to Perl array reference');
    my @values = $v->to_list;
    is_deeply(\@values,[1,2,3],'convert to Perl list');
    cmp_ok(abs(dnorm(0)->to_scalar-.3989422804014327),'<',1e-14,'extract a length-one scalar');
    throws(sub { $v->to_scalar },'X::Rmath::InvalidArgument','to_scalar rejects multiple elements');
    my $native = $v->as_native;
    is($native->{abi_version},1,'native ABI version');
    is($native->{dtype},'double','native numeric representation');
    is($native->{length},3,'native descriptor length');
    is(refaddr($native->{owner}),refaddr($v),'native descriptor retains the owner');
    my $copy = $v->copy;
    isnt($copy->as_native->{data_ptr},$native->{data_ptr},'copy has independent storage');
    $copy->set(indices=>0,values=>9);
    vector_is($v,[1,2,3],'copy mutation leaves original unchanged');
}

# R-compatible default streams, CMRG stream/substream jumps, and RNG objects.
{
    RNGkind("L'Ecuyer-CMRG");
    set_seed(123);
    vector_is(rnorm(5),
        [-.96859272655294348,.70610907778522281,1.4890213236699692,
         -1.8150925513604881,.33040958176821378],'CMRG normal fixture from R 4.6.2');
    my @state = Random_seed();
    my @unchanged = @state;
    is(scalar(@state),7,'CMRG full state has seven signed words');
    is($state[0],10407,'CMRG state identifies Inversion/Rejection modes');
    my @next = nextRNGStream(@state);
    my @sub = nextRNGSubStream(@next);
    is_deeply(\@state,\@unchanged,'functional jump leaves source state unchanged');
    is(scalar(@sub),7,'functional substream returns a full state');

    RNGkind('Mersenne-Twister');
    set_seed(123);
    vector_is(rnorm(5),
        [-.5604756465522126,-.23017748948327996,1.558708314149124,
         .070508391424576003,.12928773516094624],'MT normal fixture from R 4.6.2');

    my $rng = Math::Rmath::RNG->new(kind=>"L'Ecuyer-CMRG",seed=>\@next);
    my $mt = Math::Rmath::RNG->new(kind=>'Mersenne-Twister',seed=>42);
    {
        my $large = rnorm(1_000_000,mean=>1,sd=>3,rng=>$rng);
        is($large->length,1_000_000,'explicit generator produces one million observations');
    }
    is(runif(10,rng=>$mt)->length,10,'explicit MT generator');
    {
        my $expected = $rng->copy;
        local $Math::Rmath::RNG = $rng;
        vector_is(runif(10),runif(10,rng=>$expected)->to_arrayref,'canonical dynamically scoped RNG');
    }
    # Actual precedence: rng =>, $Math::Rmath::RNG, default.
    ok($rng->supports('streams'),'CMRG supports streams');
    my @before_jump = @{$rng->state};
    my @expected_stream = nextRNGStream(@before_jump);
    is(refaddr($rng->next_stream),refaddr($rng),'stream method returns self');
    is_deeply($rng->state,\@expected_stream,'object stream matches functional jump');
    my @expected_sub = nextRNGSubStream(@expected_stream);
    $rng->next_substream;
    is_deeply($rng->state,\@expected_sub,'object substream matches functional jump');
    throws(sub { $mt->next_stream },'X::Rmath::Unsupported','MT jump is an expected, caught error');
    is(scalar(nextRNGStream(\@next))->[0],10407,'functional jump also accepts an arrayref');
    is(scalar(nextRNGSubStream(\@sub))->[0],10407,'later substream example remains reachable');

    my $out = MathVector->zeros(10);
    my $address = $out->as_native->{data_ptr};
    my $draws = runif(10,rng=>$mt,out=>$out);
    is(refaddr($draws),refaddr($out),'out returns the preallocated destination');
    is($out->as_native->{data_ptr},$address,'out preserves buffer allocation');
    is(rmultinom(4,size=>10,prob=>[.2,.3,.5],rng=>$mt)->length,12,'flat multinomial sample layout');
    is(rt(4,df=>7,ncp=>2,rng=>$mt)->length,4,'noncentral random t');
    vector_is(mv(.5,1,2)->gamma,[sqrt(4*atan2(1,1)),1,1],'special-function method');
}

# All built-in uniform kinds; user-supplied requires an explicit callback.
{
    for my $kind ('Wichmann-Hill','Marsaglia-Multicarry','Super-Duper',
            'Mersenne-Twister','Knuth-TAOCP','Knuth-TAOCP-2002',"L'Ecuyer-CMRG") {
        my $rng = Math::Rmath::RNG->new(kind=>$kind,seed=>123);
        my $u = runif(8,rng=>$rng);
        is((($u>0)&($u<1))->sum->to_scalar,8,"$kind draws are inside (0,1)");
    }
    # Interface demonstration only, not a recommendation of statistical quality.
    my $state = 1;
    my $custom = Math::Rmath::RNG->new(
        kind=>'user-supplied',seed=>123,
        init=>sub ($seed) { $state=$seed },
        uniform=>sub { $state=(16807*$state)%2147483647; $state/2147483647 },
    );
    is(runif(8,rng=>$custom)->length,8,'user-supplied uniform callback');
}

done_testing;
