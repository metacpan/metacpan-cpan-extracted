use strict;
use warnings;
use RmlUi;

my @contexts = (
    RmlUi::open_window(title => 'First window', width => 320, height => 200),
    RmlUi::create_window('second', title => 'Second window', width => 320, height => 200),
);

for my $ctx (@contexts) {
    my $doc = $ctx->load_document_from_string(
        '<rml><body style="background-color:#20242b;color:white;padding:20px">' .
        '<div>Independent window</div><button id="close">Close this window</button>' .
        '</body></rml>');
    my $window = $ctx->window;
    $doc->get_element_by_id('close')->add_event_listener(click => sub {
        RmlUi::defer(sub { $window->close });
    });
    $doc->show;
}

while (@contexts) {
    for my $ctx (@contexts) {
        next unless $ctx->is_valid;
        $ctx->update or die "Update failed";
        $ctx->render or die "Render failed";
    }
    # One event pump handles input for every native window.
    my ($pump) = grep { $_->is_valid } @contexts;
    $pump->process_events(1000) if $pump;
    for my $ctx (@contexts) {
        next unless $ctx->is_valid;
        my $window = $ctx->window;
        $window->close if $window->close_requested;
    }
    @contexts = grep { $_->is_valid } @contexts;
}
RmlUi::shutdown() if RmlUi::is_initialized();
