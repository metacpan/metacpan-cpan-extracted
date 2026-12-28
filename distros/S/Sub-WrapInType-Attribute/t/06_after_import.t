use strict;
use warnings;
use Test2::V0;

# No other import may follow here: it would wrap what this one has left

{ use Sub::WrapInType::Attribute pkg => 'Later' }
{
    package Later;
    use Types::Standard -types;
    sub number :WrapSub([] => Int) { 'not a number' }
}

isa_ok \&Later::number, ['Sub::WrapInType'], 'a sub after the block of the import is wrapped';
like dies { Later::number() }, qr/Int/, '... and checked';

done_testing;
