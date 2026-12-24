package NoExecApp::Cmd::echo;

use Moo;
use MooX::Cmd execute_from_new => 0;

sub execute
{
    my ($self, $args_ref, $chain_ref) = @_;
    return (@$args_ref, map { ref } @$chain_ref);
}

1;
