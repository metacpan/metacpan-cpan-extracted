use v5.36;
use Test::More;
BEGIN {
    if (!$< || !$>) { plan skip_all=>'service refuses root' }
    eval { require PXDE::X11::Client; PXDE::X11::Client->VERSION('0.004'); require PXDE::XCB; 1 }
        or do { die $@ if $ENV{PXDE_X11_REQUIRE_XVFB}; plan skip_all=>'Install PXDE::X11 0.004 for X11 tests' };
}
use File::Temp qw(tempdir);
use Time::HiRes qw(time);
use POSIX qw(SIGSTOP);
use Linux::Event::Loop;
use PXDE::XCB qw(WINDOW CARDINAL);
use PXDE::Service::Server;
use PXDE::Service::Client;
use lib 't';
use PXDETestServer;
my $x=PXDETestServer->start;
my $wm=PXDE::XCB->new(display=>$x->display);
my $root=$wm->screen->{root};
my $window=$wm->create_window($root,100,50);
my %atom=map {$_=>$wm->intern_atom($_)} qw(_NET_CLIENT_LIST _NET_NUMBER_OF_DESKTOPS
    _NET_WM_NAME UTF8_STRING _NET_ACTIVE_WINDOW _NET_WM_ICON);
$wm->change_property($root,$atom{_NET_CLIENT_LIST},WINDOW,32,pack('L',$window));
$wm->change_property($root,$atom{_NET_NUMBER_OF_DESKTOPS},CARDINAL,32,pack('L',2));
$wm->change_property($window,$atom{_NET_WM_NAME},$atom{UTF8_STRING},8,'Initial');
$wm->change_property($window,$atom{_NET_WM_ICON},CARDINAL,32,pack('L3',1,1,0xffaabbcc));
$wm->select_input($root,1<<20);
my $dir=tempdir(CLEANUP=>1);
chmod 0700,$dir or die $!;
my $loop=Linux::Event::Loop->new;
my $server=PXDE::Service::Server->new(loop=>$loop,runtime_dir=>$dir,catalog=>0,
    x11=>1,display=>$x->display,x11_timeout=>2);
sub until_it ($test) {
    my $end=time+8;
    until ($test->()) { die "test deadline\n" if time >= $end; $loop->run_once(10) }
}
my (@events,@errors);
my $a=PXDE::Service::Client->new(loop=>$loop,runtime_dir=>$dir,
    on_event=>sub ($c,$e) { push @events,$e },on_error=>sub ($c,$e) { push @errors,$e });
my $b=PXDE::Service::Client->new(loop=>$loop,runtime_dir=>$dir);
until_it(sub { $a->state eq 'ready' && $b->state eq 'ready' });
sub rpc ($c,$method,@args) {
    my $r;
    $c->request($method,\@args,sub ($c,$reply) { $r=$reply });
    until_it(sub { $r });
    return $r;
}
is rpc($a,'subscribe','desktop.changed')->{status},'ok','subscribe';
until_it(sub { rpc($a,'desktop.info')->{value}{state} eq 'ready' });
ok $server->desktop_pid != $$,'worker separate';
my $s=rpc($a,'desktop.snapshot')->{value};
is $s->{windows}[0]{title},'Initial','initial title';
ok $s->{windows}[0]{icon}{rgba_base64},'window icon preserved';
is_deeply rpc($b,'desktop.snapshot')->{value},$s,'clients share same snapshot';
is_deeply rpc($a,'desktop.snapshot',1,1)->{value}{windows},[],'past end';
is rpc($a,'desktop.snapshot',0,129)->{code},'invalid_args','invalid page';
my $rev=$s->{revision};
$wm->change_property($window,$atom{_NET_WM_NAME},$atom{UTF8_STRING},8,'Updated');
until_it(sub { grep {$_->{topic} eq 'desktop.changed' && $_->{value}{revision}>$rev} @events });
is rpc($a,'desktop.snapshot')->{value}{windows}[0]{title},'Updated','live title';
my ($ra,$rb);
$a->activate_window($window,123,sub ($c,$r) { $ra=$r });
$b->switch_workspace(99,0,sub ($c,$r) { $rb=$r });
until_it(sub { $ra && $rb });
is $ra->{value}{status},'sent','control sent';
is $rb->{code},'desktop_error','invalid workspace rejected';
my $message=$wm->poll_event;
is $message->{message_type},$atom{_NET_ACTIVE_WINDOW},'control reached X server';
is rpc($a,'desktop.activate_window',-1)->{code},'invalid_args','negative XID rejected';
# The worker is stalled, but the service must still answer ping.
kill SIGSTOP,$server->desktop_pid or die $!;
my $pending;
$a->activate_window($window,0,sub ($c,$r) { $pending=$r });
is rpc($b,'ping')->{status},'ok','ping while worker stopped';
until_it(sub { $pending });
is $pending->{code},'outcome_unknown','timed out control outcome unknown';
until_it(sub { $server->desktop_reaped });
is rpc($a,'desktop.info')->{value}{state},'failed','worker failure published';
is_deeply rpc($a,'desktop.snapshot')->{value}{windows},[],'failed snapshot cleared';
is rpc($b,'ping')->{status},'ok','service survives worker loss';
$a->close;
$b->close;
$server->close;
ok $server->desktop_reaped,'worker reaped';
is_deeply \@errors,[],'no client errors';
# Test normal shutdown independently of the timeout path.
my $again=PXDE::Service::Server->new(loop=>$loop,runtime_dir=>$dir,catalog=>0,
    x11=>1,display=>$x->display);
$again->close;
until_it(sub { $again->desktop_reaped });
ok $again->desktop_reaped,'normal worker shutdown reaped';
$wm->close;
done_testing;
