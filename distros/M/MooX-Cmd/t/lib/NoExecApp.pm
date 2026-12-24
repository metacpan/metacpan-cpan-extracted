package NoExecApp;

use Moo;
use MooX::Cmd;

our @EXECUTED;

sub execute { push @EXECUTED, ref $_[0]; return 'ran' }

1;
