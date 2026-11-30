use strict;
use warnings;
use Test::More;
use RmlUi;

ok(!eval { RmlUi::defer(sub {}); 1 }, 'defer outside dispatch rejected');
RmlUi::initialize();
my $ctx = RmlUi::create_context('defer', 100, 100);
my $doc = $ctx->load_document_from_string('<rml><body><div id="target"></div></body></rml>');
my $target = $doc->get_element_by_id('target');
my @order;
my $event;
my $token = $target->add_event_listener(click => sub {
    $event = shift;
    push @order, 'event';
    RmlUi::defer(sub {
        ok(!$event->is_active, 'native event expired before deferred work');
        $target->set_inner_rml('<span id="child"></span>');
        push @order, 'first';
    });
    RmlUi::defer(sub { push @order, 'second' });
    ok(!$target->get_element_by_id('child'), 'DOM unchanged during event');
});
my $other = $target->add_event_listener(click => sub { push @order, 'other' });
ok($target->dispatch_event('click'), 'dispatch result retained');
is_deeply(\@order, [qw(event other first second)], 'deferred FIFO after listeners');
ok($target->get_element_by_id('child'), 'safe structural change');
$target->remove_event_listener($token);
$target->remove_event_listener($other);

my $ran = 0;
$token = $target->add_event_listener(click => sub {
    RmlUi::defer(sub { ++$ran });
    die "event failure\n";
});
ok(!eval { $target->dispatch_event('click'); 1 }, 'event failure propagates');
is($@, "event failure\n", 'event error retained');
is($ran, 0, 'failed event discards deferred callbacks');
$target->remove_event_listener($token);

$token = $target->add_event_listener(click => sub {
    RmlUi::defer(sub { die "deferred failure\n" });
    RmlUi::defer(sub { ++$ran });
});
ok(!eval { $target->dispatch_event('click'); 1 }, 'deferred failure propagates');
is($@, "deferred failure\n", 'deferred error retained');
is($ran, 0, 'later work discarded after deferred failure');
$target->remove_event_listener($token);

$token = $target->add_event_listener(click => sub {
    RmlUi::defer(sub { ++$ran });
});
$target->dispatch_event('click');
is($ran, 1, 'next dispatch succeeds without leftover work');
$target->remove_event_listener($token);
RmlUi::shutdown();
done_testing;
