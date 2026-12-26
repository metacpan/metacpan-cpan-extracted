use strict;
use warnings;
BEGIN {
    unless (eval { require Test2::V0; require Test2::Tools::FastCheck; 1 }) {
        require Test::More;
        Test::More::plan(skip_all => 'Test2::V0 and Test2::Tools::FastCheck are needed');
    }
}
use Test2::V0;
use Test2::Tools::FastCheck;
use Sub::Meta;

my $type = fc->constant_from('Int', 'Str', '型', '0', q{a'b}, '\n', '$x@a');
my $types = fc->array($type, max_length => 5);

property 'minimum and maximum argument counts' =>
    [fc->array(fc->tuple(fc->boolean, fc->boolean), max_length => 5),
     fc->constant_from(0, 1), fc->boolean], sub {
    my ($flags, $shift, $rest) = @_;
    my @args = map { +{ named => $_->[0], optional => $_->[1] } } @$flags;
    my $p = Sub::Meta::Parameters->new(
        args => \@args, nshift => $shift, slurpy => $rest ? 'Str' : undef,
    );
    my $min = $shift;
    my $max = $rest ? 'Inf' : $shift + @args;
    for my $arg (@args) {
        $min += $arg->{named} ? 2 : 1 unless $arg->{optional};
        $max = 'Inf' if $arg->{named};
    }
    is $p->args_min, $min;
    is $p->args_max, $max;
};

property 'strict equality is symmetric' => [$types, fc->constant_from('', '0', 'f')], sub {
    my ($args, $name) = @_;
    my $a = Sub::Meta->new(args => $args, subname => $name);
    my $b = Sub::Meta->new(args => $args);
    is !!$a->is_same_interface($b), !!$b->is_same_interface($a);
};

property 'inlined checks and diagnostics agree with direct checks' =>
    [$types, $type, $types], sub {
    my ($args, $name, $returns) = @_;
    my %spec = (subname => $name, args => $args, returns => $returns);
    my $meta = Sub::Meta->new(%spec);
    my $extended = Sub::Meta->new(%spec, args => [@$args, 'Int']);
    for my $mode ('', 'relaxed_') {
        my $check = "is_${mode}same_interface";
        my $inline = $check . '_inlined';
        my $error = $mode . 'error_message';
        my $src = $meta->$inline('$_[0]');
        my $run = eval "sub { $src }" or die $@;
        for my $other ($meta, $extended) {
            my $pass = !!$meta->$check($other);
            is !!$run->($other), $pass;
            is $meta->$error($other) eq '', $pass;
        }
    }
}, num_runs => 20;

done_testing;
