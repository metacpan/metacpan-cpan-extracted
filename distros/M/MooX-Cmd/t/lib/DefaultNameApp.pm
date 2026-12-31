package DefaultNameApp;

use Moo;
use MooX::Cmd;

has '+command_execute_method_name' => (default => sub { 'go' });

sub go { return 'app' }

1;
