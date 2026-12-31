package GoApp::Cmd::both;

use Moo;

sub go { push @GoApp::EXECUTED, 'go'; return 'go' }

sub execute { push @GoApp::EXECUTED, 'execute'; return 'execute' }

1;
