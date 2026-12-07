use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;
use RmlUi;

ok(!eval { RmlUi::create_window('second'); 1 }, 'requires native runtime');
ok(!eval { RmlUi::pump_events(); 1 }, 'pump requires runtime');
RmlUi::initialize();
ok(!eval { RmlUi::create_window('second'); 1 }, 'reject headless runtime');
for my $fn (qw(pump_events event_fd next_update_delay)) {
    my $code = RmlUi->can($fn);
    ok(!eval { $code->(); 1 }, "$fn rejects headless runtime");
}
RmlUi::shutdown();

subtest 'independent native windows' => sub {
    plan skip_all => 'set RMLUI_TEST_WINDOW=1 for multiple native windows'
        unless $ENV{RMLUI_TEST_WINDOW};

    my $dir = tempdir(CLEANUP => 1);
    my $svg = File::Spec->catfile($dir, 'icon.svg');
    my $rml = File::Spec->catfile($dir, 'shared.rml');
    open my $fh, '>', $svg or die $!;
    print {$fh} '<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32"><rect width="32" height="32" fill="red"/></svg>';
    close $fh or die $!;
    open $fh, '>', $rml or die $!;
    print {$fh} <<'RML';
<rml><head><style>
svg, .icon { display: block; width: 32px; height: 32px; }
.icon { decorator: svg(icon.svg crop-to-content); }
</style></head><body>
<div id="text">Shared font resources</div>
<svg id="file" src="icon.svg"/>
<svg id="inline" width="32" height="32"><rect width="32" height="32" fill="blue"/></svg>
<div id="decorator" class="icon"/>
<button id="key">Key target</button>
</body></rml>
RML
    close $fh or die $!;

    my $a = RmlUi::open_window(title => 'First', width => 320, height => 240);
    my $wa = $a->window;
    my $b = RmlUi::create_window('second', title => 'Second', width => 240, height => 200);
    my $wb = $b->window;
    ok($a->is_valid && $b->is_valid, 'two live contexts');
    ok($wa->is_valid && $wb->is_valid, 'two live windows');
    is($a->name, 'main', 'first context name');
    is($b->name, 'second', 'second context name');
    ok(!eval { RmlUi::create_window('second'); 1 }, 'reject duplicate context');
    for my $bad (0, -1, 1.5, 4097) {
        ok(!eval { RmlUi::pump_events($bad); 1 }, 'invalid pump budget rejected');
    }
    my $fd = RmlUi::event_fd();
    if (($^O eq 'linux' || $^O eq 'freebsd') && $wa->native_handle->{platform} eq 'x11') {
        ok(defined $fd && $fd >= 0, 'borrowed X11 fd exposed');
        if (defined $fd) {
            ok(open(my $dup, '<&', $fd), 'borrowed fd can be duplicated');
            close $dup if $dup;
            is(RmlUi::event_fd(), $fd, 'duplicating does not close SDL fd');
        }
    }
    my ($na, $nb) = ($wa->native_handle, $wb->native_handle);
    if ($na->{platform} eq 'x11') {
        isnt($na->{window}, $nb->{window}, 'distinct native X11 window IDs');
    }

    my $da = $a->load_document($rml);
    my $db = $b->load_document($rml);
    ok($da && $db, 'load same SVG assets and fonts in both windows');
    $da->show;
    $db->show;
    for (1 .. 3) {
        ok($a->process_events(0), 'central event pump');
        ok($a->update && $a->render, 'first renderer');
        ok($b->update && $b->render, 'second renderer');
    }
    sub check_pixels {
        my ($ctx, $doc, $label) = @_;
        for my $spec (['file', 255, 0, 0], ['inline', 0, 0, 255], ['decorator', 255, 0, 0]) {
            my ($id, @rgb) = @$spec;
            my ($x, $y, $w, $h) = $doc->get_element_by_id($id)->bounding_box;
            ok($w > 0 && $h > 0, "$label $id has layout");
            my $pixel = $ctx->_test_render_pixel(int($x + $w / 2), int($y + $h / 2));
            my @actual = unpack('C3', $pixel);
            ok(!grep(abs($actual[$_] - $rgb[$_]) > 5, 0 .. 2),
                "$label $id draws expected RGB (@actual)");
        }
    }
    my ($ad, $bd) = ($a->next_update_delay, $b->next_update_delay);
    is(RmlUi::next_update_delay(), $ad < $bd ? $ad : $bd, 'runtime exposes earliest update delay');
    check_pixels($a, $da, 'first');
    check_pixels($b, $db, 'second');
    my ($ka, $kb) = map { $_->get_element_by_id('key') } ($da, $db);
    my (@keys_a, @keys_b);
    $ka->add_event_listener(keydown => sub { push @keys_a, $_[0]{parameters}{key_identifier} });
    $kb->add_event_listener(keydown => sub { push @keys_b, $_[0]{parameters}{key_identifier} });
    ok($ka->focus && $kb->focus, 'independent RmlUi focus targets');
    ok($b->_test_push_event('keydown'), 'queue second window key event');
    ok(RmlUi::pump_events() > 0, 'runtime pump routes second-window key event');
    is_deeply(\@keys_a, [], 'first window receives no second-window key');
    is(scalar @keys_b, 1, 'second window receives key');
    ok($a->_test_push_event('keydown'), 'queue first window key event');
    ok(RmlUi::pump_events() > 0, 'runtime pump routes first-window key event');
    is(scalar @keys_a, 1, 'first window receives key');
    is(scalar @keys_b, 1, 'second window receives no first-window key');
    # Exercise actual SDL text events through the shared queue. Each
    # native context must keep a separate preedit range and input target.
    my $input_rml = '<rml><body><input id="input" type="text" value=""/></body></rml>';
    my ($ida, $idb) = map { $_->load_document_from_string($input_rml) } ($a, $b);
    $ida->show;
    $idb->show;
    $a->update;
    $b->update;
    my ($ia, $ib) = map { $_->get_element_by_id('input') } ($ida, $idb);
    RmlUi::pump_events();
    ok($ia->focus && $ib->focus, 'both contexts have text input targets');
    ok($a->_test_push_event('edit'), 'queue first window composition');
    RmlUi::pump_events();
    is($ia->get_attribute('value'), 'pre', 'first preedit text');
    is($ib->get_attribute('value'), '', 'second input unchanged');
    ok($b->_test_push_event('edit'), 'queue second window composition');
    RmlUi::pump_events();
    is($ib->get_attribute('value'), 'pre', 'second preedit text');
    is($ia->get_attribute('value'), 'pre', 'first composition unchanged');
    ok($a->_test_push_event('edit-clear') && $a->_test_push_event('text'), 'queue first commit');
    RmlUi::pump_events();
    is($ia->get_attribute('value'), 'done', 'first commit replaces composition');
    is($ib->get_attribute('value'), 'pre', 'second composition survives first commit');
    ok($b->_test_push_event('edit-clear') && $b->_test_push_event('text'), 'queue second commit');
    RmlUi::pump_events();
    is($ib->get_attribute('value'), 'done', 'second commit replaces composition');
    is($ia->get_attribute('value'), 'done', 'first committed input unchanged');
    $ia->blur;
    $ib->blur;
    $ida->close;
    $idb->close;
    $wb->hide;
    ok(!$wb->is_visible && $wa->is_visible, 'independent visibility');
    $wb->show;
    my @a_before = $a->dimensions;
    my @b_before = $b->dimensions;
    $wb->set_size(280, 220);
    # Poll from the first window only. A resize event for the second
    # must reach its own context without touching the first.
    my $changed = 0;
    for (1 .. 100) {
        $a->process_events(10);
        my @now = $b->dimensions;
        if ($now[0] != $b_before[0] || $now[1] != $b_before[1]) {
            $changed = 1;
            last;
        }
        select undef, undef, undef, 0.01;
    }
    ok($changed, 'second context received its resize through first event pump');
    is_deeply([$a->dimensions], \@a_before, 'first context size unchanged');

    # Closing the first window releases shared font resources and its
    # SVG resources while the second renderer is still live.
    $da->get_element_by_id('text')->add_event_listener(click => sub {
        RmlUi::defer(sub { $wa->close });
    });
    $da->get_element_by_id('text')->dispatch_event('click');
    ok(!$wa->is_valid && !$a->is_valid && !$da->is_valid, 'deferred close expires first handles');
    ok($wb->is_valid && $b->is_valid && $db->is_valid, 'second window survives');
    ok($b->update && $b->render, 'second renders after shared resource release');
    is(RmlUi::event_fd(), $fd, 'event fd survives first window closure');
    check_pixels($b, $db, 'surviving');

    for (1 .. 3) {
        my $c = RmlUi::create_window('temporary', width => 180, height => 120, hidden => 1);
        my $wc = $c->window;
        my $dc = $c->load_document($rml);
        $dc->show;
        ok($c->update && $c->render, 'temporary window renders');
        $wc->close;
        ok(!$wc->is_valid && !$c->is_valid, 'temporary handles expire');
        ok($b->update && $b->render, 'surviving renderer still works');
    }
    ok($b->_test_push_event('close'), 'queue close request');
    ok(!$b->process_events(0), 'pump reports close request');
    ok($wb->close_requested && $wb->is_valid, 'request does not destroy window');
    $wb->close;
    ok(!RmlUi::is_initialized(), 'last window shuts down runtime');
    ok(!$wb->is_valid && !$b->is_valid, 'last window handles expire');

    my $next = RmlUi::open_window(width => 200, height => 140);
    my $extra = RmlUi::create_window('second', width => 200, height => 140);
    ok(!$wa->is_valid && !$wb->is_valid, 'old window handles stay stale');
    ok($next->is_valid && $extra->is_valid, 'runtime restarted');
    ok($extra->_test_push_event('quit'), 'queue application quit');
    ok(RmlUi::pump_events() > 0, 'runtime pump consumes quit');
    ok($next->window->close_requested && $extra->window->close_requested, 'quit reaches all windows');
    RmlUi::shutdown();
    ok(!$next->is_valid && !$extra->is_valid, 'shutdown with two live windows');
    done_testing;
};
done_testing;
