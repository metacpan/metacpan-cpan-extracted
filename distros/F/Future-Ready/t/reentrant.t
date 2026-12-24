use v5.24;
use warnings;
use Test2::V0;
use Future;
use Future::Ready qw(select_ready);

my $slot = Future->new;
my $original = $slot;
my $next = Future->new;
$slot->on_ready(sub { $slot = $next });
my $a = select_ready($slot);
my $b = select_ready($next);
$slot->done;
ok $a->is_done && !$b->is_ready, 'reassigning a slot never redirects delivery';
is [$a->get], [exact_ref($original)] if $a->is_done;
$next->done;
is [$b->get], [exact_ref($next)];

my $source = Future->new;
my $first = select_ready($source);
my $second = select_ready($source);
$first->on_done(sub { $second->cancel });
$source->done;
ok $first->is_done && $second->is_cancelled, 'a resumed caller can retire a later viewer';

my ($early, $late) = (Future->new, Future->new);
$early->on_ready(sub { $late->done });
my $both = select_ready($early, $late);
$early->done;
is [$both->get], [exact_ref($early), exact_ref($late)], 'take the whole snapshot at first notification';

{
    package Local::Immediate;
    use parent -norequire, 'Future';
    sub on_ready {
        my ($self, $cb) = @_;
        $self->done if $self == $Local::Immediate::source;
        return $self->SUPER::on_ready($cb);
    }
}
local $Local::Immediate::source = Local::Immediate->new;
my $immediate = select_ready($Local::Immediate::source, Future->new);
ok $immediate->is_done, 'readiness during registration';
is [$immediate->get], [exact_ref($Local::Immediate::source)] if $immediate->is_done;

{
    package Local::Retry;
    use parent -norequire, 'Future';
    our $target;
    sub on_ready {
        die "registration failed\n" if defined($target) && $_[0] == $target;
        shift->SUPER::on_ready(@_);
    }
}
my $retry = Local::Retry->new;
{
    local $Local::Retry::target = $retry;
    like dies { select_ready($retry) }, qr/registration failed/, 'registration error reaches caller';
}
my $later = select_ready($retry);
$retry->done;
ok $later->is_done, 'a failed registration cannot strand a later wait';
done_testing;
