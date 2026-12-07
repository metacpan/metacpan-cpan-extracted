use v5.36;
use Test::More;
use File::Temp qw(tempdir);
use IO::Socket::UNIX;
use Socket qw(SOCK_STREAM);
use Fcntl qw(F_GETFL F_SETFL O_NONBLOCK);
use Errno qw(EAGAIN EWOULDBLOCK EINTR);
use Time::HiRes qw(time);
use Linux::Event::Loop;
use PXDE::Service::Server;
use PXDE::Service::Protocol qw(encode_message decode_message MAX_FRAME);
plan skip_all => 'service refuses root; run as a normal user' if !$< || !$>;
my $dir = tempdir(CLEANUP=>1);
chmod 0700,$dir or die $!;
my $loop = Linux::Event::Loop->new;
my $server = PXDE::Service::Server->new(loop=>$loop,runtime_dir=>$dir,catalog=>0);
my $path = $server->path;
ok -S $path, 'socket exists';
is((stat($path))[2]&0777,0600,'socket mode');
ok !eval { PXDE::Service::Server->new(loop=>$loop,runtime_dir=>$dir,catalog=>0); 1 }, 'duplicate server rejected';

sub pump_until ($test) {
    my $until = time + 3;
    until ($test->()) {
        die "test deadline\n" if time >= $until;
        $loop->run_once(10);
    }
}
sub client () {
    my $s = IO::Socket::UNIX->new(Type=>SOCK_STREAM,Peer=>$path) or die $!;
    fcntl($s,F_SETFL,fcntl($s,F_GETFL,0)|O_NONBLOCK) or die $!;
    return $s;
}
sub frame ($id,$method='ping',$args=[]) {
    my $b = encode_message({v=>1,type=>'request',id=>$id,method=>$method,args=>$args});
    return pack('N',length($b)).$b;
}
sub write_bytes ($s,$b) {
    my $n = syswrite($s,$b);
    die "test write failed: $!" unless defined($n) && $n == length($b);
}
sub read_bytes ($s,$len) {
    my $buf = '';
    pump_until(sub {
        return 1 if length($buf) == $len;
        my $n = sysread($s,my $b,$len-length($buf));
        if (!defined $n) { die "read: $!" unless $! == EAGAIN || $! == EWOULDBLOCK || $! == EINTR; return 0 }
        die "unexpected EOF" unless $n;
        $buf .= $b;
        return length($buf) == $len;
    });
    return $buf;
}
sub reply ($s) {
    my $len = unpack('N',read_bytes($s,4));
    die "bad reply size" unless $len && $len <= MAX_FRAME;
    return decode_message(read_bytes($s,$len));
}
my $a = client();
my $b = client();
pump_until(sub { $server->client_count == 2 });
is $server->client_count,2,'two clients';
my $f = frame(1);
write_bytes($a,substr($f,0,2));
$loop->run_once(10);
write_bytes($b,frame(7).frame(8,'missing'));
is reply($b)->{id},7,'second client not blocked by partial prefix';
is reply($b)->{code},'unknown_method','coalesced second request';
write_bytes($a,substr($f,2,5));
$loop->run_once(10);
write_bytes($a,substr($f,7));
my $r = reply($a);
is $r->{id},1,'fragmented request ID';
ok $r->{value}{pong},'ping';
write_bytes($a,frame(2,'ping',[1]));
is reply($a)->{code},'invalid_args','invalid args reply';
for my $bad (pack('N',MAX_FRAME+1), pack('N',1).'{', pack('N',2).'{}') {
    my $c = client();
    pump_until(sub { $server->client_count == 3 });
    write_bytes($c,$bad);
    pump_until(sub { $server->client_count == 2 });
    pass 'bad client disconnected';
    close $c;
}
write_bytes($b,frame(9));
is reply($b)->{id},9,'healthy client survives';
close $a;
pump_until(sub { $server->client_count == 1 });
is $server->client_count,1,'EOF cleanup';
$server->close;
ok !-e $path,'socket removed';
is $server->client_count,0,'clients closed';
close $b;
$server->close;
# A socket whose listener is gone can be recovered on the next start.
my $stale = IO::Socket::UNIX->new(Type=>SOCK_STREAM,Local=>$path,Listen=>1) or die $!;
chmod 0600,$path or die $!;
close $stale;
ok -S $path,'stale socket remains';
my $again = PXDE::Service::Server->new(loop=>$loop,runtime_dir=>$dir,catalog=>0);
ok -S $again->path,'stale socket recovered';
$again->close;
done_testing;
