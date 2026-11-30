use strict;
use warnings;
use utf8;
use Test::More;
use File::Temp qw(tempfile);
use RmlUi;

ok(RmlUi::initialize(), 'initialize');
my $ctx = RmlUi::create_context('test', 800, 600);
isa_ok($ctx, 'RmlUi::Context');
is($ctx->name, 'test', 'context name');
is_deeply([$ctx->dimensions], [800, 600], 'dimensions');
$ctx->set_dimensions(640, 480);
is_deeply([$ctx->dimensions], [640, 480], 'new dimensions');
ok(!defined RmlUi::create_context('test', 1, 1), 'duplicate name rejected');
my $doc = $ctx->load_document_from_string(
    '<rml><body><div id="container"><span id="child">hello</span></div></body></rml>'
);
isa_ok($doc, 'RmlUi::Document');
isa_ok($doc, 'RmlUi::Element');
my $parent = $doc->get_element_by_id('container');
my $child = $doc->get_element_by_id('child');
isa_ok($child, 'RmlUi::Element');
is($child->tag_name, 'span', 'tag');
is($child->id, 'child', 'id');
ok(!defined $doc->get_element_by_id('missing'), 'missing element');
ok(!defined $child->get_attribute('title'), 'missing attribute');
$child->set_attribute('title', 'café');
is($child->get_attribute('title'), 'café', 'UTF-8 attribute');
$child->remove_attribute('title');
ok(!defined $child->get_attribute('title'), 'attribute removed');
ok($child->set_property('width', '42px'), 'valid property');
like($child->get_property('width'), qr/^42(?:\.0+)?px$/, 'property value');
$child->remove_property('width');
ok(!$child->set_property('not-a-property', '42px'), 'invalid property');
$child->set_inner_rml('café');
is($child->get_inner_rml, 'café', 'UTF-8 inner RML');
$doc->show;
ok($ctx->update, 'update');
ok($ctx->render, 'headless render');
ok($doc->is_visible, 'visible');
$doc->hide;
$ctx->update;
ok(!$doc->is_visible, 'hidden');

my ($fh, $path) = tempfile(SUFFIX => '.rml', UNLINK => 1);
print {$fh} '<rml><body><div id="file"/></body></rml>';
close $fh or die $!;
my $file = $ctx->load_document($path);
isa_ok($file, 'RmlUi::Document');
ok($file->get_element_by_id('file'), 'file document parsed');
$file->close;
$ctx->update;

$parent->set_inner_rml('<div id="replacement"/>');
ok(!$child->is_valid, 'replaced child expires');
ok(!eval { $child->id; 1 }, 'expired child throws');
ok($parent->get_element_by_id('replacement'), 'replacement exists');
$doc->close;
ok(!$doc->is_valid, 'close invalidates document immediately');
ok(!$parent->is_valid, 'close invalidates descendant immediately');
$ctx->update;
ok($ctx->is_valid, 'context still alive');
$ctx->close;
ok(!$ctx->is_valid, 'context closed');
RmlUi::shutdown();

done_testing;
