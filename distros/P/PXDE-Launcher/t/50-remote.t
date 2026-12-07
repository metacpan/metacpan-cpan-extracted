use v5.36;
use Test::More;
BEGIN {
    plan skip_all=>'Service refuses root' if !$< || !$>;
    eval { require PXDE::Service::Server; require PXDE::Service::Client; 1 }
        or do { die $@ if $ENV{PXDE_REQUIRE_SERVICE}; plan skip_all=>'Install PXDE::Service for integration tests' };
}
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use Time::HiRes qw(time);
use Linux::Event::Loop;
use PXDE::Launcher::Remote;
my $dir=tempdir(CLEANUP=>1);
chmod 0700,$dir or die $!;
my $data="$dir/data";
my $root="$dir/icons";
make_path("$data/applications","$root/Test/32/apps");
sub file ($p,$body) {
    open my $fh,'>',$p or die $!; print {$fh} $body; close $fh or die $!;
}
file("$root/Test/index.theme","[Icon Theme]\nName=Test\nComment=Test\nDirectories=32/apps\n[32/apps]\nSize=32\nType=Fixed\n");
file("$root/Test/32/apps/editor.svg",'<svg/>');
sub app ($id,$name) {
    file("$data/applications/$id.desktop","[Desktop Entry]\nType=Application\nName=$name\nExec=/bin/true\nIcon=editor\nCategories=Utility;\nKeywords=write;\n");
}
app('a','Editor');
my $loop=Linux::Event::Loop->new;
my $server=PXDE::Service::Server->new(loop=>$loop,runtime_dir=>$dir,
    catalog_options=>{data_dirs=>[$data]},icon_options=>{theme=>'Test',paths=>[$root]});
my $r=PXDE::Launcher::Remote->new(loop=>$loop,runtime_dir=>$dir)->wait_ready;
is $r->state,'ready','initial load';
is $r->theme,'Test','theme from service';
my @entries=$r->applications(query=>'WRITE',category=>'Utility');
is_deeply [map {$_->id} @entries],['a.desktop'],'local filters';
is_deeply $r->icon_paths(\@entries),["$root/Test/32/apps/editor.svg"],'remote icon path';
is_deeply [map {$_->{id}} $r->categories],['Utility'],'categories';
sub until_it ($test) {
    my $end=time+5;
    until ($test->()) { die "test deadline\n" if time >= $end; $loop->run_once(10) }
}
my $change=0;
$r->watch(sub {++$change});
app('b','Another');
until_it(sub { $change && scalar($r->applications)==2 });
is_deeply [map {$_->id} $r->applications],[qw(b.desktop a.desktop)],'live catalog';
my $reply;
$r->launch_async('a.desktop',sub ($v) { $reply=$v });
until_it(sub {$reply});
is $reply->{status},'ok','launch through service';
$server->close;
until_it(sub {$r->state eq 'failed'});
ok !eval {$r->launch_async('a.desktop',sub {});1},'no launch after disconnect';
$r->close;
done_testing;
