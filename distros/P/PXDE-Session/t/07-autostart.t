use v5.36;
use Test::More;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use Linux::Event::Kernel::Timer;
use PXDE::Session;
use PXDE::Session::Config;
BEGIN {
    eval { require PXDE::DesktopEntry; 1 }
        or plan skip_all => 'Install PXDE::DesktopEntry for autostart tests';
}
use PXDE::Session::Autostart;
my $dir = tempdir(CLEANUP => 1);
local $ENV{HOME} = $dir;
local $ENV{XDG_CONFIG_HOME} = "$dir/user";
local $ENV{XDG_CONFIG_DIRS} = "$dir/system:relative:$dir/other";
local $ENV{XDG_CURRENT_DESKTOP} = 'XFCE';
make_path(map { "$dir/$_/autostart" } qw(user system other));
sub file ($where, $name, $text) {
    open my $fh, '>', "$dir/$where/autostart/$name.desktop" or die $!;
    print {$fh} "[Desktop Entry]\n$text\n";
    close $fh or die $!;
}
sub app ($where, $name, $extra = '') {
    file($where, $name, "Type=Application\nName=$name\nExec=/bin/true\n$extra");
}
app('system', 'hidden');
file('user', 'hidden', 'Hidden=true');
app('system', 'override');
app('user', 'override', 'NoDisplay=true');
app('system', 'only', 'OnlyShowIn=PXDE;');
app('system', 'xfce', 'OnlyShowIn=XFCE;');
app('system', 'not', 'NotShowIn=PXDE;');
app('system', 'allowed', 'NotShowIn=XFCE;');
app('system', 'missing', 'TryExec=/no-such-pxde-exec');
app('system', 'try', 'TryExec=/bin/true');
app('system', 'bad');
file('user', 'bad', 'Type=Application');
app('other', 'override');
app('other', 'last');
app('system', 'both', "OnlyShowIn=PXDE;\nNotShowIn=XFCE;");
my @entries = PXDE::Session::Autostart->entries;
is_deeply([map { $_->[0] } @entries],
    [map { "$_.desktop" } qw(allowed last only override try)], 'autostart filters and precedence');
my ($override) = grep { $_->[0] eq 'override.desktop' } @entries;
is($override->[1]->file, "$dir/user/autostart/override.desktop", 'user copy wins');
ok($override->[1]->no_display, 'NoDisplay is allowed');

# Replace fixture list with a controlled login script.
local $ENV{XDG_CONFIG_HOME} = "$dir/run";
local $ENV{XDG_CONFIG_DIRS} = "$dir/empty";
make_path("$dir/run/autostart", "$dir/empty");
my $script = "$dir/login.pl";
open my $fh, '>', $script or die $!;
print {$fh} q{
    use Cwd qw(getcwd);
    open my $f, '>', $ARGV[0] or die $!;
    print {$f} "$ENV{XDG_CURRENT_DESKTOP}\n", getcwd(), "\n";
    close $f;
    exit 0;
};
close $fh;
my $marker = "$dir/marker";
file('run', 'login', "Type=Application\nName=Login\nExec=$^X $script $marker\nPath=$dir");
file('run', 'fail', "Type=Application\nName=Fail\nExec=/no-such-pxde-autostart");
file('run', 'stay', "Type=Application\nName=Stay\nExec=/bin/sleep 60");
my $cfg = PXDE::Session::Config->new(window_manager => ['/bin/sleep', '60'],
    autostart => 1, shutdown_timeout => 0.5);
my $s = PXDE::Session->new(config => $cfg);
my $guard = Linux::Event::Kernel::Timer->new(loop => $s->loop, every => 0.02,
    on_timer => sub ($t) {
        return unless -e $marker && !defined($s->autostart_pid('login.desktop'));
        $t->cancel;
        is($s->state, 'running', 'normal app exit leaves session running');
        ok($s->autostart_pid('stay.desktop'), 'live app is tracked');
        $s->stop;
    });
my $deadline = Linux::Event::Kernel::Timer->new(loop => $s->loop, after => 5,
    on_timer => sub ($t) { fail('autostart test deadline'); $guard->cancel; $s->stop });
is($s->run, 0, 'autostart does not make failed app fatal');
$deadline->cancel;
$guard->cancel;
is($s->autostart_pid('stay.desktop'), undef, 'live app collected on logout');
my $output;
if (open my $read, '<', $marker) { local $/; $output = <$read>; close $read }
is($output, "PXDE\n$dir\n", 'app desktop and working directory');
is($ENV{XDG_CURRENT_DESKTOP}, 'XFCE', 'parent desktop unchanged');
unlink $marker;
$s = PXDE::Session->new(config => PXDE::Session::Config->new(window_manager => ['/bin/true']));
is($s->run, 0, 'autostart off by default');
ok(!-e $marker, 'disabled autostart did not launch app');
done_testing;
