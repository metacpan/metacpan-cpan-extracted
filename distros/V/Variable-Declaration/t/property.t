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
use Variable::Declaration;

fc->configure_global(num_runs => 10);
my $int = fc->integer(min => -50, max => 50);

property 'let assigns lists like my' => [fc->array($int, max_length => 6)], sub {
    local %Variable::Declaration::metadata;
    my ($items) = @_;
    my ($first, undef, @rest) = @$items;
    let ($head, undef,
         @tail) = @$items;
    is [$head, @tail], [$first, @rest];
};

property 'const rejects scalar reassignment' => [$int], sub {
    local %Variable::Declaration::metadata;
    my ($n) = @_;
    const $x = $n;
    my $info = Variable::Declaration::info(\$x);
    is $info->declaration, 'const';
    eval { $x = $n + 1 };
    like $@, qr/read-only/;
    is $x, $n;
};

sub Int () { 'Local::Int' }
sub Local::Int::check { defined $_[1] && $_[1] =~ /^-?\d+\z/ }
sub Local::Int::get_message { 'Invalid Int' }

property 'static lifetime and checking levels' => [fc->nat(2), $int, fc->string], sub {
    local %Variable::Declaration::metadata;
    my ($level, $n, $suffix) = @_;
    my $bad = "x$suffix";
    local $Variable::Declaration::LEVEL = $level;
    # Compile fresh state variables for each trial.
    my $run = eval q{sub {
        static Int $x = shift;
        my $old = $x;
        $x = shift;
        return $old;
    }};
    die $@ if $@;
    eval { $run->($n, $bad) };
    if ($level == 2) {
        like $@, qr/Invalid Int/;
        is $run->($n + 1, $n), $n;
    }
    else {
        is $@, '';
        is $run->($n + 1, $n), $bad;
    }

    eval q{ let Int $x = $bad };
    if ($level) { like $@, qr/Invalid Int/ }
    else        { is $@, '' }
};

done_testing;
