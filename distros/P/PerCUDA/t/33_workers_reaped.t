use v5.40;
use Test2::V0;
use Config;
use POSIX ();

skip_all 'needs a real fork' unless $Config{d_fork} && $^O ne 'MSWin32';

# perl_processes: when starting or reading the worker processes fails, the
# workers already started are stopped and waited for before run dies.

# fork can be made to fail from its $FAIL_FROM-th call in a process on
our ($FAIL_FROM, $forks);

BEGIN {
    *CORE::GLOBAL::fork = sub {
        if ($FAIL_FROM && ++$forks >= $FAIL_FROM) {
            $! = POSIX::EAGAIN();
            return undef;    ## no critic (ProhibitExplicitReturnUndef)
        }
        return CORE::fork();
    };
}

use PerCUDA;

sub double ($in, $out) {
    my $i = thread_index();
    $out->[$i] = $in->[$i] * 2;
}

my $runner = PerCUDA->new(source => \&double, engine => 'perl', perl_processes => 4);
my @in     = 1 .. 8;

sub children_left () { waitpid(-1, POSIX::WNOHANG()) }    # -1: none, whether running or not

is $runner->run(\@in, []), [ map { $_ * 2 } @in ], 'workers run normally';
is children_left(),        -1,                     'and are all waited for';

{
    local ($FAIL_FROM, $forks) = (2, 0);    # the second fork of the parent fails
    like dies { $runner->run(\@in, []) }, qr/fork failed/, 'a failing fork is reported';
}
is children_left(), -1, 'the workers started before it were waited for';

{
    local ($FAIL_FROM, $forks) = (1, 0);    # the first fork fails: nothing started
    like dies { $runner->run(\@in, []) }, qr/fork failed/, 'the first fork failing is reported';
}
is children_left(), -1, 'no worker was left';

{
    no warnings 'redefine';
    local *Storable::thaw = sub { die "unreadable message\n" };
    like dies { $runner->run(\@in, []) }, qr/unreadable message/, 'an unreadable message of a worker is reported';
}
is children_left(), -1, 'the other workers were waited for';

is $runner->run(\@in, []), [ map { $_ * 2 } @in ], 'the runner still works afterwards';
is children_left(),        -1,                     'without leaving workers';

# waiting for the workers leaves the caller's $? alone
system $^X, '-e', 'exit 3';
$runner->run(\@in, []);
is $? >> 8, 3, "run keeps the caller's \$?";

# a worker runs none of the caller's signal handlers
{
    my $parent = $$;
    pipe(my $reader, my $writer) or die "pipe: $!";
    local $SIG{CHLD} = sub { syswrite $writer, "x" if $$ != $parent };
    is $runner->run(\@in, []), [ map { $_ * 2 } @in ], 'with a CHLD handler';
    close $writer;
    is scalar(() = <$reader>), 0, 'the handler never ran in a worker';
}

done_testing;
