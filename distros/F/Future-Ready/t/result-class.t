use v5.24;
use warnings;
use Test2::V0;
use Future;
use Future::Ready qw(select_ready);

# Two independent drivers can have the same class. An instance constructor
# must see the selected prototype, even if the result is already ready.
{
    package Local::A;
    use parent -norequire, 'Future';
    our $from;
    sub new {
        my ($proto) = @_;
        $from = $proto if ref $proto;
        return $proto->SUPER::new;
    }
    package Local::B;
    use parent -norequire, 'Future';
}

for my $ready (0, 1) {
    my $plain = Future->new;
    $plain->done if $ready;
    my ($a, $b) = (Local::A->new, Local::B->new);
    for my $case (
        ['plain inputs only', 'Future', $plain, timeout => Future->new],
        ['first subclass', 'Local::A', $plain, $a, $b],
        ['owned in place', 'Local::B', $plain, owned => [Local::B->new], $a],
        ['plain timeout', 'Local::B', $plain, $b, $a, timeout => Future->new],
        ['non-plain timeout', 'Local::B', $plain, $a, timeout => Local::B->new],
    ) {
        my ($label, $class, @args) = @$case;
        my $wait = select_ready(@args);
        is ref($wait), $class, "$label (ready at entry = $ready)";
        $wait->cancel unless $wait->is_ready;
    }
    my $clock = Local::A->new;
    local $Local::A::from;
    my $wait = select_ready($plain, $a, timeout => $clock);
    is $Local::A::from, exact_ref($clock), 'use the timer object even for the same subclass';
    $wait->cancel unless $wait->is_ready;
}

my ($a, $b, $timer) = (Local::A->done, Local::B->done, Local::B->new);
my $wait = select_ready($a, $b, timeout => $timer);
is [$wait->get], [exact_ref($a), exact_ref($b)], 'driver choice cannot reorder the snapshot';
{
    my ($work, $clock) = (Local::A->done, Local::A->done);
    local $Local::A::from;
    my $tie = select_ready($work, timeout => $clock);
    is $Local::A::from, exact_ref($clock), 'timer supplies the prototype even on an immediate same-class tie';
    is [$tie->get], [exact_ref($work)], 'only the work is returned on that tie';
}
done_testing;
