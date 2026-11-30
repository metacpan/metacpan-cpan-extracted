#!/usr/bin/env perl
use strict;
use warnings;
use RmlUi;

my $font = shift;
my $ctx = RmlUi::open_window(title => 'RmlUi native window', width => 640, height => 400);
my $family = shift // (defined $font ? "DejaVu Sans" : "LatoLatin");
if (defined $font) {
    RmlUi::load_font_face($font) or die "Cannot load font: $font\n";
}
my $doc = $ctx->load_document_from_string(qq{
<rml><head><style>
body { font-family: "$family"; font-size: 22px; color: white;
       background-color: #17243a; padding: 30px; }
button { display: block; background-color: #356ab3; padding: 12px; margin-top: 20px; }
button:hover { background-color: #548ed8; }
</style></head><body>
<h1>RmlUi + SDL3 + OpenGL</h1>
<div id="message">Click the button.</div>
<button id="button">Click me</button>
</body></rml>
}) or die "Document load failed";
my $count = 0;
my $message = $doc->get_element_by_id('message');
$doc->get_element_by_id('button')->add_event_listener(click => sub {
    RmlUi::defer(sub { $message->set_inner_rml('Clicks: ' . ++$count) });
});
$doc->show;
do {
    $ctx->update or die "Update failed";
    $ctx->render or die "Render failed";
} while ($ctx->process_events(1000));
RmlUi::shutdown();
