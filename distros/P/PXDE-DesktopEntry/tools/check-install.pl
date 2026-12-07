use v5.36;
use File::Find;
use Test::More;
my $stage = shift // die "Usage: perl tools/check-install.pl staging-directory\n";
my @libraries;
find({ no_chdir => 1, wanted => sub {
    push @libraries, substr($_, 0, -length('/PXDE/DesktopEntry.pm')) if m{/PXDE/DesktopEntry\.pm\z};
}}, $stage);
is(scalar @libraries, 1, 'one installed library');
unshift @INC, @libraries;
require PXDE::DesktopEntry;
require PXDE::DesktopEntry::Catalog;
is($PXDE::DesktopEntry::VERSION, '0.001', 'installed version');
like($INC{'PXDE/DesktopEntry.pm'}, qr/\A\Q$stage\E\//, 'loaded from staging directory');
my $entry = PXDE::DesktopEntry->new(text => "[Desktop Entry]\nType=Application\nName=Installed\nExec=app %F after\n");
is_deeply([$entry->argv(files => ['two words'])], ['app', 'two words', 'after'], 'installed modules work');
done_testing;
