use v5.36;
use Test::More;
use File::Temp qw(tempdir);
use Time::HiRes qw(time);
use Linux::Event::Loop;
use Linux::Event::IO::Sock::Listener;
use PXDE::Service::Server;
use PXDE::Service::Client;
use PXDE::Service::IPC;
plan skip_all => 'service refuses root; run as a normal user' if !$< || !$>;
my $dir = tempdir(CLEANUP=>1);
chmod 0700,$dir or die $!;
my $loop = Linux::Event::Loop->new;
my $server = PXDE::Service::Server->new(loop=>$loop,runtime_dir=>$dir,catalog=>0);
sub until_it ($test) {
    my $end = time+4;
    until ($test->()) {
        die "test deadline\n" if time >= $end;
        $loop->run_once(10);
    }
}
my (@a,@b,@ae,@be,@errors);
my $closed = 0;
my $a = PXDE::Service::Client->new(loop=>$loop,runtime_dir=>$dir,
    on_result=>sub ($c,$r) { push @a,$r }, on_event=>sub ($c,$e) { push @ae,$e },
    on_error=>sub ($c,$e) { push @errors,$e }, on_close=>sub ($c) { ++$closed });
my $b = PXDE::Service::Client->new(loop=>$loop,runtime_dir=>$dir,
    on_result=>sub ($c,$r) { push @b,$r }, on_event=>sub ($c,$e) { push @be,$e },
    on_error=>sub ($c,$e) { push @errors,$e });
until_it(sub { $a->state eq 'ready' && $b->state eq 'ready' });
is $a->ping,1,'first ID';
is $a->request('missing'),2,'second ID';
is $b->ping,1,'independent client IDs';
until_it(sub { @a == 2 && @b == 1 });
is_deeply [map {$_->{id}} @a],[1,2],'ordered results';
ok $a[0]{value}{pong},'ping result';
is $a[1]{code},'unknown_method','server error';
is $a->pending_count,0,'pending cleared';
my $specific;
$a->ping(sub ($c,$r) { $specific=$r });
until_it(sub { $specific });
is scalar(@a),2,'specific callback overrides default';
is $specific->{status},'ok','specific reply';
ok !eval { $a->request('INVALID'); 1 },'local validation';
is $a->state,'ready','local validation preserves connection';
$a->subscribe('service.status');
$a->subscribe('service.status');
$b->subscribe('service.missing');
until_it(sub { @a == 4 && @b == 2 });
is $b[-1]{code},'unknown_topic','unknown topic';
ok $a[-1]{value}{subscribed},'idempotent subscribe';
is $server->publish('service.status',{ready=>1}),1,'only subscriber';
until_it(sub { @ae == 1 });
is $ae[0]{topic},'service.status','event topic';
is_deeply $ae[0]{value},{ready=>1},'event value';
is scalar(@be),0,'other client does not receive event';
$a->unsubscribe('service.status');
$b->subscribe('service.status');
until_it(sub { @a == 5 && @b == 3 });
is $server->publish('service.status','next'),1,'new subscriber only';
until_it(sub { @be == 1 });
is scalar(@ae),1,'unsubscribe works';
$a->close;
$a->close;
is $closed,1,'close only once';
until_it(sub { $server->client_count == 1 });
is $a->state,'closed','closed state';
$b->ping;
$server->close;
until_it(sub { $b->state eq 'failed' });
is $b[-1]{status},'unknown','unanswered request is unknown';
is $b->pending_count,0,'disconnect clears timers';
is scalar(@errors),1,'single error callback';

# A silent peer lets us test timeouts and the pending request limit
# without sleeping in a server callback or adding a test-only RPC.
my $path = "$dir/pxde-service.sock";
my @accepted;
my $silent = Linux::Event::IO::Sock::Listener->new(loop=>$loop,unix=>$path,
    permissions=>0600, on_accept=>sub ($l,$s) { push @accepted,$s },
    stream=>{class=>'PXDE::Service::IPC',on_message=>sub ($s,$bytes) {}});
my (@timed,@fail);
my $c = PXDE::Service::Client->new(loop=>$loop,runtime_dir=>$dir,timeout=>0.15,
    on_result=>sub ($c,$r) { push @timed,$r },on_error=>sub ($c,$e) { push @fail,$e });
until_it(sub { $c->state eq 'ready' });
$c->ping for 1..64;
is $c->pending_count,64,'pending limit reached';
ok !eval { $c->ping; 1 },'65th request rejected';
until_it(sub { $c->state eq 'failed' });
is scalar(@timed),64,'all requests completed on timeout';
is scalar(grep {$_->{status} eq 'unknown'} @timed),64,'unknown status for each';
like $fail[0],qr/timed out/,'timeout error';
is $c->pending_count,0,'no pending timers';
$_->close for @accepted;
$silent->close;
my @missing;
my $d = PXDE::Service::Client->new(loop=>$loop,runtime_dir=>$dir,
    on_error=>sub ($c,$e) { push @missing,$e });
until_it(sub { $d->state eq 'failed' });
is scalar(@missing),1,'missing service reports one error';
done_testing;
