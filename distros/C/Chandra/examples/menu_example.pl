#!/usr/bin/env perl
#
# Example: a native menu bar
#
# Demonstrates Chandra::Menu: File with accelerators, the standard Edit, View
# and Window menus (copy, paste, zoom and full screen done by the platform), a
# Format menu with a checkbox and a submenu of radio items, items enabled and
# renamed while the app runs, and Quit ending run() like the close button.
#

use strict;
use warnings;
use utf8;
use FindBin;
use lib "$FindBin::Bin/../blib/lib", "$FindBin::Bin/../blib/arch";
use Chandra::App;
use Cpanel::JSON::XS ();

my $app = Chandra::App->new(
    title  => 'Menu Demo',
    width  => 640,
    height => 420,
);

$app->set_content(<<'HTML');
<html>
<body style="font-family:sans-serif;padding:16px">
  <h2>Native menu bar</h2>
  <textarea id="doc" rows="10" cols="60">Select some text and use Edit › Copy, or Ctrl+C / Cmd+C.</textarea>
  <p id="status">Ready.</p>
</body>
</html>
HTML

my $json = Cpanel::JSON::XS->new->allow_nonref;
sub status {
    my ($text) = @_;
    $app->eval("document.getElementById('status').textContent = " . $json->encode($text));
}
sub style {
    my ($prop, $value) = @_;
    $app->eval("document.getElementById('doc').style.$prop = " . $json->encode($value));
}

my $saved = 0;
my $menu = $app->menu;

$menu->add_standard('app');    # macOS only
$menu->add_menu(File => [
    { label => 'New',      accel => 'mod+n', handler => sub { style(opacity => 1); status('New document') } },
    { label => 'Save',     accel => 'mod+s', name => 'save', handler => sub {
          my ($item, $menu) = @_;
          $saved++;
          $menu->update_item('save', label => "Save ($saved)");
          $menu->update_item('revert', disabled => 0);
          status("Saved $saved time" . ($saved == 1 ? '' : 's'));
      } },
    { label => 'Revert',   name => 'revert', disabled => 1, handler => sub {
          $_[1]->update_item('revert', disabled => 1);
          status('Reverted');
      } },
    { separator => 1 },
    { role => 'quit' },
], name => 'file');
$menu->add_standard('edit');
$menu->add_standard('view');
$menu->add_menu(Format => [
    { label => 'Word wrap', type => 'checkbox', checked => 1, handler => sub {
          my ($item) = @_;
          style(whiteSpace => $item->{checked} ? 'pre-wrap' : 'pre');
          status('Word wrap ' . ($item->{checked} ? 'on' : 'off'));
      } },
    { label => 'Font', submenu => [
        map { my $font = $_; {
            label => $font, type => 'radio', group => 'font', checked => $font eq 'Sans',
            handler => sub { style(fontFamily => lc $font eq 'mono' ? 'monospace' : lc $font); status("Font: $font") },
        } } qw(Sans Serif Mono)
    ] },
]);
$menu->add_standard('window');
$menu->add_standard('help', about => sub { status('Chandra menu demo') },
                            items => [ { label => 'Chandra on CPAN', handler => sub { status('https://metacpan.org/dist/Chandra') } } ]);

$menu->on_activate(sub { status("Chose $_[0]{label}") });
$app->on_close(sub { print "Bye\n" });

$app->run;
