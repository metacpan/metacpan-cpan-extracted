package StdApp;

use Moo;
use MooX::Cmd;

our $BUILT = 0;

sub BUILD { $BUILT++ }

sub execute { return 'app' }

# for the tester: what a caller of execute_return gets has to be what it reads
around execute_return => sub {
    my ($orig, $self) = @_;
    my $rv = $self->$orig;
    return $rv && ['wrapped', @$rv];
};

1;
