#!/usr/bin/env perl
use strict;
use warnings;
use RmlUi::Application;

my $app = RmlUi::Application->new(title => 'RmlUi application', width => 640, height => 400);
my $doc = $app->load_document_from_string(<<'RML');
<rml><head><style>
body { background-color: #17243a; color: white; padding: 30px; font-size: 22px; }
button { display: block; padding: 12px; margin-top: 20px; background-color: #356ab3; }
button:hover { background-color: #548ed8; }
</style></head><body>
<h1>Hello from Perl!</h1>
<div id="message">Click the button.</div>
<button id="count">Click me</button>
<button id="quit">Quit</button>
</body></rml>
RML
my $count = 0;
my $message = $doc->get_element_by_id('message');
$doc->get_element_by_id('count')->add_event_listener(click => sub {
    RmlUi::defer(sub { $message->set_inner_rml('Clicks: ' . ++$count) });
});
$doc->get_element_by_id('quit')->add_event_listener(click => sub { $app->quit });
$doc->show;
$app->run;
