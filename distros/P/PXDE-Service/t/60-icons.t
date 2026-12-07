use v5.36;
use Test::More;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use Time::HiRes qw(time);
use Linux::Event::Loop;
use PXDE::Service::Server;
use PXDE::Service::Client;
plan skip_all => 'service refuses root; run as a normal user' if !$< || !$>;
my $dir=tempdir(CLEANUP=>1);
chmod 0700,$dir or die $!;
my $data="$dir/data";
my $root="$dir/themes";
my $icons="$root/Test/32/apps";
make_path("$data/applications",$icons);
sub write_file ($file,$text) {
    open my $fh,'>',$file or die $!;
    print {$fh} $text;
    close $fh or die $!;
}
write_file("$root/Test/index.theme",
    "[Icon Theme]\nName=Test\nComment=Test\nDirectories=32/apps\n[32/apps]\nSize=32\nType=Fixed\n");
write_file("$data/applications/a.desktop",
    "[Desktop Entry]\nType=Application\nName=A\nExec=/bin/true\nIcon=app\n");
write_file("$data/applications/b.desktop",
    "[Desktop Entry]\nType=Application\nName=B\nExec=/bin/true\nIcon=missing\n");
write_file("$icons/app.svg",'<svg/>');
my $loop=Linux::Event::Loop->new;
my $server=PXDE::Service::Server->new(loop=>$loop,runtime_dir=>$dir,
    catalog_options=>{data_dirs=>[$data]},icon_options=>{theme=>'Test',paths=>[$root]});
sub until_it ($test) {
    my $end=time+5;
    until ($test->()) { die "test deadline\n" if time >= $end; $loop->run_once(10) }
}
my (@events,@errors);
my $c=PXDE::Service::Client->new(loop=>$loop,runtime_dir=>$dir,
    on_event=>sub ($c,$e) { push @events,$e },on_error=>sub ($c,$e) { push @errors,$e });
until_it(sub { $c->state eq 'ready' });
sub rpc ($method,@args) {
    my $reply;
    $c->request($method,\@args,sub ($c,$r) { $reply=$r });
    until_it(sub { $reply });
    return $reply;
}
my $info=rpc('icons.info')->{value};
is $info->{cached},2,'application icon hits and misses warmed';
is $info->{theme},'Test','theme';
is $info->{size},32,'size';
ok $info->{live},'monitor live';
is rpc('subscribe','icons.changed')->{status},'ok','subscribe';
my $v=rpc('icons.lookup',['app','missing','app'])->{value};
is $v->{paths}{app},"$icons/app.svg",'warm path';
ok exists($v->{paths}{missing}) && !defined($v->{paths}{missing}),'cached miss';
my $abs="$dir/direct.png";
is rpc('icons.lookup',[$abs])->{value}{paths}{$abs},undef,'absolute missing';
write_file($abs,'test');
is rpc('icons.lookup',[$abs])->{value}{paths}{$abs},$abs,'absolute checked again';
for my $args ([],[{}],[[undef]],[[[]]],[[('a')x257]],[[("x"x1025)]]) {
    is rpc('icons.lookup',@$args)->{code},'invalid_args','bad icon request';
}
my $rev=$v->{revision};
write_file("$icons/missing.png",'test');
until_it(sub { grep { $_->{topic} eq 'icons.changed' && $_->{value}{revision}>$rev } @events });
$v=rpc('icons.lookup',['missing'])->{value};
is $v->{paths}{missing},"$icons/missing.png",'negative cache invalidated';
$rev=$v->{revision};
unlink "$icons/app.svg" or die $!;
until_it(sub { grep { $_->{topic} eq 'icons.changed' && $_->{value}{revision}>$rev } @events });
is rpc('icons.lookup',['app'])->{value}{paths}{app},undef,'positive cache invalidated';
write_file("$icons/new.png",'test');
$rev=rpc('icons.info')->{value}{revision};
write_file("$data/applications/c.desktop",
    "[Desktop Entry]\nType=Application\nName=C\nExec=/bin/true\nIcon=new\n");
until_it(sub {
    my $list=rpc('applications.list')->{value};
    return $list->{total}==3 && rpc('icons.info')->{value}{cached}>=3;
});
my $specific;
$c->icons(['new'],sub ($c,$reply) { $specific=$reply });
until_it(sub { $specific });
is $specific->{value}{paths}{new},"$icons/new.png",'new application icon';
ok $specific->{value}{revision}>$rev,'revision updated';
$c->close;
$server->close;
is_deeply \@errors,[],'no client errors';
done_testing;
