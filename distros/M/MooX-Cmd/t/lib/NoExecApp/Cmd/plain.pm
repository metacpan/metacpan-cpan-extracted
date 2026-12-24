package NoExecApp::Cmd::plain;

use Moo;

sub execute { push @NoExecApp::EXECUTED, ref $_[0]; return 'ran' }

1;
