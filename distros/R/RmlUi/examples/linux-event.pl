use strict;
use warnings;
use RmlUi;
use Linux::Event::Loop;
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);

# Optional example: Linux::Event is not required by RmlUi itself.
my $loop = Linux::Event::Loop->new;
my @contexts = (
    RmlUi::open_window(title => 'Panel', width => 480, height => 100),
    RmlUi::create_window('tools', title => 'Tools', width => 320, height => 200),
);
for my $ctx (@contexts) {
    my $doc = $ctx->load_document_from_string(
        '<rml><body style="background-color:#20242b;color:white;padding:12px">' .
        '<div>Linux::Event and RmlUi share one thread.</div></body></rml>');
    $doc->show;
}

# SDL owns the fd. Register level-triggered readiness only; SDL drains it.
# The callback itself does not need to do work. run_once returns promptly
# and we pump SDL after the reactor turn.
my $fd = RmlUi::event_fd();
my $watch = defined $fd ? $loop->watch(fd => $fd, read => sub {}) : undef;
my $deadline = 0;
my $fallback = 0.050; # SDL has events not covered by the X11 fd.
my $ok = eval {
    while (@contexts) {
        my $events = RmlUi::pump_events(256);
        my @closing = grep { $_->window->close_requested } @contexts;
        # Remove the borrowed descriptor registration before final closure.
        if (@closing == @contexts && $watch) {
            $watch->cancel;
            undef $watch;
        }
        $_->window->close for @closing;
        @contexts = grep { $_->is_valid } @contexts;
        last unless @contexts;

        my $now = clock_gettime(CLOCK_MONOTONIC);
        if ($events || $now >= $deadline) {
            for my $ctx (@contexts) {
                $ctx->update or die "Update failed";
                $ctx->render or die "Render failed";
            }
            $deadline = clock_gettime(CLOCK_MONOTONIC) + RmlUi::next_update_delay();
        }

        # Do not starve other fds if SDL reaches its event budget.
        my $remaining = $deadline - clock_gettime(CLOCK_MONOTONIC);
        my $wait = $remaining < $fallback ? $remaining : $fallback;
        my $ms = $events == 256 || $wait <= 0 ? 0 : int($wait * 1000 + 0.999);
        $loop->run_once($ms);
    }
    1;
};
my $error = $@;
$watch->cancel if $watch;
RmlUi::shutdown() if RmlUi::is_initialized();
die $error unless $ok;
