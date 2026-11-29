#!/usr/bin/env perl
# The default menu bar on a Mac, live: the NSMenu AppKit has, the Edit menu's
# key equivalents doing their work in the webview, and Cmd+Q ending the event
# loop through the application delegate.
#
#     CHANDRA_LIVE_TESTS=1 prove -b t/101_cocoa_menu_live.t
#
# The key equivalents are sent to [NSApp mainMenu] performKeyEquivalent:, the
# way AppKit sends a Cmd-key press, and the edit actions then travel the
# responder chain to the focused WKWebView. It needs a logged-in session that
# can give the window focus, and it uses the general pasteboard.
#
# A process can initialise one webview, and the app's exit at the end of run
# ends the process, so everything happens in one run. The last step is Cmd+Q:
# it must end the loop (the plan would come up short if the process died at
# once, and the next tick fails the test if the loop went on) and the process
# must then exit through webview_exit (a watchdog fails the test if it hangs).
use strict;
use warnings;
use Test::More;

plan skip_all => 'the default menu bar is a macOS feature' unless $^O eq 'darwin';
plan skip_all => 'set CHANDRA_LIVE_TESTS=1 to run the tests that open windows' unless $ENV{CHANDRA_LIVE_TESTS};

use Chandra;
use Chandra::App;
use Chandra::Clipboard;

plan tests => 12;

use constant CMD => 1 << 20;

# --- watchdog: a hang inside AppKit never returns to Perl, so alarm cannot help ---
my $parent = $$;
my $watchdog = fork;
die "fork: $!" unless defined $watchdog;
if ($watchdog == 0) {
    for (1 .. 90) {
        sleep 1;
        exit 0 if getppid() != $parent;   # the test process is gone
    }
    print STDERR "# watchdog: the test process did not exit, killing it\n";
    kill 'KILL', $parent;
    exit 0;
}

my $app = Chandra::App->new(title => 'Menu Live', width => 360, height => 220);
my $wv  = $app->webview;
my $reported;
$app->bind('report', sub { $reported = $_[0]; return 1 });
$app->set_content('<textarea id="t" style="width:300px;height:80px">hello menu</textarea>');

# the items of a menu in a comparable form: the key's modifiers only when there is a key
sub items_of {
    my ($menu, $name) = @_;
    return [ map {
        $_->{separator} ? 'separator'
      : join(' | ', do { (my $t = $_->{title}) =~ s/%s/$name/; $t }, $_->{action}, $_->{key},
                    $_->{key} eq '' ? '' : join('+', @{ $_->{mods} }))
    } @{ $menu->{items} } ];
}

my $n = 0;
my $stage = 'start';
my ($since, $quit_sent);

$app->on_tick(sub {
    $n++;
    if ($quit_sent) {
        fail('the event loop ended after Cmd+Q');
        $app->terminate;
        return;
    }
    return if $n < 3;   # let the page load

    if ($stage eq 'start') {
        my $live = Chandra::_xs_test_cocoa_main_menu();
        my $spec = Chandra::_xs_test_default_menu();
        is($live->{state}, 1, 'the default menu bar is the main menu');
        my $name = $live->{menus}[0]{title};
        is_deeply([ map { $_->{title} } @{ $live->{menus} } ], [ $name, 'Edit', 'Window' ],
            "the $name, Edit and Window menus");
        for my $i (0 .. 2) {
            is_deeply(items_of($live->{menus}[$i], $name), items_of($spec->[$i], $name),
                "the $spec->[$i]{role} menu has the items of the table, with their key equivalents");
        }
        is(Chandra::_xs_test_cocoa_install_default_menu(), 1, 'installing again keeps the same menu');

        $wv->_xs_test_cocoa_focus;
        $app->eval("var t=document.getElementById('t'); t.focus();");
        $stage = 'copy';
        $since = $n;
        return;
    }

    if ($stage eq 'copy' && $n >= $since + 5) {
        Chandra::Clipboard->set_text('before');
        ok(Chandra::_xs_test_cocoa_key('a', CMD), 'Cmd+A is a key equivalent of the main menu');
        ok(Chandra::_xs_test_cocoa_key('c', CMD), 'Cmd+C is one too');
        $stage = 'wait_copy';
        $since = $n;
        return;
    }

    if ($stage eq 'wait_copy') {
        my $text = Chandra::Clipboard->get_text // '';
        return if $text ne 'hello menu' && $n < $since + 300;
        is($text, 'hello menu', 'Cmd+A, Cmd+C select and copy the textarea through the Edit menu');
        Chandra::Clipboard->set_text('pasted text');
        $app->eval("var t=document.getElementById('t'); t.value=''; t.focus();");
        $stage = 'paste';
        $since = $n;
        return;
    }

    if ($stage eq 'paste' && $n >= $since + 5) {
        ok(Chandra::_xs_test_cocoa_key('v', CMD), 'Cmd+V is a key equivalent');
        $stage = 'wait_paste';
        $since = $n;
        return;
    }

    if ($stage eq 'wait_paste') {
        if (($n - $since) % 10 == 0) {
            $app->eval("window.chandra.invoke('report',[document.getElementById('t').value]);");
        }
        return if (!defined $reported || $reported ne 'pasted text') && $n < $since + 300;
        is($reported, 'pasted text', 'Cmd+V pastes into the textarea');
        $stage = 'quit';
        return;
    }

    if ($stage eq 'quit') {
        # the delegate cancels the terminate: and ends this loop; run() then
        # exits through webview_exit, whose terminate: goes through
        $quit_sent = 1;
        ok(Chandra::_xs_test_cocoa_key('q', CMD), 'Cmd+Q is handled and the process is still here');
        return;
    }
});

$app->run;

# not reached: the app's exit ends the process
fail('run returned');
