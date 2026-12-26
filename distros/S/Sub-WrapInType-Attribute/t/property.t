use strict;
use warnings;
use Test2::V0;
use Test2::Require::Module 'Test2::Tools::FastCheck';
use Test2::Tools::FastCheck;

use Sub::WrapInType::Attribute;
use Types::Standard -types;

sub plain { return [@_] }
sub typed :WrapSub([Int, Str] => ArrayRef) { return [@_] }

property 'a wrapped sub returns what the sub returns' => [ fc->integer, fc->string ], sub {
    my ($n, $s) = @_;
    is typed($n, $s), plain($n, $s);
};

property 'a wrong argument is rejected' => [ fc->constant_from('', 'x', undef, [], {}), fc->string ], sub {
    my ($bad, $s) = @_;
    ok dies { typed($bad, $s) };
};

done_testing;
