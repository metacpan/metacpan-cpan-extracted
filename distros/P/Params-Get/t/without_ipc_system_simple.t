#!/usr/bin/env perl

# IPC::System::Simple is not a runtime prerequisite, so the module must load
# without it. Release 0.17 did not: "use autodie qw(:all)" needs it.

use strict;
use warnings;

use Test::Most;
use Test::Without::Module 'IPC::System::Simple';

require_ok('Params::Get');
is_deeply(Params::Get::get_params('key', 'value'), { key => 'value' }, 'and it works');

done_testing();
