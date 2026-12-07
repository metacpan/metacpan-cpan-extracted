use v5.36;
use Test::More;
use Archive::Tar;
use Math::Rmath;

sub near ($actual,$expected,$label) {
    cmp_ok(abs($actual/$expected-1),'<',2e-14,$label);
}

# Different dimensions must not reuse distribution-specific coefficients.
dwilcox(2,m=>4,n=>4);
for my $k (0..4) {
    near(dwilcox($k,m=>1,n=>4)->to_scalar,.2,"small Wilcoxon mass at $k");
    near(pwilcox($k,m=>1,n=>4)->to_scalar,($k+1)/5,"small Wilcoxon CDF at $k");
    is(qwilcox(($k+.5)/5,m=>1,n=>4)->to_scalar,$k,"small Wilcoxon quantile at $k");
    dwilcox(2,m=>4,n=>4); # force a size decrease on the next iteration
}
my $density = dwilcox([2,2,2],m=>[4,1,2],n=>[4,4,2])->to_arrayref;
near($density->[0],2/70,'vectorized Wilcoxon first dimensions');
near($density->[1],1/5,'vectorized Wilcoxon smaller dimensions');
near($density->[2],2/6,'vectorized Wilcoxon changed dimensions');
is_deeply(qwilcox([.5,.5,.5],m=>[4,1,2],n=>[4,4,2])->to_arrayref,
    [8,2,2],'vectorized quantiles remain dimension-specific');
near(dwilcox(2,m=>4,n=>1)->to_scalar,.2,'swapping dimensions preserves mass');

# Exact R 4.6.2 mixed-size reproducer: its vectorized result ends in .4,
# but the five equally likely outcomes for m=1,n=4 each have mass .2.
my $mixed_mass = dwilcox([2,2],m=>[4,1],n=>4)->to_arrayref;
near($mixed_mass->[0],2/70,'exact mixed-size reproducer first mass');
near($mixed_mass->[1],1/5,'exact mixed-size reproducer second mass is not .4');
my $mixed_cdf = pwilcox([2,2],m=>[4,1],n=>4)->to_arrayref;
near($mixed_cdf->[1],3/5,'mixed-size CDF is .6, not .8');
my $mixed_upper = pwilcox([2,2],m=>[4,1],n=>4,lower_tail=>0)->to_arrayref;
near($mixed_upper->[1],2/5,'mixed-size upper tail uses current dimensions');
my $mixed_log = dwilcox([2,2],m=>[4,1],n=>4,log=>1)->to_arrayref;
near($mixed_log->[1],log(1/5),'mixed-size log density uses current dimensions');

near(mv(-1e200,1e200)->sd->to_scalar,sqrt(2)*1e200,'SD need not overflow with variance');
near(mv(0,1e-200)->sd->to_scalar,sqrt(.5)*1e-200,'SD need not underflow with variance');
is(mv(-1e200,1e200)->var->to_scalar,Inf,'variance itself correctly exceeds double range');
is(mv(0,1e-200)->var->to_scalar,0,'variance itself correctly underflows double range');
near(mv(1e16,1e16+2,1e16+2)->var->to_scalar,4/3,'large-offset variance policy preserved');

for my $deriv (2147483648,4294967296,1e100) {
    eval { psigamma(1,deriv=>$deriv) };
    ok(ref($@) && $@->isa('X::Rmath::Domain'),"derivative $deriv rejected before C narrowing");
}
near(psigamma(2,deriv=>0)->to_scalar,digamma(2)->to_scalar,'supported derivative unchanged');
eval { psigamma([1,1],deriv=>[0,2147483648]) };
ok(ref($@) && $@->isa('X::Rmath::Domain'),
    'oversized derivative rejected even after a valid vector element');

is_deeply(seq(-1e308,1e308,by=>1e308)->to_arrayref,
    [-1e308,0,1e308],'sequence with overflowing endpoint difference');
is_deeply(seq(1e308,-1e308,by=>-1e308)->to_arrayref,
    [1e308,0,-1e308],'descending sequence with overflowing endpoint difference');
is_deeply(seq(-1e308,1e308,by=>1.5e308)->to_arrayref,
    [-1e308,5e307],'finite final element before endpoint');

# A callback can modify public vector objects, but not kernel argument snapshots.
my $minimum = mv(0,0);
my $custom = Math::Rmath::RNG->new(
    kind=>'user-supplied',
    uniform=>sub { $minimum->set(indices=>1,values=>2); .5 },
);
is_deeply(runif(2,min=>$minimum,max=>1,rng=>$custom)->to_arrayref,
    [.5,.5],'callback mutation cannot bypass checked bounds');
is_deeply($minimum->to_arrayref,[0,2],'external callback side effects are not rolled back');
my $m = mv(2,2);
my $count = 0;
my $rank_rng = Math::Rmath::RNG->new(kind=>'user-supplied',uniform=>sub {
    $m->set(indices=>1,values=>1e100);
    return (++$count % 7 + 1)/9;
});
my $ranks = rwilcox(2,m=>$m,n=>2,rng=>$rank_rng);
is($ranks->length,2,'callback cannot inject out-of-range rank integer parameters');
ok($ranks->at(1)>=0 && $ranks->at(1)<=4,'rank snapshot preserves original support');

require './maint/archive-check.pl';
my $root = 'Math-Rmath-'.$Math::Rmath::VERSION;
my $valid = Archive::Tar->new;
$valid->add_data("$root/maint/ci.pl","use v5.36;\n");
ok(validate_rmath_archive($valid,$root),'regular self-contained archive accepted');
for my $case (
    ['symlink',"$root/maint/ci.pl",'2','/outside/ci.pl'],
    ['hardlink',"$root/maint/ci.pl",'1','/outside/ci.pl'],
    ['relative escaping symlink',"$root/maint/ci.pl",'2','../../outside/ci.pl'],
    ['relative escaping hardlink',"$root/maint/ci.pl",'1','../../outside/ci.pl'],
    ['internal symlink',"$root/alias",'2',"$root/maint/ci.pl"],
    ['FIFO',"$root/pipe",'6',''],
    ['parent traversal',"$root/../outside",'0',''],
    ['backslash traversal',"$root/..\\outside",'0',''],
    ['foreign root','outside/ci.pl','0',''],
    ['directory runner',"$root/maint/ci.pl",'5',''],
) {
    my ($label,$path,$type,$link) = @$case;
    my $archive = Archive::Tar->new;
    $archive->add_data($path,'',{type=>$type,linkname=>$link});
    eval { validate_rmath_archive($archive,$root) };
    ok($@,"reject $label before extraction/execution");
}
done_testing;
