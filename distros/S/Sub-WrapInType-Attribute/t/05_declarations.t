use strict;
use warnings;
use Test2::V0;

# The attribute is declared after the block of the import
{ use Sub::WrapInType::Attribute pkg => 'Later' }
{
    package Later;
    use Types::Standard -types;
    sub number :WrapSub([] => Int) { 'not a number' }
    sub method :WrapMethod([] => Int) { 'not a number' }
}

isa_ok \&Later::number, ['Sub::WrapInType'], 'a later sub is wrapped';
isa_ok \&Later::method, ['Sub::WrapInType'], 'a later method is wrapped';
like dies { Later::number() }, qr/Int/, '... and checked';
like dies { Later->method() }, qr/Int/, '... as the method is';

{
    package Own;
    our @seen;
    sub MODIFY_CODE_ATTRIBUTES { push @seen, @_[2 .. $#_]; grep { $_ ne 'Local' && $_ ne 'Unknown' } @_[2 .. $#_] }
    sub before :Local {}
    use Sub::WrapInType::Attribute;
    use Sub::WrapInType::Attribute;
    use Types::Standard -types;
    sub after :Local {}
    sub wrapped :WrapSub([] => Int) { 1 }
    sub both :Local :WrapSub([] => Int) { 2 }
}

is \@Own::seen, [qw(Local Local Local)], 'the handler of the package receives the other attributes';
isa_ok \&Own::wrapped, ['Sub::WrapInType'], 'WrapSub with an own handler';
isa_ok \&Own::both, ['Sub::WrapInType'], 'both attributes on one sub';
is Own::both(), 2, '... which returns its value';

{
    package Forward;
    use Sub::WrapInType::Attribute;
    use Types::Standard -types;
    sub outer :WrapSub([] => Int);
    { sub inner :WrapSub([] => Int) { 1 } }
    sub outer { 'not a number' }
}

isa_ok \&Forward::outer, ['Sub::WrapInType'], 'a forward declaration is wrapped with its body';
like dies { Forward::outer() }, qr/Int/, '... and checked';

{
    package Caller;
    our @from;
    sub MODIFY_CODE_ATTRIBUTES { push @from, (caller 1)[0]; return }
    use Sub::WrapInType::Attribute;
}
{ package Caller; sub a :Local {} }
is \@Caller::from, ['Caller'], 'the handler sees the declaring package as its caller';

done_testing;
