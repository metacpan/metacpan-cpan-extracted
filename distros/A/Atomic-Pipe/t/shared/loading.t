use Test2::V0;

# Atomic::Pipe tries to load Atomic::Pipe::XS. If that is missing, a __DIE__
# hook of the program must not see it.
my @died;

BEGIN {
    delete $ENV{ATOMIC_PIPE_NO_XS};
    unshift @INC => sub { die "$_[1] is not installed\n" if $_[1] eq 'Atomic/Pipe/XS.pm'; return };
    $SIG{__DIE__} = sub { push @died => @_ };
}
use Atomic::Pipe;
BEGIN { $SIG{__DIE__} = 'DEFAULT' }

is(Atomic::Pipe->BACKEND, 'PP', 'the module loads without Atomic::Pipe::XS');
is(\@died,                [],   'the __DIE__ hook did not run');

done_testing;
