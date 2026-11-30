use strict;
use warnings;
use Config;
use Test::More;
use RmlUi;

ok(RmlUi::initialize(), 'initialize');
my $ctx = RmlUi::create_context('ownership', 100, 100);
my $doc = $ctx->load_document_from_string('<rml><body><div id="x"/></body></rml>');
my $element = $doc->get_element_by_id('x');

# An ordinary alias is the same Perl object; a copied ID is not.
my $alias = $element;
ok($alias->is_valid, 'ordinary alias is valid');
my $id = $$element;
my $fake = bless \$id, 'RmlUi::Element';
ok(!$fake->is_valid, 'fabricated handle rejected');
ok(!eval { $fake->id; 1 }, 'fabricated handle cannot access native object');
undef $fake;
ok($element->is_valid, 'fabricated handle destruction cannot remove genuine handle');
is($element->id, 'x', 'genuine handle remains usable');

SKIP: {
    skip 'Perl was built without ithreads', 5 unless $Config{useithreads};
    require threads;
    my $worker = threads->create(sub {
        my $active = RmlUi::is_initialized();
        my $init_ok = eval { RmlUi::initialize(); 1 };
        my $init_error = $@;
        my $shutdown_ok = eval { RmlUi::shutdown(); 1 };
        return [$active, $init_ok, $init_error, $shutdown_ok];
    });
    my $result = $worker->join;
    ok(!$result->[0], 'other interpreter does not own runtime');
    ok(!$result->[1], 'other interpreter cannot initialize active runtime');
    like($result->[2], qr/already owned/, 'ownership error');
    ok(!$result->[3], 'other interpreter cannot shut down runtime');
    ok($ctx->is_valid && $element->is_valid, 'owner remains usable after thread exit');
}

$ctx->close;
ok(!$element->is_valid, 'real native teardown expires handle');
RmlUi::shutdown();
done_testing;
