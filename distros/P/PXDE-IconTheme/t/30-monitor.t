use v5.36;
use Test::More;
BEGIN {
    eval { require Linux::Event; Linux::Event->VERSION('0.120'); require Linux::Event::Loop; require Linux::Event::Kernel::Timer; 1 }
        or do { die $@ if $ENV{PXDE_REQUIRE_ASYNC}; plan skip_all => 'Install Linux::Event 0.120 for inotify tests' };
}
use File::Temp qw(tempdir);
use Scalar::Util qw(weaken);
use lib 't/lib';
use Fixture;
use PXDE::IconTheme;
my $tmp = tempdir(CLEANUP => 1);
my ($u,$s) = ("$tmp/u","$tmp/s");
index_file($s, 'Theme', [['32/apps', "Size=32\nType=Fixed"]]);
my $sys = icon($s, 'Theme', '32/apps', 'app');
my $theme = PXDE::IconTheme->new(theme => 'Theme', paths => [$u,$s]);
my $loop = Linux::Event::Loop->new;
my $events = 0;
my $watch = $theme->watch(loop => $loop, coalesce => 0.01, on_change => sub ($t) { ++$events });
sub drain () {
    my $timer = Linux::Event::Kernel::Timer->new(loop => $loop, after => 0.15, on_timer => sub { $loop->stop });
    $loop->run;
}
is($theme->lookup('app', size => 32), $sys, 'system icon');
ok(!defined($theme->lookup('new', size => 32)), 'cached miss');
my $usr = icon($u, 'Theme', '32/apps', 'app');
drain();
ok($events, 'initially missing root triggers invalidation');
is($theme->lookup('app', size => 32), $usr, 'user override after event');
my $new = icon($u, 'Theme', '32/apps', 'new');
drain();
is($theme->lookup('new', size => 32), $new, 'new nested icon clears negative cache');
unlink $usr or die $!;
drain();
is($theme->lookup('app', size => 32), $sys, 'deletion reveals lower priority icon');
rename "$u/Theme", "$u/old" or die $!;
$usr = icon($u, 'Theme', '32/apps', 'app');
drain();
is($theme->lookup('app', size => 32), $usr, 'replacement follows new directory inode');
unlink $usr or die $!;
drain();
is($theme->lookup('app', size => 32), $sys, 'replacement directory still watched');
$watch->_schedule;
drain();
ok($watch->active, 'overflow recovery path');
$theme->unwatch;
ok(!$watch->active, 'unwatch cancels monitor');
my $old = $events;
icon($u, 'Theme', '32/apps', 'app');
drain();
is($events, $old, 'no notices after cancellation');
my $again = $theme->watch(loop => $loop);
is($theme->lookup('app', size => 32), $usr, 'watch startup clears stale cache');
my $weak = $theme; weaken($weak); undef $theme;
ok(!defined($weak), 'watch does not retain theme');
ok(!$again->active, 'theme destruction cancels watcher');
done_testing;
