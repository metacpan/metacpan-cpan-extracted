package GoApp;

use Moo;
use MooX::Cmd execute_method_name => 'go';

our @EXECUTED;

sub go { push @EXECUTED, 'app'; return 'app' }

1;
