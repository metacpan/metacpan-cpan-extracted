use strict;
use warnings;
use Test::More;
use RmlUi;
use RmlUi::Application;

for my $args ([x => 1], [y => 2], [x => undef, y => 0],
        [x => 1.5, y => 0], [x => -2147483649, y => 0],
        [x => 0, y => 2147483648]) {
    ok(!eval { RmlUi::open_window(@$args); 1 }, 'invalid position rejected');
}
ok(!RmlUi::is_initialized(), 'validation leaves runtime unclaimed');
RmlUi::initialize();
my $headless = RmlUi::create_context('headless', 10, 10);
is($headless->window, undef, 'headless context has no native window');
RmlUi::shutdown();
ok(!eval { $headless->window; 1 }, 'stale context rejected');

subtest 'native window control' => sub {
    plan skip_all => 'set RMLUI_TEST_WINDOW=1 to test native windows'
        unless $ENV{RMLUI_TEST_WINDOW};
    my $app = RmlUi::Application->new(title => 'Window control', width => 320,
        height => 100, hidden => 1, borderless => 1, x => 10, y => 20);
    my $ctx = $app->context;
    my $window = $app->window;
    isa_ok($window, 'RmlUi::Window');
    ok($window->is_valid, 'native window valid');
    ok(!$window->is_visible, 'starts hidden');
    ok($window->is_borderless, 'starts borderless');
    my ($w, $h) = $window->size;
    ok($w > 0 && $h > 0, 'logical window dimensions');
    my $native = $window->native_handle;
    ok(length($native->{platform}), 'video driver reported');
    if ($native->{platform} eq 'x11') {
        ok($native->{window} > 0, 'XID available before show');
        ok($native->{screen} >= 0, 'X11 screen available');
        my @position = $window->position;
        is(scalar(@position), 2, 'position pair');
        $window->set_position(30, 40);
        pass('position request succeeds');
    }
    ok(!eval { $window->set_size(0, 100); 1 }, 'invalid size rejected');
    ok(!eval { $window->set_position(1); 1 }, 'incomplete position rejected');
    $window->set_size(360, 120);
    $window->show;
    ok($window->is_visible, 'show changes visibility');
    ok($ctx->process_events(0), 'process native events');
    ok($ctx->update, 'layout succeeds');
    ok($ctx->render, 'render succeeds');
    $window->hide;
    ok(!$window->is_visible, 'hide changes visibility');
    $app->close;
    ok(!$window->is_valid, 'shutdown invalidates window');
    ok(!eval { $window->show; 1 }, 'stale window cannot show');
    my $next = RmlUi::open_window(width => 200, height => 100);
    ok($next->window->is_visible, 'legacy default visible');
    ok(!$next->window->is_borderless, 'legacy default decorated');
    ok(!$window->is_valid, 'new runtime does not revive old window');
    ok(!eval { $window->hide; 1 }, 'stale window cannot hide new window');
    ok($next->window->is_visible, 'new window remains visible');
    RmlUi::shutdown();
    done_testing;
};
done_testing;
