use v5.36;
use Test::More;
use Scalar::Util qw(refaddr);
use Math::Rmath;
use Math::Rmath::Registry;

# Every registry entry is exercised, not just every name: ncp/mu variants
# have different dispatch paths. Fixtures intentionally use small rank sizes.
my %parameters = (
    mean=>0, sd=>1, min=>0, max=>2, shape=>2, scale=>1,
    shape1=>2, shape2=>3, meanlog=>0, sdlog=>1, df=>8,
    df1=>5, df2=>8, size=>4, prob=>.4, location=>0, rate=>2,
    m=>4, n=>6, k=>2, lambda=>3, ncp=>1, mu=>3,
    nmeans=>4, nranges=>1, deriv=>2, b=>3, nu=>.5,
    expon_scaled=>0, digits=>2, logy=>-2, y=>2,
);
sub call ($name,@args) {
    no strict 'refs';
    return &{"Math::Rmath::$name"}(@args);
}
sub invalid ($code,$label) {
    my $ok = eval { $code->(); 1 };
    ok(!$ok && ref($@) && $@->isa('X::Rmath'),$label);
}
sub same ($a,$b,$label) {
    is_deeply($a->to_arrayref,$b->to_arrayref,$label);
}
my %documented;
for my $file ('USAGE.md','docs/API.md') {
    open my $fh,'<',$file or die "$file: $!";
    local $/; $documented{$file} = <$fh>;
}
my %seen;
for my $spec (Math::Rmath::Registry::specs()) {
    my ($name,$mode) = @{$spec}{qw(name mode)};
    $seen{$name} = 1;
    subtest "$name ".($spec->{variant}//'central') => sub {
        my @keys = @{$spec->{params}};
        shift @keys unless $mode eq 'r';
        my @args = map {
            die "No fixture for $name parameter $_" unless exists $parameters{$_};
            ($_,$parameters{$_})
        } @keys;
        my $x = $mode eq 'r' ? 4 : $name =~ /\Alogspace_/ ? -1 :
            $name eq 'tanpi' ? .25 :
            $spec->{family} =~ /\A(?:binom|geom|hyper|nbinom|pois|wilcox|signrank)\z/
                && $mode ne 'q' ? 1 : .5;
        my $rng = Math::Rmath::RNG->new(seed=>123);
        my @random = $mode eq 'r' ? (rng=>$rng) : ();
        my $normal = call($name,$x,@args,@random);
        isa_ok($normal,'MathVector','normal result');
        is($normal->length,$mode eq 'r' ? 4 : 1,'normal length');
        ok(!grep(!defined($_) || $_ != $_,@{$normal->to_arrayref}),
            'valid fixture has no NA or NaN');
        like($documented{'USAGE.md'},qr/\b\Q$name\E\b/,'named in USAGE');
        like($documented{'docs/API.md'},qr/\b\Q$name\E\b/,'named in API');
        invalid(sub { call($name,$x,@args,unknown_option=>1) },'unknown option rejected');
        invalid(sub { call($name,$x,@args,@args) },'duplicate parameter rejected') if @args;
        # A family-specific named-domain failure for each distribution path.
        my %checked = map { $_=>1 } qw(sd max shape shape1 sdlog df df1 size scale
            rate prob m lambda nmeans n deriv);
        if ($mode ne 's' || $name eq 'psigamma') {
            for (my $i=0; $i<@args; $i+=2) {
                next unless $checked{$args[$i]};
                my @bad = @args;
                $bad[$i+1] = -1;
                invalid(sub { call($name,$x,@bad) },'invalid named domain rejected');
                last;
            }
        }
        if ($mode eq 'r') {
            $rng->set_seed(123);
            same(call($name,4,@args,rng=>$rng),$normal,'seeded replay');
            my $before = $rng->state;
            is(call($name,0,@args,rng=>$rng)->length,0,'zero count');
            is_deeply($rng->state,$before,'zero count does not consume RNG');
            for my $bad (-1,.5,NA,Inf,NaN) {
                invalid(sub { call($name,$bad,@args,rng=>$rng) },'invalid draw count');
            }
            is_deeply($rng->state,$before,'invalid counts do not consume RNG');
            my $out = MathVector->zeros(4);
            is(refaddr(call($name,4,@args,out=>$out,rng=>$rng)),refaddr($out),
                'out returns supplied storage');
            invalid(sub { call($name,4,@args,out=>mv(0),rng=>$rng) },'wrong output length');
            # Missing parameters produce missing results, not random draws.
            my @missing = @args; $missing[1] = NA;
            $before = $rng->state;
            is_deeply(call($name,2,@missing,rng=>$rng)->to_arrayref,[NA,NA],
                'missing distribution parameter propagates');
            is_deeply($rng->state,$before,'missing parameter does not consume RNG');
        } else {
            same(mv($x)->$name(@args),$normal,'method equals free function');
            is(call($name,[],@args)->length,0,'empty observation vector');
            my $missing = call($name,[NA,NaN],@args);
            is_deeply($missing->is_na->to_arrayref,[1,1],'NA and NaN propagate');
            is_deeply($missing->is_nan->to_arrayref,[0,1],'NA remains distinct from NaN');
            my $pair = call($name,[$x,$x],@args);
            is_deeply($pair->to_arrayref,[($normal->to_scalar)x2],'scalar parameter recycling');
            my $out = MathVector->zeros(2);
            is(refaddr(call($name,[$x,$x],@args,out=>$out)),refaddr($out),'output identity');
            same($out,$pair,'output values');
            invalid(sub { call($name,[$x,$x],@args,out=>mv(0)) },'wrong output length');
            invalid(sub { call($name,'not numeric',@args) },'text observation rejected');
            if ($mode eq 'q') {
                for my $p (-.01,1.01) {
                    invalid(sub { call($name,$p,@args) },'probability outside unit interval');
                }
                is(call($name,[0,1],@args)->length,2,'endpoint probabilities supported');
                same(call($name,log(.5),@args,log_p=>1),$normal,'log probability input');
                invalid(sub { call($name,.1,@args,log_p=>1) },'positive log probability rejected');
            } elsif ($mode eq 'p') {
                my $lower = $normal->to_scalar;
                my $upper = call($name,$x,@args,lower_tail=>0)->to_scalar;
                cmp_ok(abs($lower+$upper-1),'<',2e-13,'tails sum to one');
                my $logged = call($name,$x,@args,log_p=>1)->to_scalar;
                cmp_ok(abs(exp($logged)-$lower),'<',2e-13,'log CDF agrees');
            } elsif ($mode eq 'd') {
                my $logged = call($name,$x,@args,log=>1)->to_scalar;
                cmp_ok(abs(exp($logged)-$normal->to_scalar),'<',2e-13,'log density agrees');
            }
        }
    };
}
# The automatic export list must not acquire an untested numerical wrapper.
for my $name (@Math::Rmath::EXPORT_OK) {
    next if $seen{$name};
    like($documented{'USAGE.md'},qr/\b\Q$name\E\b/,"additional public name $name documented");
}
done_testing;
