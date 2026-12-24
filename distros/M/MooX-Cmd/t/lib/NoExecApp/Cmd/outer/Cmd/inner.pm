package NoExecApp::Cmd::outer::Cmd::inner;

use Moo;
use MooX::Cmd execute_from_new => 0;

sub execute { push @NoExecApp::EXECUTED, ref $_[0]; return 'ran' }

1;
