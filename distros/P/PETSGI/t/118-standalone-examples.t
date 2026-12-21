use strict;
use warnings;
use Test::More;
use Config;
use Cwd qw(abs_path getcwd);
use File::Temp qw(tempdir tempfile);
use JSON::PP qw(decode_json);
use IPC::Open3;
use Symbol qw(gensym);
use PETSGI::BASIC::Program;
sub slurp {
    open my $f,'<:raw',$_[0] or die $!; local $/; return <$f>;
}
my $entries=decode_json(slurp('web/standalone-examples.json'));
my %ids;
for my $e (@$entries) {
    ok !$ids{$e->{id}}++, "$e->{id} unique";
    ok -f $e->{source}, "$e->{id} source included";
    ok -f $_, "$e->{id} embedded asset included" for values %{$e->{assets}//{}};
}
ok -f 'tools/pack-examples.pl','curated packer included';
my $build=$ENV{PETSGI_TEST_PACKED_DIR};
SKIP: {
    skip 'Set PETSGI_TEST_PACKED_DIR to exercise every generated single-file CGI',1 unless $build;
    $build=abs_path($build);
    my $temp=tempdir(CLEANUP=>1);
    my $root="$temp/files"; mkdir $root or die $!;
    my $file=PETSGI::BASIC::Program->new(start=>0x0801)->line(10,'PRINT "PRIVATE FIXTURE"')->line(20,'END')->prg;
    open my $f,'>:raw',"$root/HELLO.PRG" or die $!; print {$f} $file; close $f;
    sub req {
        my ($id,$method,$path,$query,$accept,$body,%env)=@_;
        $body//='';
        local %ENV=(
            REQUEST_METHOD=>$method, GATEWAY_INTERFACE=>'CGI/1.1',
            SERVER_PROTOCOL=>'HTTP/1.1',SERVER_NAME=>'example.test',
            HTTP_HOST=>'example.test',SCRIPT_NAME=>"/cgi-bin/$id.cgi",
            PATH_INFO=>$path,REQUEST_URI=>"/cgi-bin/$id.cgi$path".($query?"?$query":''),
            QUERY_STRING=>$query,HTTP_ACCEPT=>$accept,REMOTE_ADDR=>'127.0.0.1',
            CONTENT_LENGTH=>length($body),CONTENT_TYPE=>'application/octet-stream',
            HTTPS=>'on', %env,
        );
        my ($in,$name)=tempfile(DIR=>$temp);
        binmode $in;print {$in} $body;seek $in,0,0 or die $!;
        my $out=gensym;
        my $pid=open3('<&'.fileno($in),$out,'>&STDERR',$^X,'-MConfig','-e',
            'BEGIN { @INC=($Config::Config{privlib},$Config::Config{archlib}); } my $file=shift; do $file; die $@ if $@; die $! if $! && !defined $INC{"PETSGI.pm"};',
            "$build/$id.cgi");
        binmode $out;my $raw=do {local $/; <$out>};close $out;waitpid $pid,0;
        die "$id process failed: $?" if $?;
        my ($h,$b)=split /\r\n\r\n/,$raw,2;
        my ($status)=($h//'')=~/^Status: (\d+)/m;
        return ($status // (($h//'') =~ /^Content-Type:/mi ? 200 : 0),$h,$b//'');
    }
    sub valid {
        my ($b,$start,$label)=@_;
        my $ok=length($b)>=8 && unpack('v',$b)==$start;
        my ($i,$prev)=(2,-1);
        while ($ok && $i+2<=length($b)) {
            my $next=unpack('v',substr($b,$i,2));
            if (!$next) {$ok=$prev>=0 && $i+2==length($b);last}
            my $n=$next-$start+2;
            if ($n<$i+6 || $n+2>length($b) || substr($b,$n-1,1) ne "\0") {$ok=0;last}
            my $line=unpack('v',substr($b,$i+2,2));
            if ($line<=$prev) {$ok=0;last}
            ($i,$prev)=($n,$line);
        }
        ok $ok,$label;
    }
    my $cwd=getcwd();chdir $temp or die $!;
    for my $e (@$entries) {
        my $id=$e->{id};
        subtest $id=>sub {
            ok -f "$build/$id.cgi",'single CGI exists';
            my ($st,$h,$b)=req($id,'GET','','','text/html');
            is $st,200,'browser page';
            like $b,qr{petsgi\.org/downloads/standalone/\Q$id\E\.cgi},'published direct source link';
            unlike $b,qr/LOAD"ML:X16/,'no demo shortcode on private deploy';
            ($st,$h,$b)=req($id,'GET','','download=cgi','text/html');
            is $st,302,'explicit CGI download redirects';
            like $h,qr{Location: http://petsgi\.org/downloads/standalone/\Q$id\E\.cgi}i,'fixed published target';
            unlike $b,qr/FATPACK|SPDX|PETSGI_ROOT/,'no installed script exposed';
            if ($e->{configure_directory}) {
                my $pet=$id eq 'petdisk-files';
                my $q=$pet?'file=HELLO.PRG':'';
                my $path=$pet?'':'/HELLO.PRG';
                ($st)=req($id,'GET',$path,$q,'*/*');
                is $st,503,'missing root fails closed';
                ($st,$h,$b)=req($id,'GET',$path,$q,'*/*','',PETSGI_ROOT=>$root);
                is $st,200,'configured private file root';
                is $b,$file,'exact PRG served';
                ($st)=req($id,'PUT',$path,$pet?'f=HELLO.PRG&n=1':'','*/*','bad',PETSGI_ROOT=>$root);
                is $st,405,'read-only default rejects write';
                is slurp("$root/HELLO.PRG"),$file,'file preserved';
                ($st,$h,$b)=req($id,'GET',$pet?'':'/',$pet?'d=1&p=0':'','*/*','',PETSGI_ROOT=>$root);
                is $st,200,'file directory';
                like $b,qr/HELLO\.PRG/,'directory lists file';
            } elsif ($id eq 'pet-pilot') {
                for my $name (qw(START HELLO INPUT JINGLE E_BRETT)) {
                    ($st,$h,$b)=req($id,'GET','','file='.$name.'.PRG','*/*');
                    is $st,200,"$name loads";
                    valid($b,0x0401,"$name linked PET BASIC");
                    my ($stat,undef,$len)=req($id,'GET','','file='.$name.'.PRG&l=1','*/*');
                    is $stat,200,'stat';
                    is 0+$len,length($b),'stat matches';
                    my ($range,undef,$bytes)=req($id,'GET','','file='.$name.'.PRG&s=0&e=64','*/*');
                    is $range,200,'range';
                    is $bytes,substr($b,0,64),'range matches';
                }
            } elsif ($e->{platform} eq 'x16/serialcard') {
                my @q=$id eq 'x16-serial-music'?qw(page=menu page=jingle page=carol-song):
                    $id eq 'x16-serial-hello-world'?qw(page=menu page=rerum-novarum page=magnifica-humanitas):
                    $id eq 'x16-serial-readings'?qw(page=menu page=r-0-0-0-r page=r-1-0-0-r):qw(page=menu page=slide-10 page=toc-0);
                for my $query (@q) {
                    ($st,$h,$b)=req($id,'GET','',$query,'*/*','',HTTP_X_PETSGI_LOADER=>4);
                    is $st,200,"$query with embedded content";
                    valid($b,0x0801,'X16 BASIC');
                }
            } else {
                ($st,$h,$b)=req($id,'GET','','download=1','text/html');
                is $st,200,'native PRG';
                my $addr=$id=~/^vic20-/?0x1001:$id=~/^c128-/?0x1c01:0x0801;
                valid($b,$addr,'linked target BASIC');
                like $h,qr/Content-Length: @{[length($b)]}\b/i,'exact length';
                if ($id =~ /-diagnostics$/) {
                    ($st,$h,$b)=req($id,'GET','/PROBE.SEQ','','*/*');
                    is $st,200,'marker read';is $b,"PETSGI-OK\r",'exact marker';
                    for my $verb (qw(POST PUT)) {
                        ($st)=req($id,$verb,'/PROBE.SEQ','','*/*','PETSGI-OK');
                        is $st,200,"$verb marker";
                    }
                    ($st)=req($id,'POST','/PROBE.SEQ','','*/*','BAD');
                    is $st,400,'invalid marker rejected';
                }
            }
            done_testing;
        };
    }
    chdir $cwd or die $!;
}
done_testing;
