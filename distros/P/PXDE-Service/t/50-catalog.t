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
make_path("$data/applications");
sub desktop ($id,$text) {
    open my $fh,'>:encoding(UTF-8)',"$data/applications/$id.desktop" or die $!;
    print {$fh} "[Desktop Entry]\nType=Application\nExec=/bin/true\n$text\n";
    close $fh or die $!;
}
desktop('zeta',"Name=Zeta Editor\nKeywords=write;notes;\nCategories=Utility;\nIcon=editor");
desktop('alpha',"Name=Alpha Player\nCategories=Audio;\nIcon=player");
desktop('hidden',"Name=Hidden\nNoDisplay=true");
desktop('other',"Name=Other App");
my $loop=Linux::Event::Loop->new;
my $server=PXDE::Service::Server->new(loop=>$loop,runtime_dir=>$dir,
    icons=>0,catalog_options=>{data_dirs=>[$data],desktop=>'XFCE'});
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
is rpc('subscribe','applications.changed')->{status},'ok','subscribed';
my $r=rpc('applications.list')->{value};
is $r->{total},3,'hidden app omitted';
is_deeply [map {$_->{id}} @{$r->{applications}}],
    [qw(alpha.desktop other.desktop zeta.desktop)],'sorted';
is $r->{revision},1,'initial revision';
ok $r->{live},'live';
is_deeply $r->{applications}[0]{groups},['AudioVideo'],'audio group';
my $cats=rpc('applications.categories')->{value};
is_deeply [map {$_->{id}} @{$cats->{categories}}],[qw(AudioVideo Utility Other)],'used categories';
my $search=rpc('applications.list','WRITE editor','Utility')->{value};
is $search->{total},1,'case insensitive multiword search';
is $search->{applications}[0]{icon},'editor','icon name';
is rpc('applications.list','','',1,1)->{value}{applications}[0]{id},'other.desktop','page';
is rpc('applications.list','','',99,1)->{value}{total},3,'past end total';
is_deeply rpc('applications.list','','',99,1)->{value}{applications},[],'past end empty';
for my $args (['','Bogus'],[[]],['','',-1],['','',0,257],['','',0,0],['','',0,1,2]) {
    is rpc('applications.list',@$args)->{code},'invalid_args','invalid arguments';
}
desktop('new',"Name=New Game\nCategories=Game;");
until_it(sub { grep { grep {$_ eq 'new.desktop'} @{$_->{value}{added}//[]} } @events });
my $fresh=rpc('applications.list')->{value};
is $fresh->{total},4,'new app visible';
ok $fresh->{revision}>$r->{revision},'revision advanced';
my $rev=$fresh->{revision};
desktop('zeta',"Name=Zeta Renamed\nCategories=Utility;");
until_it(sub { grep { grep {$_ eq 'zeta.desktop'} @{$_->{value}{updated}//[]} } @events });
is rpc('applications.list','renamed')->{value}{total},1,'updated search';
unlink "$data/applications/alpha.desktop" or die $!;
until_it(sub { grep { grep {$_ eq 'alpha.desktop'} @{$_->{value}{removed}//[]} } @events });
is rpc('applications.list')->{value}{total},3,'removed app gone';
ok rpc('applications.categories')->{value}{revision}>$rev,'later revision';
my $specific;
$c->applications('renamed','',0,1,sub ($c,$r) { $specific=$r });
until_it(sub { $specific });
is $specific->{value}{total},1,'client wrapper';
$c->close;
$server->close;
is_deeply \@errors,[],'no client errors';
done_testing;
