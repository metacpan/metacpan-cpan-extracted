package ResultApp;

use Moo;
use MooX::Cmd execute_return_method_name => 'result';

sub execute { return 'app' }

1;
