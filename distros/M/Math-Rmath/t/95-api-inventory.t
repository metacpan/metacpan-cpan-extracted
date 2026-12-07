use v5.36;
use Test::More;
use Math::Rmath;
use Math::Rmath::Registry;
use Scalar::Util qw(refaddr);

sub text ($file) {
    open my $fh,'<',$file or die "$file: $!";
    local $/; return <$fh>;
}
my %guides = map { $_=>text($_) } qw(USAGE.md docs/API.md docs/COVERAGE.md);
my @vector = qw(from zeros length copy inplace not_inplace to_arrayref to_list
    to_scalar at slice set where select select_map is_na is_nan as_native
    sum mean min max median var sd logspace_sum quantile quantiles IQR sort argsort order);
my %expected = map { $_=>1 } (@vector,map { $_->{mode} ne 'r' ? $_->{name} : () }
    Math::Rmath::Registry::specs());
my %actual = map { $_=>1 } grep {
    /\A[A-Za-z]\w*\z/ && !/\A(?:BEGIN|CLONE_SKIP|DESTROY)\z/ &&
        MathVector->can($_)
} keys %MathVector::;
is_deeply(\%actual,\%expected,'every public MathVector method is inventoried');
my @rng = qw(new kind normal_kind set_seed state checkpoint copy supports next_stream next_substream);
my %rng_expected = map { $_=>1 } @rng;
my %rng_actual = map { $_=>1 } grep {
    /\A[A-Za-z]\w*\z/ && !/\A(?:BEGIN|CLONE_SKIP|DESTROY|looks_like_number)\z/ &&
        Math::Rmath::RNG->can($_)
} keys %Math::Rmath::RNG::;
is_deeply(\%rng_actual,\%rng_expected,'every public RNG method is inventoried');
my %names = map { $_=>1 } (@vector,@rng,@Math::Rmath::EXPORT_OK,'include_dir','sort');
for my $file (qw(USAGE.md docs/API.md docs/COVERAGE.md)) {
    for my $name (keys %names) {
        ok($guides{$file} =~ /\b\Q$name\E\b/,"$name named in $file");
    }
}
for my $case (
    ['rbeta',{shape1=>2,shape2=>3,ncp=>1}],
    ['rf',{df1=>5,df2=>8,ncp=>1}],
    ['rt',{df=>8,ncp=>-1}],
) {
    my ($name,$p) = @$case;
    subtest "composite noncentral $name" => sub {
        my @args = map { ($_,$p->{$_}) } keys %$p;
        my $rng = Math::Rmath::RNG->new(seed=>42);
        no strict 'refs';
        my $f = \&{"Math::Rmath::$name"};
        my $values = $f->(4,@args,rng=>$rng)->to_arrayref;
        $rng->set_seed(42);
        is_deeply($f->(4,@args,rng=>$rng)->to_arrayref,$values,'fixed-call replay');
        my $before = $rng->state;
        is($f->(0,@args,rng=>$rng)->length,0,'zero count');
        is_deeply($rng->state,$before,'zero count does not advance');
        for my $n (-1,.5,NA,Inf,NaN) {
            eval { $f->($n,@args,rng=>$rng) };
            ok(ref($@) && $@->isa('X::Rmath'),'invalid count rejected');
        }
        eval { $f->(4,@args,out=>mv(0),rng=>$rng) };
        ok(ref($@) && $@->isa('X::Rmath'),'wrong output length');
        is_deeply($rng->state,$before,'preflight failures did not advance');
        my $out = MathVector->zeros(4);
        is(refaddr($f->(4,@args,out=>$out,rng=>$rng)),refaddr($out),'explicit output identity');
        ok(!grep(!defined($_) || $_ != $_,@{$out->to_arrayref}),'finite nonmissing output');
    };
}
done_testing;
