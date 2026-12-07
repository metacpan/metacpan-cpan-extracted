use v5.36;
use Test::More;
BEGIN {
    plan skip_all=>'Service refuses root' if !$< || !$>;
    eval { require PXDE::Service::Server; require PXDE::XCB; require PXDE::X11::Client; require Linux::Event::Loop; 1 }
        or do { die $@ if $ENV{PXDE_PANEL_REQUIRE_SERVICE}; plan skip_all=>'Install the PXDE service stack' };
}
use File::Temp qw(tempdir);
use Time::HiRes qw(time);
use PXDE::Panel::Remote;
use PXDE::Panel::View;
use lib 't/lib';
use PanelTestServer;
my $xvfb=PanelTestServer->start;
my $x=PXDE::XCB->new(display=>$xvfb->display);
my $root=$x->screen->{root};
my $win=$x->create_window($root,100,50);
sub property ($w,$name,$type,@v) {
    $x->change_property($w,$x->intern_atom($name),$x->intern_atom($type),32,pack('L*',@v));
}
property($root,'_NET_CLIENT_LIST','WINDOW',$win);
property($root,'_NET_NUMBER_OF_DESKTOPS','CARDINAL',2);
property($root,'_NET_CURRENT_DESKTOP','CARDINAL',0);
property($win,'_NET_WM_DESKTOP','CARDINAL',0);
property($win,'_NET_WM_ICON','CARDINAL',1,1,0xffaabbcc);
$x->select_input($root,1<<20);
my $dir=tempdir(CLEANUP=>1);
chmod 0700,$dir or die $!;
my $loop=Linux::Event::Loop->new;
my $server=PXDE::Service::Server->new(loop=>$loop,runtime_dir=>$dir,catalog=>0,x11=>1,display=>$xvfb->display);
my ($state,@results,@errors);
my $panel=PXDE::Panel::Remote->new(loop=>$loop,runtime_dir=>$dir,
    on_change=>sub ($c,$s) {$state=$s},
    on_result=>sub ($c,$r) {push @results,$r},
    on_error=>sub ($c,$e) {push @errors,$e});
sub until_it ($test) {
    my $end=time+8;
    until ($test->()) { die "test deadline\n" if time >= $end; $loop->run_once(10) }
}
until_it(sub {$panel->state eq 'ready'});
is_deeply [map {$_->{xid}} PXDE::Panel::View->tasks($state)],[$win],'service snapshot feeds panel';
ok $state->{windows}[0]{icon}{rgba_base64},'icon from service';
my $id=$panel->switch_workspace(1);
until_it(sub {@results});
is $results[-1]{id},$id,'correlated control';
is $results[-1]{status},'sent','control sent';
is $x->poll_event->{message_type},$x->intern_atom('_NET_CURRENT_DESKTOP'),'X11 message';
property($root,'_NET_CURRENT_DESKTOP','CARDINAL',1);
until_it(sub {$state->{current_workspace}==1});
is_deeply [PXDE::Panel::View->tasks($state)],[],'workspace change reflected';
my $pid=$server->desktop_pid;
$panel->close;
ok $panel->is_reaped,'panel owns no worker';
ok kill(0,$pid),'service worker remains running';
is_deeply \@errors,[],'no errors';
my $other=PXDE::Panel::Remote->new(loop=>$loop,runtime_dir=>$dir,
    on_error=>sub ($c,$e) {push @errors,$e});
until_it(sub {$other->state eq 'ready'});
$server->close;
until_it(sub {$other->state eq 'failed' && $server->desktop_reaped});
ok @errors,'service loss reported';
$other->close;
$x->close;
done_testing;
