use strict;
use warnings;
use Test2::V0;
use Test2::Require::Module 'Test2::Tools::FastCheck';
use Test2::Tools::FastCheck;
use Contextual::Diag;

local $SIG{__WARN__} = sub { };

my $value = fc->oneof(fc->constant_from(0, '0', '', '0.0', ' '), fc->string, fc->integer);

property 'a wrapped value is used like the value' => [$value], sub {
    my ($v) = @_;
    my $wrapped = contextual_diag($v);
    is "$wrapped", "$v";
    is !!$wrapped, !!$v;
    is $wrapped eq $v, !!1;
};

property 'a list is returned as it is' => [ fc->array($value, max_length => 5) ], sub {
    my ($values) = @_;
    my @got = contextual_diag(@$values);
    is \@got, $values;
};

done_testing;
