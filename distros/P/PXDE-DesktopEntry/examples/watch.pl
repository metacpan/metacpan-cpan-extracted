use v5.36;
use Linux::Event::Loop;
use PXDE::DesktopEntry::Catalog;
my $loop = Linux::Event::Loop->new;
my $catalog = PXDE::DesktopEntry::Catalog->new;
$catalog->watch(loop => $loop, on_change => sub ($catalog, $changes) {
    for my $kind (qw(added removed updated)) {
        say "$kind: $_" for $changes->{$kind}->@*;
    }
});
say 'Watching application entries. Press Ctrl-C to exit.';
$loop->run;
