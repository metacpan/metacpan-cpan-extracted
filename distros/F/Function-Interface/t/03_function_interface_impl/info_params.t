use Test2::V0;

use Function::Interface::Impl;
use Function::Parameters;
fun hello() {}

my $info = Function::Interface::Impl::info_params \&hello;

isa_ok $info, 'Sub::Meta';
ok !$info->is_method;
is $info->parameters->args, [];

sub plain {}
is Function::Interface::Impl::info_params(\&plain), undef, 'not a function of Function::Parameters';

done_testing;
