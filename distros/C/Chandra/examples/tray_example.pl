#!/usr/bin/env perl
#
# Example: System Tray with context menu
#
# Demonstrates Chandra::Tray with menu items, separators, a checkbox,
# a submenu of radio items, a disabled item, a handler that changes the
# tray, and a click on the icon.  The tray icon persists while the app runs.
#

use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../blib/lib", "$FindBin::Bin/../blib/arch";
use Chandra::App;

my $app = Chandra::App->new(
    title  => 'Tray Demo',
    width  => 400,
    height => 300,
);

$app->set_content(<<'HTML');
<html>
<body style="font-family:sans-serif;padding:20px">
  <h2>System Tray Demo</h2>
  <p>Right-click the tray icon for the context menu.</p>
  <p id="status">Status: running</p>
</body>
</html>
HTML

my $tray = $app->tray(
    icon    => '',
    tooltip => 'Tray Demo',
);

my $status = sub {
    my ($text) = @_;
    $app->eval("document.getElementById('status').textContent = 'Status: $text'");
};

$tray->add_item('Say Hello' => sub { $status->('hello from tray!') });

$tray->add_separator;

# a checkbox: its state has changed when the handler runs
$tray->add_item({
    label   => 'Notifications',
    type    => 'checkbox',
    checked => 1,
    handler => sub {
        my ($item) = @_;
        $status->('notifications ' . ($item->{checked} ? 'on' : 'off'));
    },
});

# a submenu of radio items: one of the group is checked
$tray->add_submenu('Theme' => [
    map {
        my $theme = $_;
        { label => $theme, type => 'radio', group => 'theme', checked => $theme eq 'Light',
          handler => sub { $status->("theme $theme") } }
    } qw(Light Dark System)
]);

# a handler may change the tray
my $count = 0;
$tray->add_item('Clicked 0 times' => sub {
    my ($item, $tray) = @_;
    $count++;
    $tray->update_item($item->{id}, label => "Clicked $count time" . ($count == 1 ? '' : 's'));
});

$tray->add_item({ label => 'Not available', disabled => 1 });

$tray->add_separator;

$tray->add_item('Quit' => sub {
    $tray->remove;
    $app->terminate;
});

$tray->on_click(sub { $status->('the icon was clicked') });

$tray->show;

$app->run;

=head1 NAME

tray_example.pl - Chandra system tray example

=head1 DESCRIPTION

This example demonstrates how to create a system tray icon with a context menu using Chandra::Tray. It includes menu items that trigger callbacks to update the application status and quit the application.

=cut