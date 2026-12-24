package NoExecApp::Cmd::outer;

use Moo;
use MooX::Cmd;

sub execute { push @NoExecApp::EXECUTED, ref $_[0]; return 'ran' }

1;
