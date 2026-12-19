package PETSGI::App::Santa;
use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
use PETSGI::Form qw(form field submit cancel);
use PETSGI::Widget qw(progress);
use constant PER_PAGE => 12;
use constant MAX_CHILDREN => 250;
sub new {
    my ($class,%o)=@_;
    require DBI;
    my %flags;
    if ($o{read_only}) {
        require DBD::SQLite::Constants;
        $flags{sqlite_open_flags}=DBD::SQLite::Constants::SQLITE_OPEN_READONLY();
    }
    my $db=DBI->connect('dbi:SQLite:dbname='.$o{db},'','',{RaiseError=>1,PrintError=>0,AutoCommit=>1,%flags});
    $db->sqlite_busy_timeout(5000); $db->do('PRAGMA foreign_keys=ON');
    return bless {db=>$db,read_only=>$o{read_only}?1:0},$class;
}
sub writable { !$_[0]{read_only} }
sub initialize {
    my ($s)=@_; my $db=$s->{db};
    $db->do(q{CREATE TABLE IF NOT EXISTS child (
        id INTEGER PRIMARY KEY, name TEXT NOT NULL CHECK(length(name) BETWEEN 1 AND 22),
        toy1 TEXT NOT NULL DEFAULT '' CHECK(length(toy1)<=22),
        toy2 TEXT NOT NULL DEFAULT '' CHECK(length(toy2)<=22),
        checks INTEGER NOT NULL DEFAULT 0 CHECK(checks BETWEEN 0 AND 2),
        rev INTEGER NOT NULL DEFAULT 1, created TEXT DEFAULT CURRENT_TIMESTAMP,
        updated TEXT DEFAULT CURRENT_TIMESTAMP)});
    $db->do(q{CREATE TABLE IF NOT EXISTS receipt (
        nonce TEXT PRIMARY KEY, digest TEXT NOT NULL, child_id INTEGER NOT NULL REFERENCES child(id))});
    $db->do('CREATE INDEX IF NOT EXISTS child_name ON child(name,id)');
}
sub seed {
    my ($s)=@_; my $db=$s->{db};
    return if $db->selectrow_array('SELECT COUNT(*) FROM child');
    my @rows=(
        ['ANNA','DOLL HOUSE','SKATES',2], ['BENJAMIN','TRAIN SET','BASEBALL GLOVE',1],
        ['BRETT','COMMODORE 64','1541 DISK DRIVE',2], ['CLARA','NUTCRACKER','MUSIC BOX',2],
        ['ELIZABETH','TEA SET','JUMP ROPE',2], ['GABRIEL','TELESCOPE','',1],
        ['HOLLY','ROCKING HORSE','TEDDY BEAR',0], ['ISAAC','ROBOT KIT','YO-YO',2],
        ['JOSEPH','TOOL SET','TOY TRUCK',0], ['LARRY','CAMEL','SWISS ARMY KNIFE',1],
        ['LUCY','BICYCLE','',0], ['MARY','STORY BOOK','CRAYONS',2],
        ['NICHOLAS','RED WAGON','LEGO CASTLE',2], ['OLIVER','DRUM','KITE',1],
        ['PETER','MODEL AIRPLANE','',0], ['RANDAL','LLAMA','BICYCLE',1],
        ['RUDOLPH','RED LIGHT BULB','CARROTS',2], ['SAMUEL','CHESS SET','PUZZLE',1],
        ['SOPHIA','DOLL','ART SET',2], ['THOMAS','TOY SOLDIERS','TRAIN',1],
        ['WILL','COMMANDER X16','JOYSTICK',0], ['WILLIAM','FOOTBALL','',0],
        ['ZOE','MUSIC BOX','TEDDY BEAR',2], ['ABIGAIL','SNOW GLOBE','SLED',2],
        ['ANNE','HARMONICA','',0], ['CHARLES','TOY BOAT','COMPASS',1],
        ['DAVID','MAGIC SET','MARBLES',2], ['EMMA','KITE','BLOCKS',2],
        ['FRANCIS','BIRD HOUSE','PAINT SET',0], ['JOHN','FIRE ENGINE','BOOK',1]);
    $db->do('BEGIN IMMEDIATE'); eval {
        if (!$db->selectrow_array('SELECT COUNT(*) FROM child')) {
            my $put=$db->prepare('INSERT INTO child(name,toy1,toy2,checks) VALUES(?,?,?,?)');
            $put->execute(@$_) for @rows;
        }
        $db->do('COMMIT'); 1
    } or do {my $e=$@; $db->do('ROLLBACK'); die $e};
}
sub nonce {
    open my $f,'<:raw','/dev/urandom' or die $!;
    read($f,my $bytes,12)==12 or die "random source failed";
    return unpack 'H*',$bytes;
}
# A PET filename can carry only a bounded prefix of a receipt nonce.
# Return an ID only when the prefix uniquely identifies a committed receipt.
sub receipt_child {
    my ($s,$prefix)=@_;
    return unless defined($prefix) && $prefix =~ /\A[a-f0-9]{12}\z/;
    my $ids=$s->{db}->selectcol_arrayref('SELECT child_id FROM receipt WHERE substr(nonce,1,12)=? LIMIT 2',undef,$prefix);
    return @$ids==1 ? $ids->[0] : undef;
}
sub child { $_[0]{db}->selectrow_hashref('SELECT * FROM child WHERE id=?',undef,$_[1]) }
sub totals {
    $_[0]{db}->selectrow_hashref(q{SELECT COUNT(*) total, COALESCE(SUM((toy1!='')+(toy2!='')),0) toys,
      COALESCE(SUM(checks=2),0) ready, COALESCE(SUM(checks=1),0) once_count,
      COALESCE(SUM(checks=0),0) unchecked FROM child})
}
sub listing {
    my ($s,$page,$focus)=@_; my $selected=1;
    if ($focus && (my $r=$s->child($focus))) {
        my ($rank)=$s->{db}->selectrow_array('SELECT COUNT(*) FROM child WHERE name < ? OR (name = ? AND id < ?)',undef,$r->{name},$r->{name},$focus);
        $page=int($rank/PER_PAGE)+1; $selected=$rank%PER_PAGE+1;
    }
    my $t=$s->totals; my $pages=int(($t->{total}+PER_PAGE-1)/PER_PAGE)||1;
    $page=1 if $page<1; $page=$pages if $page>$pages;
    my $rows=$s->{db}->selectall_arrayref('SELECT * FROM child ORDER BY name,id LIMIT ? OFFSET ?',{Slice=>{}},PER_PAGE,($page-1)*PER_PAGE);
    my @out=map {{label=>sprintf("%-20s %-20s %-20s %s",substr($_->{name},0,20),substr($_->{toy1}||'(OPEN)',0,20),substr($_->{toy2}||'(OPEN)',0,20),$_->{checks}==2?'[XX]':$_->{checks}==1?'[X-]':'[--]'),to=>join('_','child',$_->{id},$page)}} @$rows;
    return {kind=>'ledger',title=>"SANTA'S GOOD LIST",subtitle=>'NORTH POLE TOY DEPARTMENT - CHRISTMAS 2026',
        message=>sprintf('%d CHILDREN    %d TOYS    %d CHECKED TWICE    PAGE %d/%d',@$t{qw(total toys ready)},$page,$pages),
        rows=>\@out,records=>$rows,page=>$page,pages=>$pages,selected=>$selected,actions=>{A=>'add_'.$page,W=>'workshop',($page>1?(P=>'list_'.($page-1)):()),($page<$pages?(N=>'list_'.($page+1)):()),R=>"list_$page"},
        controls=>'UP/DOWN SELECT  ENTER OPEN  A ADD  W WORKSHOP  N/P PAGE  R RELOAD  Q QUIT'};
}
sub detail {
    my ($s,$id,$page,$notice)=@_;
    my $r=$s->child($id) or return $s->error('CHILD NOT FOUND',"list_$page");
    my @actions=(['E','EDIT LETTER',join('_','edit',$id,$page)],['B','BACK TO GOOD LIST',"list_focus_$id"]);
    unshift @actions,['C',$r->{checks}==0?'CHECK THE LIST (1 OF 2)':'CHECK IT TWICE (2 OF 2)',join('_','check',$id,$page)] if $r->{checks}<2;
    return {kind=>'letter',title=>'A LETTER TO SANTA',subtitle=>'SPECIAL DELIVERY - NORTH POLE',
        record=>$r,message=>$notice||($r->{checks}==2?'CHECKED TWICE! READY FOR THE SLEIGH.':$r->{checks}==1?'FIRST CHECK COMPLETE - ONE MORE TO GO.':'AWAITING BOTH CHECKS.'),
        choices=>\@actions,controls=>'UP/DOWN SELECT    ENTER OPEN    E EDIT    C CHECK    LEFT/B BACK'};
}
sub edit {
    my ($s,$id,$page,$error,$values)=@_;
    my $r=$id ? $s->child($id) : {id=>0,rev=>0,name=>'',toy1=>'',toy2=>''};
    return $s->error('CHILD NOT FOUND',"list_$page") unless $r;
    my $back=$id?join('_','child',$id,$page):"list_$page"; my $data=$values||$r;
    return {kind=>'form',title=>$id?'EDIT LETTER TO SANTA':'ADD A CHILD',subtitle=>'THE GOOD LIST - TOY ASSIGNMENTS',
        message=>$error||'TWO OPTIONAL TOYS. SAVING A LETTER RESETS BOTH CHECKS.',
        form=>form {
            field name=>label=>'CHILD NAME',maxlength=>22,value=>$data->{name},required=>1;
            field toy1=>label=>'FIRST TOY',maxlength=>22,value=>$data->{toy1};
            field toy2=>label=>'SECOND TOY',maxlength=>22,value=>$data->{toy2};
            submit 'SAVE THIS LETTER?',action=>'save',hidden=>{id=>$id,rev=>$r->{rev},p=>$page,nonce=>nonce()};
            cancel 'RETURN',page=>$back;
        },controls=>'UP/DOWN FIELD   ENTER NEXT/SAVE   DEL ERASE   HOME CLEAR   ESC CANCEL'};
}
sub check_page {
    my ($s,$id,$page)=@_;
    my $r=$s->child($id) or return $s->error('CHILD NOT FOUND',"list_$page");
    return $s->detail($id,$page) if $r->{checks}==2;
    my $n=$r->{checks}+1;
    return {kind=>'check',title=>$n==1?'MAKING A LIST...':'CHECKING IT TWICE!',
        subtitle=>"CHECK $n OF 2",record=>$r,message=>$n==1?'CONFIRM THE CHILD AND TOY ASSIGNMENTS.':'CONFIRM A SECOND TIME BEFORE LOADING THE SLEIGH.',
        form=>form {
            submit "CONFIRM CHECK $n?",action=>'check',hidden=>{id=>$id,rev=>$r->{rev},p=>$page,nonce=>nonce()};
            cancel 'RETURN',page=>join('_','child',$id,$page);
        },controls=>'Y CONFIRM CHECK     N / LEFT / ESC RETURN'};
}
sub workshop {
    my ($s)=@_; my $stats=$s->totals; return {kind=>'workshop',progress=>progress('CHRISTMAS READINESS',$stats->{ready},$stats->{total}),title=>"SANTA'S WORKSHOP",subtitle=>'CHRISTMAS EVE PREPARATION REPORT',stats=>$stats,controls=>'LEFT / B / RETURN  BACK TO THE GOOD LIST'};
}
sub error { {kind=>'error',title=>'NORTH POLE MESSAGE',subtitle=>'PLEASE CHECK THE LIST',message=>$_[1],choices=>[['B','RETURN',$_[2]||'list_1']],controls=>'LEFT / B / RETURN  BACK'} }
sub get {
    my ($s,$page)=@_;
    return $s->listing(1) if $page eq 'menu';
    return $s->listing(1,$1) if $page =~ /\Alist_focus_([1-9]\d{0,8})\z/;
    return $s->listing($1) if $page =~ /\Alist_([1-9]\d{0,2})\z/;
    return $s->workshop if $page eq 'workshop';
    return $s->edit(0,$1) if $page =~ /\Aadd_([1-9]\d{0,2})\z/;
    return $s->detail($1,$2) if $page =~ /\Achild_([1-9]\d{0,8})_([1-9]\d{0,2})\z/;
    return $s->edit($1,$2) if $page =~ /\Aedit_([1-9]\d{0,8})_([1-9]\d{0,2})\z/;
    return $s->check_page($1,$2) if $page =~ /\Acheck_([1-9]\d{0,8})_([1-9]\d{0,2})\z/;
    return $s->error('PAGE NOT FOUND','list_1');
}
sub mutate {
    my ($s,$action,$f)=@_;
    return $s->error('INVALID REQUEST','list_1') unless $action eq 'save' || $action eq 'check';
    my %keys=map {$_=>1} qw(id rev p nonce);
    @keys{qw(name toy1 toy2)}=(1,1,1) if $action eq 'save';
    return $s->error('INVALID FORM','list_1') if keys(%$f)!=keys(%keys) || grep {!$keys{$_}} keys %$f;
    for my $k (qw(id rev p)) {
        return $s->error('INVALID RECORD','list_1') unless ($f->{$k}//'') =~ /\A\d{1,9}\z/;
    }
    my ($id,$rev,$page,$nonce)=@$f{qw(id rev p nonce)};
    return $s->error('INVALID REQUEST','list_1') unless $page>=1 && $page<=999 && ($nonce//'') =~ /\A[a-f0-9]{24}\z/i;
    if ($action eq 'save') {
        for my $k (qw(name toy1 toy2)) {
            return $s->error('USE LETTERS, DIGITS, SPACE, PERIOD, APOSTROPHE OR DASH',"list_$page")
                unless defined $f->{$k} && $f->{$k} =~ /\A[A-Z0-9 .'-]{0,22}\z/;
            $f->{$k} =~ s/\A +| +\z//g;
        }
        return $s->edit($id,$page,'A CHILD NEEDS A NAME. PLEASE TRY AGAIN.',$f) unless length $f->{name};
    }
    my $hash=sha256_hex(join "\0",$action,map {$_,$f->{$_}} sort keys %$f);
    my $db=$s->{db}; my ($result,$message,$error);
    $db->do('BEGIN IMMEDIATE');
    my $ok=eval {
        my $old=$db->selectrow_hashref('SELECT * FROM receipt WHERE nonce=?',undef,$nonce);
        if ($old) {
            if ($old->{digest} eq $hash) { $result=$old->{child_id}; $message='ALREADY SAVED - NO DUPLICATE CHANGE.' }
            else {$error='THIS FORM WAS ALREADY USED. OPEN A FRESH FORM.'}
        } elsif ($action eq 'save' && !$id && !$rev) {
            if ($db->selectrow_array('SELECT COUNT(*) FROM child')>=MAX_CHILDREN) {$error='DEMO LIST IS FULL.'}
            else {
                $db->do('INSERT INTO child(name,toy1,toy2) VALUES(?,?,?)',undef,@$f{qw(name toy1 toy2)});
                $result=$db->sqlite_last_insert_rowid; $message='LETTER SAVED! NOW CHECK IT TWICE.';
            }
        } elsif ($id) {
            my $r=$s->child($id);
            if (!$r || $r->{rev}!=$rev) { $error='LETTER CHANGED. OPEN IT AGAIN BEFORE SAVING.' }
            elsif ($action eq 'save') {
                $db->do('UPDATE child SET name=?,toy1=?,toy2=?,checks=0,rev=rev+1,updated=CURRENT_TIMESTAMP WHERE id=?',undef,@$f{qw(name toy1 toy2)},$id);
                $result=$id; $message='LETTER UPDATED! BOTH CHECKS RESET.';
            } elsif ($r->{checks}<2) {
                $db->do('UPDATE child SET checks=checks+1,rev=rev+1,updated=CURRENT_TIMESTAMP WHERE id=?',undef,$id);
                $result=$id; $message=$r->{checks}?'CHECKED TWICE! READY FOR THE SLEIGH.':'FIRST CHECK SAVED! CHECK ONCE MORE.';
            } else {$error='ALREADY CHECKED TWICE.'}
        } else {$error='INVALID RECORD.'}
        if ($result && !$old) {$db->do('INSERT INTO receipt VALUES(?,?,?)',undef,$nonce,$hash,$result)}
        $db->do('COMMIT'); 1;
    };
    unless ($ok) {my $e=$@; eval {$db->do('ROLLBACK')}; die $e}
    return $s->error($error,$id?join('_','child',$id,$page):"list_$page") if $error;
    return $s->detail($result,$page,$message);
}
1;
