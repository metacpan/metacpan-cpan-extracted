package Math::Rmath::Registry;
use v5.36;

# [R name, C name, named parameters, defaults]. undef means required.
my @families = (
    ['norm', 'norm', [qw(mean sd)], [0,1]],
    ['unif', 'unif', [qw(min max)], [0,1]],
    ['gamma', 'gamma', [qw(shape scale)], [undef,1]],
    ['beta', 'beta', [qw(shape1 shape2)], [undef,undef]],
    ['lnorm', 'lnorm', [qw(meanlog sdlog)], [0,1]],
    ['chisq', 'chisq', ['df'], [undef]],
    ['f', 'f', [qw(df1 df2)], [undef,undef]],
    ['t', 't', ['df'], [undef]],
    ['binom', 'binom', [qw(size prob)], [undef,undef]],
    ['cauchy', 'cauchy', [qw(location scale)], [0,1]],
    ['exp', 'exp', ['rate'], [1]],
    ['geom', 'geom', ['prob'], [undef]],
    ['hyper', 'hyper', [qw(m n k)], [undef,undef,undef]],
    ['nbinom', 'nbinom', [qw(size prob)], [undef,undef]],
    ['pois', 'pois', ['lambda'], [undef]],
    ['weibull', 'weibull', [qw(shape scale)], [undef,1]],
    ['logis', 'logis', [qw(location scale)], [0,1]],
    ['wilcox', 'wilcox', [qw(m n)], [undef,undef]],
    ['signrank', 'signrank', ['n'], [undef]],
);
my @spec;
for my $f (@families) {
    for my $mode (qw(d p q r)) {
        my $input = $mode eq 'd' ? 'x' : $mode eq 'p' ? 'q' : 'p';
        my @params = ($mode eq 'r' ? () : $input, @{$f->[2]});
        my @defaults = ($mode eq 'r' ? () : undef, @{$f->[3]});
        push @spec, { name => "$mode$f->[0]", c => "$mode$f->[1]",
            family => $f->[0], mode => $mode, params => \@params, defaults => \@defaults };
    }
}
# Noncentral forms are selected by the ordinary R function name and ncp.
for my $f (
    ['chisq', 'nchisq', [qw(df ncp)], [undef,0], 'dpqr'],
    ['beta', 'nbeta', [qw(shape1 shape2 ncp)], [undef,undef,0], 'dpq'],
    ['f', 'nf', [qw(df1 df2 ncp)], [undef,undef,0], 'dpq'],
    ['t', 'nt', [qw(df ncp)], [undef,0], 'dpq'],
    ['nbinom', 'nbinom_mu', [qw(size mu)], [undef,undef], 'dpqr'],
    ['tukey', 'tukey', [qw(nmeans df nranges)], [undef,undef,1], 'pq'],
) {
    for my $mode (split //, $f->[4]) {
        my $input = $mode eq 'd' ? 'x' : $mode eq 'p' ? 'q' : 'p';
        # ptukey C argument order is q, nranges, nmeans, df.
        my @parameters = $f->[0] eq 'tukey' ? qw(nranges nmeans df) : @{$f->[2]};
        my @defaults = $f->[0] eq 'tukey' ? (1,undef,undef) : @{$f->[3]};
        unshift @parameters, $input if $mode ne 'r';
        unshift @defaults, undef if $mode ne 'r';
        push @spec, { name => "$mode$f->[0]", c => "$mode$f->[1]",
            family => $f->[0], mode => $mode, params => \@parameters,
            defaults => \@defaults, variant => $f->[1] };
    }
}
for my $s (
    ['gamma','gammafn',['x'],[undef]],
    ['lgamma','lgammafn',['x'],[undef]],
    ['digamma','digamma',['x'],[undef]],
    ['trigamma','trigamma',['x'],[undef]],
    ['psigamma','psigamma',[qw(x deriv)],[undef,0]],
    ['beta','beta',[qw(a b)],[undef,undef]],
    ['lbeta','lbeta',[qw(a b)],[undef,undef]],
    ['choose','choose',[qw(n k)],[undef,undef]],
    ['lchoose','lchoose',[qw(n k)],[undef,undef]],
    ['besselI','bessel_i',[qw(x nu expon_scaled)],[undef,undef,0]],
    ['besselJ','bessel_j',[qw(x nu)],[undef,undef]],
    ['besselK','bessel_k',[qw(x nu expon_scaled)],[undef,undef,0]],
    ['besselY','bessel_y',[qw(x nu)],[undef,undef]],
    ['round','fround',[qw(x digits)],[undef,0]],
    ['signif','fprec',[qw(x digits)],[undef,6]],
    ['trunc','ftrunc',['x'],[undef]],
    # System tanpi may have C23 pole semantics (infinities), unlike R's NaN.
    # Keep public order stable but call upstream's explicitly named R kernel.
    (map { [$_,$_ eq 'tanpi' ? 'Rtanpi' : $_,['x'],[undef]] }
        qw(sign sinpi cospi tanpi log1pmx log1pexp log1mexp lgamma1p)),
    ['logspace_add','logspace_add',[qw(logx logy)],[undef,undef]],
    ['logspace_sub','logspace_sub',[qw(logx logy)],[undef,undef]],
    ['pow1p','pow1p',[qw(x y)],[undef,undef]],
    ['abs','fabs',['x'],[undef]],
    ['sqrt','sqrt',['x'],[undef]],
    ['exp','exp',['x'],[undef]],
    ['log','log',['x'],[undef]],
    ['log1p','log1p',['x'],[undef]],
    ['expm1','expm1',['x'],[undef]],
    ['floor','floor',['x'],[undef]],
    ['ceiling','ceil',['x'],[undef]],
) {
    push @spec, { name => $s->[0], c => $s->[1], params => $s->[2],
        defaults => $s->[3], mode => 's', family => 'special' };
}
sub specs { @spec }
1;

__END__

=head1 NAME

Math::Rmath::Registry - Internal Mathlib binding specifications

=head1 AUTHOR

Dr Suman Khanal

=head1 LICENSE

GPL-2-or-later.

=cut
