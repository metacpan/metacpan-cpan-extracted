package ObjectNameApp;

use Moo;
use MooX::Cmd;

has verb => (
    is      => 'ro',
    default => sub { 'go' }
);

# reads the object, so it cannot be asked of the class
around _build_command_execute_method_name => sub { $_[1]->verb };

sub go { return 'app' }

1;
