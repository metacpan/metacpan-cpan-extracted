use Test2::V0;

use Function::Interface::Impl;
use Function::Return;
sub hello :Return() {}

my $info = Function::Interface::Impl::info_return \&hello;

isa_ok $info, 'Sub::Meta::Returns';
is $info->list, [];

sub plain {}
is Function::Interface::Impl::info_return(\&plain), undef, 'no return types';

done_testing;
