package PETSGI::App::IECForms;
use strict;
use warnings;
use CGI::Tiny ();
use PETSGI::BrowserInfo qw(browser_info);
use PETSGI::HTTPRange qw(byte_range);
use PETSGI::Materializer::File;
use PETSGI::App::Guestbook;
use PETSGI::App::Santa;
use PETSGI::Target::IECForms;

sub run_cgi {
    my ($class,$target,$kind)=@_;
    die 'invalid target/application' unless $target =~ /\A(?:c64|c128)\z/ && $kind =~ /\A(?:santa|guestbook)\z/;
    my $title=$kind eq 'santa'?"Santa's Good List":'Christmas Guestbook';
    return if browser_info(title=>$title,description=>'Shared native BASIC application. Read, navigate and submit forms over IEC.',
        platform=>'meatloaf',target_id=>$target,machine=>$target eq 'c64'?'Commodore 64 / GO64':'Commodore 128',
        device=>8,view=>$kind,native_forms=>1,shortcode=>uc($target.$kind));
    my $db=$ENV{$kind eq 'santa'?'PETSGI_SANTA_DB':'PETSGI_GUESTBOOK_DB'};
    my $url=$ENV{PETSGI_MEATLOAF_URL};
    my $root=$ENV{PETSGI_IEC_CACHE};
    CGI::Tiny::cgi {
        my $c=$_;
        my $method=$c->method;
        my ($status,$body)=(200,'');
        my %headers=('Cache-Control'=>'no-store');
        my $path=$ENV{PATH_INFO}//'';
        my $query=$ENV{QUERY_STRING}//'';
        if (!defined($db)||$db !~ m{\A/}||!-f $db||!defined($url)||
            $url !~ m{\Ahttps?://[a-z0-9.:-]+/[a-z0-9_./-]+\z}||length($url)>=100||
            !defined($root)||$root !~ m{\A/}||!-d $root) {
            $status=503;
        } elsif ($method !~ /\A(?:GET|HEAD|POST|PUT)\z/) {
            $status=405;
        } elsif (length($query) && $query ne 'download=1') {
            $status=400;
        } else {
            my $app=$kind eq 'santa'?PETSGI::App::Santa->new(db=>$db):
                PETSGI::App::Guestbook->new(db=>$db,platform=>$target,interface=>'meatloaf');
            if ($method eq 'POST' || $method eq 'PUT') {
                if (uc($path) ne '/WRITE.SEQ' || length($query)) {$status=405}
                else {
                    my $len=$c->content_length//0;
                    if ($len !~ /\A[0-9]{1,4}\z/ || $len>160 || $len<1) {$status=400}
                    else {
                        $c->set_request_body_limit(160);
                        my $raw=$c->body;
                        $status=length($raw)==$len?$class->write_form($app,$kind,$raw):400;
                    }
                }
            } elsif (uc($path) eq '/WRITE.SEQ') {$status=405}
            else {
                my ($page,$receipt,$cached,$incoming);
                if ($path eq '' || $path eq '/') {$page='menu'}
                elsif ($target eq 'c128' && uc($path) eq '/CACHE.PRG') {$page='menu';$cached=1}
                elsif ($target eq 'c128' && $path =~ m{\A/C_([a-z0-9_]{1,31})_([a-f0-9]{12})\.PRG\z}i) {$page=lc $1;$incoming=lc $2;$cached=1}
                elsif ($path =~ m{\A/P_([a-z0-9_]{1,31})_[a-f0-9]{12}\.PRG\z}i) {$page=lc $1}
                elsif ($path =~ m{\A/R_([a-f0-9]{12})\.PRG\z}i) {$receipt=lc $1}
                else {$status=404}
                if ($status==200) {
                    my $cache=PETSGI::Materializer::File->new(root=>$root,ttl=>120,max_entries=>1024);
                    # A missing receipt must not mask a later committed write
                    # for 120 seconds. Scope snapshots to the canonical URL
                    # as well, so old and short follow-up paths never mix.
                    my $saved_id=$receipt ? ($kind eq 'santa' ?
                        $app->receipt_child($receipt) : $app->receipt_entry($receipt)) : undef;
                    $body=$cache->get_or_create(
                        key=>join("\0",'iec-post-v1',$target,$kind,$url,$ENV{REMOTE_ADDR}//'',lc($path),$saved_id//''),
                        refresh=>($method eq 'GET' && !length($ENV{HTTP_RANGE}//'')),create=>sub {
                            my $desc;
                            if ($receipt) {
                                # Receipts are read-only. A failed or stale write never becomes a success.
                                $desc=$saved_id?$app->detail($saved_id,1,'SAVED SUCCESSFULLY.'):
                                    $app->error('NO SAVE RECEIPT. REOPEN FORM AND TRY AGAIN.','list_1');
                             } else {$desc=$target eq 'c128' ? $class->snapshot($app,$page,$cached,$kind) : $app->get($page)}
                            if ($cached && $desc->{kind} =~ /\A(?:ledger|list|letter|detail)\z/) {
                                require PETSGI::Target::C128Cache;
                                return PETSGI::Target::C128Cache->render($desc,target=>$target,url=>$url,app=>$kind,
                                    generation=>$desc->{generation},incoming=>$incoming,selector=>$page,
                                    tag=>substr(PETSGI::App::Guestbook::nonce(),0,12));
                            }
                            return PETSGI::Target::IECForms->render($desc,target=>$target,url=>$url,
                                tag=>substr(PETSGI::App::Guestbook::nonce(),0,12));
                        });
                    ($status,$body)=byte_range($method,$ENV{HTTP_RANGE},$ENV{HTTP_IF_RANGE},$body,\%headers);
                    $headers{'Content-Disposition'}='attachment; filename="SCREEN.PRG"';
                }
            }
        }
        $c->set_response_status($status);
        $c->set_response_type('application/octet-stream');
        $c->add_response_header($_=>$headers{$_}) for sort keys %headers;
        $c->render(data=>$body);
    };
}
# Read both pages in the same SQLite snapshot. Keep model selectors,
# nonces and revision checks unchanged. Optional generation binds REU pages.
sub snapshot {
    my ($class,$app,$page,$cached,$kind)=@_;
    my $db=$app->{db};
    $db->begin_work;
    my $d;
    my $ok=eval {
        $d=$app->get($page);
        if (($d->{kind} eq 'list' || $d->{kind} eq 'ledger') && $d->{page}<$d->{pages}) {
            my $next=$app->listing($d->{page}+1);
            $d->{records}=[@{$d->{records}},@{$next->{records}}];
        }
        if ($cached) {
            require Digest::SHA;require JSON::PP;
            my $sql=$kind eq 'santa'?'SELECT id,name,toy1,toy2,checks,rev FROM child ORDER BY name,id':
                'SELECT id,alias,message1,message2,created,platform,interface FROM entry ORDER BY id DESC';
            my $rows=$db->selectall_arrayref($sql);
            $d->{generation}=substr(Digest::SHA::sha256_hex(JSON::PP->new->utf8->encode($rows)),0,16);
        }
        $db->commit;1;
    };
    unless ($ok) {my $e=$@;eval {$db->rollback};die $e}
    return $d;
}
sub write_form {
    my ($class,$app,$kind,$raw)=@_;
    return 400 if length($raw)>160;
    $raw =~ tr/\xC1-\xDA/A-Z/;
    $raw =~ s/\r\n?\z//;
    return 400 if $raw =~ /[^\x20-\x7e]/;
    # Meatloaf may translate PETSCII letters to lowercase HTTP bytes.
    my ($action,@value)=split /,/,uc($raw),-1;
    my @keys;
    if ($kind eq 'guestbook' && $action eq 'SIGN') {@keys=qw(p nonce alias message1 message2)}
    elsif ($kind eq 'santa' && $action eq 'SAVE') {@keys=qw(id rev p nonce name toy1 toy2)}
    elsif ($kind eq 'santa' && $action eq 'CHECK') {@keys=qw(id rev p nonce)}
    else {return 400}
    return 400 unless @keys==@value;
    my %f;@f{@keys}=@value;$f{nonce}=lc $f{nonce};
    my $d=$app->mutate(lc($action),\%f);
    return $d->{kind} eq ($kind eq 'santa'?'letter':'detail')?200:409;
}
1;
