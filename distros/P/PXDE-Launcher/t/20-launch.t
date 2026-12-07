use v5.36;
use Test::More;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use PXDE::Launcher;
use Linux::Event::Loop;
my $dir = tempdir(CLEANUP => 1);
make_path("$dir/applications");
open my $fh, '>', "$dir/applications/fixture.desktop" or die $!;
print {$fh} "[Desktop Entry]\nType=Application\nName=Fixture\nExec=/bin/true\nDBusActivatable=true\n";
close $fh or die $!;
my $loop = Linux::Event::Loop->new;
my $launcher = PXDE::Launcher->new(loop => $loop,
    catalog => PXDE::DesktopEntry::Catalog->new(data_dirs => [$dir]));
my $exit;
my $p = $launcher->launch('fixture.desktop', on_exit => sub ($p) {
    $exit = $p->exit_code;
    $loop->stop;
});
isa_ok($p, 'Linux::Event::Kernel::Process');
$loop->run_for(2);
is($exit, 0, 'Exec fallback runs and child exit is collected');
done_testing;
