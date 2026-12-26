use strict;
use warnings;

# Skipped without the libraries: the other tests of this distribution only need Test::More
BEGIN {
    unless (eval { require Test2::V0; require Test2::Tools::FastCheck; 1 }) {
        require Test::More;
        Test::More::plan(skip_all => 'Test2::V0 and Test2::Tools::FastCheck are needed');
    }
}

use Test2::V0;
use Test2::Tools::FastCheck;
use utf8;

# Each case, including every shrink, needs a fresh package
my $serial = 0;

my $name = fc->tuple(
    fc->constant_from(qw(a f _ x é Ā 猫)),
    fc->string(unit => fc->constant_from(qw(a b 0 _ é Ā)), max_length => 6),
)->map(sub { join '', 'n', @{ $_[0] } });

property 'local subroutines and constants disappear, inherited methods and variables remain' =>
    [ fc->unique_array($name, min_length => 1, max_length => 4) ], sub {
        my ($names) = @_;
        my $package = 'Trial' . ++$serial;
        my $subs = join "\n", map { "sub $_ { 0 } use constant K$_ => 1; our \$$_ = 2;" } @$names;
        my $base = join "\n", map { "sub $_ { 3 }" } @$names;
        eval qq{
            use utf8;
            package ${package}Base; $base
            package $package;
            our \@ISA = ('${package}Base');
            use namespace::allclean;
            $subs
            1;
        } or die $@;
        for my $sub (@$names) {
            is $package->can($sub), "${package}Base"->can($sub), "$sub is the inherited one";
            ok !$package->can("K$sub"), "K$sub is cleaned";
            no strict 'refs';
            is ${"${package}::$sub"}, 2, "\$$sub remains";
        }
    };

done_testing;
