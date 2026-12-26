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
use Types::Standard qw(Int Enum);
use Function::Return;

property 'a wrapped sub returns the values of the original' => [ fc->array(fc->integer, min_length => 1, max_length => 4) ], sub {
    my ($values) = @_;
    my $wrapped = Function::Return->wrap_sub(sub { @$values }, [ (Int) x @$values ]);
    my @got = $wrapped->();
    is \@got, $values;
};

my $word = fc->string(unit => fc->constant_from('a', '!', '@', '$', '\\', '{', '}', ' '), min_length => 1, max_length => 4);

property 'an Enum of any strings accepts its members and rejects another' => [ $word ], sub {
    my ($value) = @_;
    my $given = $value;
    my $wrapped = Function::Return->wrap_sub(sub { $given }, [ Enum[$value] ]);
    is $wrapped->(), $value;
    $given = "${value}x";
    like dies { $wrapped->() }, qr/^Invalid return in fun/;
};

done_testing;
