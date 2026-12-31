package GoApp::Cmd::onlygo;

use Moo;

sub go { push @GoApp::EXECUTED, 'go'; return 'go' }

1;
