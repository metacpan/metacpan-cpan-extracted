use strict;
use warnings;
use Test::More;
use RmlUi;

ok(!eval { RmlUi::create_context('bad', 1, 1); 1 }, 'requires initialization');
RmlUi::initialize();
ok(!eval { RmlUi::create_context('bad', 0, 1); 1 }, 'rejects invalid dimensions');
my $ctx = RmlUi::create_context('same', 100, 100);
my $doc = $ctx->load_document_from_string('<rml><body><div id="x"/></body></rml>');
my $el = $doc->get_element_by_id('x');
my $alias = $doc->get_element_by_id('x');
undef $el;
ok($alias->is_valid, 'destroying a Perl wrapper does not delete native element');
$ctx->close;
ok(!$doc->is_valid && !$alias->is_valid, 'context destruction expires descendants');
my $next = RmlUi::create_context('same', 100, 100);
ok($next->is_valid && !$ctx->is_valid, 'reused name does not revive context');
ok(!eval { $ctx->update; 1 }, 'stale context throws');
my $next_doc = $next->load_document_from_string('<rml><body><div id="x"/></body></rml>');
my $next_el = $next_doc->get_element_by_id('x');
RmlUi::shutdown();
ok(!$next->is_valid && !$next_doc->is_valid && !$next_el->is_valid,
    'shutdown invalidates all handles');
RmlUi::initialize();
my $again = RmlUi::create_context('same', 100, 100);
ok($again->is_valid && !$next->is_valid && !$next_el->is_valid,
    'reinitialization does not revive old handles');
RmlUi::shutdown();

my $status = system($^X, '-Mblib', '-MRmlUi', '-e',
    'RmlUi::initialize(); our $c=RmlUi::create_context("exit",100,100); our $d=$c->load_document_from_string("<rml><body/></rml>");');
is($status, 0, 'implicit interpreter shutdown with live handles');

done_testing;
