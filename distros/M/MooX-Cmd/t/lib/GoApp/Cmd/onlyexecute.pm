package GoApp::Cmd::onlyexecute;

use Moo;

sub execute { push @GoApp::EXECUTED, 'execute'; return 'execute' }

1;
