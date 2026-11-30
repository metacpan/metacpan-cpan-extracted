use strict;
use warnings;
use utf8;
use Test::More;
use RmlUi;
use RmlUi::Input qw(KI_A KM_SHIFT KI_FIRST_CUSTOM_KEY KI_LAST_CUSTOM_KEY);

ok(RmlUi::initialize(), 'initialize');
is(KI_A, 12, 'native key value');
is(KM_SHIFT, 2, 'native shift mask');
is(KI_FIRST_CUSTOM_KEY, 177, 'first custom key');
is(KI_LAST_CUSTOM_KEY, 250, 'last custom key');

ok(!RmlUi::load_font_face('rmlui-nonexistent-font-file.ttf'), 'missing font fails');
ok(!eval { RmlUi::load_font_face('unused.ttf', 0, -1); 1 }, 'negative face index rejected');
SKIP: {
    my ($font) = grep { defined($_) && -f $_ } (
        $ENV{RMLUI_TEST_FONT},
        '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
        '/usr/share/fonts/TTF/DejaVuSans.ttf',
        '/usr/share/fonts/dejavu-sans-fonts/DejaVuSans.ttf',
    );
    skip 'Set RMLUI_TEST_FONT to an installed font file', 1 unless $font;
    ok(RmlUi::load_font_face($font, 1), 'load real font');
}

my $ctx = RmlUi::create_context('input', 400, 300);
is($ctx->density_independent_pixel_ratio, 1, 'default density');
$ctx->set_density_independent_pixel_ratio(2);
is($ctx->density_independent_pixel_ratio, 2, 'density changed');
ok(!eval { $ctx->set_density_independent_pixel_ratio(0); 1 }, 'invalid density rejected');
my $doc = $ctx->load_document_from_string(q{
<rml><head><style>
body { width: 400px; height: 300px; margin: 0px; padding: 0px; }
#target { position: absolute; left: 20px; top: 30px; width: 100px;
 height: 50px; padding: 5px; border-width: 2px; border-color: white;
 background-color: red; }
</style></head><body><button id="target"></button></body></rml>
});
my $target = $doc->get_element_by_id('target');
$doc->show;
ok($ctx->update, 'layout update');
my @box = $target->bounding_box;
is_deeply(\@box, [20, 30, 114, 64], 'main border box');
is_deeply([$target->client_size], [110, 60], 'client size');
is_deeply([$target->scroll_offset], [0, 0], 'initial scroll offset');
$target->set_scroll_offset(0, 0);
is(scalar(() = $target->scroll_size), 2, 'scroll size pair');
ok(defined $ctx->next_update_delay, 'update delay');

my @mouse;
$target->add_event_listener('mousedown', sub { push @mouse, $_[0] });
$target->add_event_listener('mouseup', sub { push @mouse, $_[0] });
$target->add_event_listener('click', sub { push @mouse, $_[0] });
$ctx->process_mouse_move(40, 40);
is($ctx->hover_element->id, 'target', 'mouse hits element');
ok($ctx->is_mouse_interacting, 'mouse interacting');
$ctx->process_mouse_button_down(0);
$ctx->process_mouse_button_up(0);
is_deeply([map { $_->{type} } @mouse], [qw(mousedown mouseup click)], 'native mouse events');
is($mouse[0]{parameters}{button}, 0, 'mouse button parameter');

ok($target->focus, 'focus target');
is($ctx->focus_element->id, 'target', 'focused element');
my @keys;
my @text;
$target->add_event_listener('keydown', sub { push @keys, $_[0] });
$target->add_event_listener('keyup', sub { push @keys, $_[0] });
$target->add_event_listener('textinput', sub { push @text, $_[0]{parameters}{text} });
$ctx->process_key_down(KI_A, KM_SHIFT);
$ctx->process_text_input('é');
$ctx->process_key_up(KI_A, KM_SHIFT);
is_deeply([map { $_->{type} } @keys], [qw(keydown keyup)], 'native key events');
is($keys[0]{parameters}{key_identifier}, KI_A, 'key identifier parameter');
is_deeply(\@text, ['é'], 'Unicode native text event');

my $bad = $target->add_event_listener('keydown', sub { die "input failure\n" });
ok(!eval { $ctx->process_key_down(KI_A); 1 }, 'input callback exception rethrown');
is($@, "input failure\n", 'input exception preserved');
$target->remove_event_listener($bad);
ok(!eval { $ctx->process_key_down(251); 1 }, 'invalid key rejected');
ok(!eval { $ctx->process_mouse_button_down(-1); 1 }, 'invalid button rejected');
$ctx->process_mouse_wheel(0, 1);
$ctx->process_mouse_leave;
$target->blur;
$ctx->close;
ok(!$target->is_valid, 'layout/input handles expire on close');
RmlUi::shutdown();
done_testing;
