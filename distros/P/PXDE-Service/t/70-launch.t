use v5.36;
use Test::More;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use Time::HiRes qw(time);
use POSIX qw(WNOHANG);
use Linux::Event::Loop;
use PXDE::Service::Server;
use PXDE::Service::Client;
plan skip_all => 'service refuses root; run as a normal user' if !$< || !$>;
my $dir=tempdir(CLEANUP=>1);
chmod 0700,$dir or die $!;
my $data="$dir/data";
make_path("$data/applications");
sub file ($path,$content) {
    open my $fh,'>',$path or die $!;
    print {$fh} $content;
    close $fh or die $!;
}
my $helper="$dir/child.pl";
file($helper,<<'CHILD');
use v5.36;
my ($path,@args)=@ARGV;
open my $f,'>',$path or die $!;
print {$f} join("\n",@args),"\n";
close $f or die $!;
for (1..500) {
    exit 7 if -e "$path.release";
    select undef,undef,undef,0.01;
}
exit 99;
CHILD
my $out="$dir/output";
sub desktop ($id,$name,$exec,$extra='') {
    file("$data/applications/$id.desktop",
        "[Desktop Entry]\nType=Application\nName=$name\nExec=$exec\n$extra\n");
}
desktop('app','App',"$^X $helper $out %F");
desktop('hidden','Hidden','/bin/true','NoDisplay=true');
desktop('bad','Bad',"$dir/not-found");
desktop('terminal','Terminal','/bin/true','Terminal=true');
my $loop=Linux::Event::Loop->new;
my $server=PXDE::Service::Server->new(loop=>$loop,runtime_dir=>$dir,icons=>0,
    catalog_options=>{data_dirs=>[$data]});
sub until_it ($test) {
    my $end=time+5;
    until ($test->()) { die "test deadline\n" if time >= $end; $loop->run_once(10) }
}
my (@events,@errors);
my $c=PXDE::Service::Client->new(loop=>$loop,runtime_dir=>$dir,
    on_event=>sub ($c,$e) { push @events,$e },on_error=>sub ($c,$e) { push @errors,$e });
my $other=PXDE::Service::Client->new(loop=>$loop,runtime_dir=>$dir);
until_it(sub { $c->state eq 'ready' && $other->state eq 'ready' });
sub rpc ($client,$method,@args) {
    my $reply;
    $client->request($method,\@args,sub ($c,$r) { $reply=$r });
    until_it(sub { $reply });
    return $reply;
}
is rpc($c,'subscribe','applications.exited')->{status},'ok','subscribe';
is rpc($c,'applications.launch','hidden.desktop')->{code},'not_found','hidden rejected';
is rpc($c,'applications.launch','unknown.desktop')->{code},'not_found','unknown rejected';
is rpc($c,'applications.launch','../app.desktop')->{code},'invalid_args','path rejected';
is rpc($c,'applications.launch','app.desktop',{env=>{}})->{code},'invalid_args','client environment rejected';
is rpc($c,'applications.launch','app.desktop',{files=>['relative']})->{code},'invalid_args','relative file rejected';
is rpc($c,'applications.launch','bad.desktop')->{code},'launch_failed','spawn failure';
is rpc($c,'applications.launch','terminal.desktop')->{code},'launch_failed','no terminal configured';
my $arg="$dir/a b; literal";
my $reply;
$other->launch('app.desktop',{files=>[$arg]},sub ($c,$r) { $reply=$r });
until_it(sub { $reply });
is $reply->{status},'ok','started';
my $record=$reply->{value};
is $record->{id},'app.desktop','desktop ID';
ok $record->{pid}>0,'PID';
ok $record->{launch_id}>0,'launch ID';
$other->close;
is_deeply rpc($c,'applications.running')->{value},[$record],
    'child is tracked after requesting client closes';
file("$out.release",'');
until_it(sub { grep {$_->{topic} eq 'applications.exited'} @events });
open my $fh,'<',$out or die $!;
my $text=do { local $/; <$fh> };
close $fh;
is $text,"$arg\n",'literal argument passed without shell';
my ($event)=grep {$_->{topic} eq 'applications.exited'} @events;
is $event->{value}{launch_id},$record->{launch_id},'exit correlated';
is $event->{value}{pid},$record->{pid},'exit PID';
is $event->{value}{exit_code},7,'exit code';
is $event->{value}{signal},undef,'no signal';
is waitpid($record->{pid},WNOHANG),-1,'child reaped';
my $running;
$c->running(sub ($c,$r) { $running=$r });
until_it(sub { $running });
is_deeply $running->{value},[],'no running children';
$c->close;
$server->close;
is_deeply \@errors,[],'no client errors';
done_testing;
