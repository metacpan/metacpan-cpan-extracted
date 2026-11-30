use strict;
use warnings;
use Test::More;
use Scalar::Util qw(weaken);
use RmlUi;

RmlUi::initialize();
my $ctx = RmlUi::create_context('events', 320, 240);
my $doc = $ctx->load_document_from_string(
    '<rml><body><div id="parent"><div id="child"/></div></body></rml>');
my $parent = $doc->get_element_by_id('parent');
my $child = $doc->get_element_by_id('child');
my @phases;
my $snapshot;
my $capture = $parent->add_event_listener('click', sub {
    push @phases, $_[0]{phase};
}, 1);
my $bubble = $parent->add_event_listener('click', sub {
    push @phases, $_[0]{phase};
});
my $target = $child->add_event_listener('click', sub {
    $snapshot = shift;
    push @phases, $snapshot->{phase};
    $snapshot->{current_target}->set_property('width', '42px');
});
ok($child->dispatch_event('click', { message => 'hello' }), 'dispatch');
is_deeply(\@phases, [qw(capture target bubble)], 'event phases');
is($snapshot->{type}, 'click', 'event type copied');
is($snapshot->{target}->id, 'child', 'target handle');
is($snapshot->{current_target}->id, 'child', 'current target handle');
is($snapshot->{parameters}{message}, 'hello', 'parameter copied');
like($child->get_property('width'), qr/^42(?:\.0+)?px$/, 'property updated in callback');
ok(!$child->remove_event_listener($bubble), 'wrong element cannot remove listener');
ok($child->remove_event_listener($target), 'remove target listener');
ok(!$child->remove_event_listener($target), 'already removed');
$parent->remove_event_listener($capture);
$parent->remove_event_listener($bubble);

my $count = 0;
my $self_removing;
$self_removing = $child->add_event_listener('click', sub {
    ++$count;
    $child->remove_event_listener($self_removing);
});
$child->dispatch_event('click');
$child->dispatch_event('click');
is($count, 1, 'self-removal safe');

my $held = [];
my $weak = $held;
weaken($weak);
my $closure = do { my $copy = $held; sub { scalar @$copy } };
my $token = $child->add_event_listener('click', $closure);
undef $held;
undef $closure;
ok(defined $weak, 'listener retains callback');
$child->remove_event_listener($token);
ok(!defined $weak, 'removed listener releases callback');

my $exception = bless {}, 'Local::Exception';
my $bad = $child->add_event_listener('click', sub { die $exception });
my $later = 0;
my $after = $child->add_event_listener('click', sub { ++$later });
my $ok = eval { $child->dispatch_event('click'); 1 };
ok(!$ok, 'callback exception rethrown');
is($@, $exception, 'exception object preserved');
is($later, 0, 'later callbacks skipped');
ok($child->is_valid, 'runtime usable after exception');
$child->remove_event_listener($bad);
$child->dispatch_event('click');
is($later, 1, 'subsequent dispatch works');
$child->remove_event_listener($after);

my $unsafe = $child->add_event_listener('click', sub { $doc->close });
$ok = eval { $child->dispatch_event('click'); 1 };
ok(!$ok, 'structural operation rejected during callback');
like($@, qr/not allowed during an event callback/, 'reentrancy error');
ok($doc->is_valid, 'document not closed');
$child->remove_event_listener($unsafe);

my $unload = $doc->add_event_listener('unload', sub { die "unload failure\n" });
$ok = eval { $doc->close; 1 };
ok(!$ok, 'implicit unload event exception rethrown');
is($@, "unload failure\n", 'unload exception preserved');
ok(!$doc->is_valid, 'native close completed before exception');
$ctx->update;
ok(!$snapshot->{target}->is_valid, 'retained event handle expires');
is($snapshot->{parameters}{message}, 'hello', 'retained event data survives');

my $other = $ctx->load_document_from_string('<rml><body><div id="x"/></body></rml>');
my $x = $other->get_element_by_id('x');
my $held2 = [];
my $weak2 = $held2;
weaken($weak2);
my $closure2 = do { my $copy = $held2; sub { scalar @$copy } };
$x->add_event_listener('click', $closure2);
undef $held2;
undef $closure2;
$other->set_inner_rml('<div id="new"/>');
ok(!defined $weak2, 'DOM replacement releases native listener closure');

my $held3 = [];
my $weak3 = $held3;
weaken($weak3);
my $closure3 = do { my $copy = $held3; sub { scalar @$copy } };
$other->add_event_listener('click', $closure3);
undef $held3;
undef $closure3;
RmlUi::shutdown();
ok(!defined $weak3, 'shutdown releases callback');
done_testing;
