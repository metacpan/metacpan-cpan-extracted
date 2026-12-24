use v5.24;
use warnings;
use Test2::V0;
use Scalar::Util qw(weaken);
use Future;
use Future::Ready ();

{
    package Local::Source;
    use parent -norequire, 'Future';
    our ($source, $registrations, $context);
    sub on_ready {
        ++$registrations if $_[0] == $source;
        shift->SUPER::on_ready(@_);
    }
    sub wrap_cb {
        my ($self, $op, $cb) = @_;
        my $saved = $context;
        return sub { local $context = $saved; $cb->(@_) };
    }
}

my $source = $Local::Source::source = Local::Source->new;
my ($context, $queue, @old);
{
    local $Local::Source::context = {};
    weaken($context = $Local::Source::context);
    for (1..10_000) {
        my $capture = {};
        weaken($old[$_] = $capture);
        my $reg = Future::Ready::_subscribe_ready($source, sub { $capture->{ran}++ });
        $queue //= $reg->[0];  # Inspect our own dispatcher, never Future internals.
        $reg->remove;
    }
}
is scalar(grep defined, @old), 0, 'retired callbacks released their captures';
is scalar(keys %$queue), 0, 'no occupied slots during an empty interval';
ok defined $context, 'one wrapper context stays with the pending dispatcher';
my $seen;
Future::Ready::_subscribe_ready($source, sub { ++$seen });
is $Local::Source::registrations, 1, 'one source registration, including a late join';
$source->done;
is $seen, 1, 'only the new viewer was called';
ok !defined $context, 'the wrapper released its context on completion';

my $unowned = Future->new;
my $reg = Future::Ready::_subscribe_ready($unowned, sub {});
weaken $unowned;
ok !defined $unowned, 'the dispatcher and handle do not pin an unused source';
$reg->remove;

my $report = $Local::Source::source = Local::Source->new;
$Local::Source::registrations = 0;
my (@waits, @ends, @captures);
for (1..10_000) {
    my $end = Future->new;
    my $wait = Future::Ready::select_ready($report, $end);
    my $data = {};
    $wait->on_ready(sub { $data->{called}++ });
    weaken($waits[$_] = $wait);
    weaken($ends[$_] = $end);
    weaken($captures[$_] = $data);
    $wait->cancel if $_ % 3 == 1;
    $end->done if $_ % 3 == 2;
}
is $Local::Source::registrations, 1, 'bounded even across dropped waits';
is scalar(grep defined, @waits, @ends, @captures), 0, 'no abandoned waits, end inputs or captures';
my $late = Future::Ready::select_ready($report);
$report->done;
is [$late->get], [exact_ref($report)], 'late viewer can still join';

my $only = Future->new;
my $wait = Future::Ready::select_ready($only);
weaken $only;
ok defined $only, 'live wait holds inputs';
undef $wait;
ok !defined $only, 'discard releases input';

my ($winner, $unused) = (Future->new, Future->new);
my $view = Future::Ready::select_ready($winner, $unused);
weaken $unused;
my $released;
$view->on_ready(sub { $released = !defined $unused });
$winner->done;
ok $released, 'pending input released before application code runs';
done_testing;
