#!/usr/bin/env perl
# Chandra::ContextMenu in a live page (0.32): a right-click reaches Perl, the
# page draws the items it is sent - labels as text, whatever they hold - and a
# click on a row runs the item's action.
#
#     CHANDRA_LIVE_TESTS=1 prove -b t/110_contextmenu_live.t
use strict;
use warnings;
use Test::More;

plan skip_all => 'set CHANDRA_LIVE_TESTS=1 to run the tests that open windows' unless $ENV{CHANDRA_LIVE_TESTS};
plan skip_all => 'the live tests need a display' if $^O ne 'darwin' && $^O ne 'MSWin32' && !$ENV{DISPLAY} && !$ENV{WAYLAND_DISPLAY};

use Chandra::App;
use Cpanel::JSON::XS ();

my $quoted = q{Don't "quote" <b>me</b> \\ caf} . "\x{e9}";
my $app = Chandra::App->new(title => 'Context menu live', width => 400, height => 300);
my (@ran, $report);
$app->bind('report', sub { $report = $_[0]; return 1 });
$app->set_content('<div id="ed" style="width:300px;height:200px">right-click here</div>'
    . '<div class="row" id="row-1"><b id="inner">bold</b> text</div>');
my @targets;
$app->context_menu('.row', sub { push @targets, $_[0]; return [ { label => 'Row' } ] });
$app->context_menu('#ed', [
    { label => $quoted, action => sub { push @ran, 'quoted' } },
    { separator => 1 },
    { label => 'Wrap', checkable => 1, action => sub { push @ran, "wrap $_[0]" } },
    { label => 'Off', disabled => 1, action => sub { push @ran, 'off' } },
    { label => 'More', submenu => [ { label => 'Inner', action => sub { push @ran, 'inner' } } ] },
    { label => 'Save', accel => 'mod+s', action => sub { push @ran, 'save' } },
]);

# the menu the page draws, row by row
my $read_js = <<'JS';
(function(){
  var m = document.querySelector('.chandra-ctx-menu');
  var rows = [];
  if (m) Array.prototype.forEach.call(m.children, function(r){
    if (r.className === 'chandra-ctx-sep') { rows.push({sep:1}); return; }
    var label = '', check = null, hint = null, arrow = 0;
    Array.prototype.forEach.call(r.children, function(s){
      if (s.className === 'chandra-ctx-check') check = s.textContent;
      else if (s.className === 'chandra-ctx-sc') hint = s.textContent;
      else if (s.className === 'chandra-ctx-sub-arrow') arrow = 1;
      else if (s.className !== 'chandra-ctx-icon') label = s.textContent;
    });
    rows.push({label:label, check:check, hint:hint, arrow:arrow, disabled:/disabled/.test(r.className) ? 1 : 0});
  });
  window.chandra.invoke('report', [JSON.stringify(rows)]);
})();
JS
my $open_js = "document.getElementById('ed').dispatchEvent(new MouseEvent('contextmenu',"
            . "{bubbles:true,cancelable:true,clientX:20,clientY:30}));";
my $click_js = sub { my ($i) = @_; "document.querySelectorAll('.chandra-ctx-menu > .chandra-ctx-item')[$i].click();" };

our $waited = 0;
my @steps = (
    sub { $app->eval($open_js); 1 },
    sub { $report = undef; $app->eval($read_js); 1 },
    sub {
        return 0 unless defined $report;
        my $rows = Cpanel::JSON::XS->new->decode($report);
        is(scalar @$rows, 6, 'a right-click shows the menu: six rows');
        is($rows->[0]{label}, $quoted, 'a label with quotes, markup, a backslash and an accent is shown as text');
        ok($rows->[1]{sep}, 'a separator');
        is($rows->[2]{check}, '', 'an unchecked checkbox');
        ok($rows->[3]{disabled}, 'a disabled item');
        ok($rows->[4]{arrow}, 'a submenu');
        is($rows->[5]{hint}, $^O eq 'darwin' ? "\x{2318}S" : 'Ctrl+S', 'an accelerator shown as a hint');
        $app->eval($click_js->(1));    # Wrap
        1;
    },
    sub { return 0 unless @ran; is_deeply(\@ran, ['wrap 1'], 'a click on the checkbox runs its action with its new state'); 1 },
    sub { $app->eval($open_js); 1 },
    sub { $report = undef; $app->eval($read_js); 1 },
    sub {
        return 0 unless defined $report;
        my $rows = Cpanel::JSON::XS->new->decode($report);
        is($rows->[2]{check}, "\x{2713}", 'opened again, the checkbox is checked');
        $app->eval($click_js->(0));    # the quoted one
        1;
    },
    sub { return 0 unless @ran > 1; is_deeply(\@ran, [ 'wrap 1', 'quoted' ], 'a click on an item runs its action'); 1 },
    sub { $app->eval("document.getElementById('inner').dispatchEvent(new MouseEvent('contextmenu',{bubbles:true,cancelable:true,clientX:5,clientY:5}));"); 1 },
    sub { return 0 unless @targets; is($targets[0]{id}, 'row-1', 'a right-click inside a matched element reports that element, not the one clicked'); is($targets[0]{tag}, 'DIV', 'with its tag'); 1 },
    sub { $app->eval($open_js); 1 },
    sub { $app->eval($click_js->(3)); $waited = 0; 1 },    # Off: disabled
    sub { return 0 if ++$waited < 30; is(scalar @ran, 2, 'a click on a disabled row does nothing'); 1 },
);

my ($n, $since) = (0, 0);
$app->on_tick(sub {
    $n++;
    return if $n < 5 + $since;           # give the page and the bridge a few turns
    if (!@steps || $n > 2000) {
        fail('the page did not answer') if @steps;
        done_testing;
        $app->terminate;
        return;
    }
    if ($steps[0]->()) { shift @steps; $since = $n - 3 }
});
$app->run;
