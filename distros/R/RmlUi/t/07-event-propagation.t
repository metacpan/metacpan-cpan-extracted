use strict;
use warnings;
use Test::More;
use RmlUi;

RmlUi::initialize();
my $ctx = RmlUi::create_context('propagation', 100, 100);
my $doc = $ctx->load_document_from_string(
    '<rml><body><div id="parent"><div id="child"/></div></body></rml>');
my $parent = $doc->get_element_by_id('parent');
my $child = $doc->get_element_by_id('child');
my @calls;
my $retained;
$parent->add_event_listener('click', sub { push @calls, 'bubble' });
my $one = $child->add_event_listener('click', sub {
    $retained = shift;
    isa_ok($retained, 'RmlUi::Event');
    ok($retained->is_active, 'active in callback');
    ok($retained->is_interruptible, 'click interruptible');
    $retained->stop_propagation;
    push @calls, 'one';
});
my $two = $child->add_event_listener('click', sub { push @calls, 'two' });
ok(!$child->dispatch_event('click'), 'native propagation stopped');
is_deeply(\@calls, [qw(one two)], 'other target listeners run but not bubble');
ok(!$retained->is_active, 'snapshot inactive after dispatch');
is($retained->{type}, 'click', 'snapshot readable');
ok(!eval { $retained->stop_propagation; 1 }, 'expired event cannot stop propagation');
$child->remove_event_listener($one);
$child->remove_event_listener($two);

@calls = ();
my $first = $child->add_event_listener('click', sub {
    $_[0]->stop_immediate_propagation;
    push @calls, 'immediate';
});
my $second = $child->add_event_listener('click', sub { push @calls, 'later' });
ok(!$child->dispatch_event('click'), 'immediate stop');
is_deeply(\@calls, ['immediate'], 'no later listener');
$child->remove_event_listener($first);
$child->remove_event_listener($second);

my $bad = $child->add_event_listener('click', sub {
    $retained = shift;
    die "callback error\n";
});
ok(!eval { $child->dispatch_event('click'); 1 }, 'exception rethrown');
ok(!$retained->is_active, 'exception clears active event');
$child->remove_event_listener($bad);
$ctx->close;
RmlUi::shutdown();
done_testing;
