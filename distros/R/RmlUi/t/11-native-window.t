use strict;
use warnings;
use Test::More;
use RmlUi;

ok(RmlUi->can('open_window'), 'native window entry point');
for my $args ([width => 0], [bogus => 1], [height => 2147483648]) {
    ok(!eval { RmlUi::open_window(@$args); 1 }, 'invalid window option rejected');
}
ok(!RmlUi::is_initialized(), 'validation leaves runtime unclaimed');
ok(RmlUi::initialize(), 'headless still works');
ok(!eval { RmlUi::open_window(); 1 }, 'cannot replace live backend');
my $headless = RmlUi::create_context('test', 10, 10);
ok(!eval { $headless->process_events; 1 }, 'headless has no window event queue');
RmlUi::shutdown();

SKIP: {
    skip 'set RMLUI_TEST_WINDOW=1 to exercise an actual desktop window', 24
        unless $ENV{RMLUI_TEST_WINDOW};
    my $ctx = RmlUi::open_window(title => 'RmlUi native smoke', width => 320, height => 240);
    ok($ctx && $ctx->is_valid, 'native context');
    my @size = $ctx->dimensions;
    ok($size[0] > 0 && $size[1] > 0, 'physical window size');
    my $doc = $ctx->load_document_from_string('<rml><body style="background-color: #345678"><div id="target" style="display:block;width:100px;height:100px;background-color:#ffffff"/></body></rml>');
    ok($doc, 'native document');
    my $text_doc = $ctx->load_document_from_string('<rml><body><div id="text" style="display:inline-block;">Hello <b>world</b></div></body></rml>');
    ok($text_doc, 'document with default text');
    $text_doc->show;
    $ctx->update;
    my $text = $text_doc->get_element_by_id('text');
    ok($text, 'text element found');
    my ($w, $h) = $text->client_size;
    ok($w > 0, 'bundled font supplies text width');
    ok($h > 0, 'bundled font supplies text height');
    $text_doc->close;
    $doc->show;
    ok($ctx->process_events, 'poll native events');
    ok($ctx->update, 'layout');
    my $target = $doc->get_element_by_id('target');
    my $clicked = 0;
    $target->add_event_listener(click => sub {
        RmlUi::defer(sub { ++$clicked; $target->set_inner_rml('<span id="updated"></span>') });
    });
    $target->dispatch_event('click');
    is($clicked, 1, 'deferred click callback ran');
    ok($target->get_element_by_id('updated'), 'DOM updated after event dispatch');
    ok($ctx->update, 'layout after DOM change');
    ok($ctx->render, 'present OpenGL frame');
    ok(!eval { $ctx->process_events(-1); 1 }, 'negative timeout rejected');
    ok(!eval { $ctx->process_events(0.5); 1 }, 'fractional timeout rejected');
    ok(!eval { $ctx->process_events(2147483648); 1 }, 'oversized timeout rejected');
    ok($ctx->process_events(10), 'bounded wait returns while window is open');
    my $native_window = $ctx->window;
    $ctx->close;
    ok(!$ctx->is_valid, 'closed context is stale');
    ok($native_window->is_valid, 'native runtime outlives its context');
    my $replacement = RmlUi::create_context('main', 320, 240);
    ok($replacement && $replacement->is_valid, 'replacement context on the native window');
    ok(!$ctx->is_valid, 'same name does not revive old context');
    ok($replacement->render, 'replacement context renders');
    RmlUi::shutdown();
    ok(!$ctx->is_valid, 'shutdown invalidates context');
    ok(RmlUi::initialize(), 'headless after native shutdown');
    RmlUi::shutdown();
}
done_testing;
