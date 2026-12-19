package PETSGI::App::Guestbook;
use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
use PETSGI::Form qw(form field submit cancel);
use constant PER_PAGE => 8;
use constant MAX_ENTRIES => 250;

sub new {
    my ($class,%o)=@_;
    require DBI;
    my $db=DBI->connect('dbi:SQLite:dbname='.$o{db},'','',{RaiseError=>1,PrintError=>0,AutoCommit=>1});
    $db->sqlite_busy_timeout(5000);
    return bless {db=>$db},$class;
}
sub initialize {
    my ($s)=@_;
    $s->{db}->do(q{CREATE TABLE IF NOT EXISTS entry (
        id INTEGER PRIMARY KEY, alias TEXT NOT NULL CHECK(length(alias) BETWEEN 1 AND 24),
        message1 TEXT NOT NULL CHECK(length(message1) BETWEEN 1 AND 24),
        message2 TEXT NOT NULL DEFAULT '' CHECK(length(message2)<=24),
        nonce TEXT NOT NULL UNIQUE, digest TEXT NOT NULL,
        created TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP)});
}
sub nonce {
    open my $fh,'<:raw','/dev/urandom' or die $!;
    read($fh,my $bytes,12)==12 or die "random source failed";
    return unpack 'H*',$bytes;
}
sub entry {
    $_[0]{db}->selectrow_hashref('SELECT * FROM entry WHERE id=?',undef,$_[1]);
}
# A filename-safe 48-bit prefix identifies a successful PET write receipt.
# Reject ambiguous matches rather than selecting an arbitrary entry.
sub receipt_entry {
    my ($s,$prefix)=@_;
    return unless defined $prefix && $prefix =~ /\A[a-f0-9]{12}\z/;
    my $ids=$s->{db}->selectcol_arrayref('SELECT id FROM entry WHERE substr(nonce,1,12)=? LIMIT 2',undef,$prefix);
    return @$ids==1 ? $ids->[0] : undef;
}
sub listing {
    my ($s,$page)=@_; my $db=$s->{db};
    my ($total)=$db->selectrow_array('SELECT COUNT(*) FROM entry');
    my $pages=int(($total+PER_PAGE-1)/PER_PAGE)||1;
    $page=1 if $page<1; $page=$pages if $page>$pages;
    my $rows=$db->selectall_arrayref('SELECT * FROM entry ORDER BY id DESC LIMIT ? OFFSET ?',{Slice=>{}},PER_PAGE,($page-1)*PER_PAGE);
    return {kind=>'list',title=>'CHRISTMAS GUESTBOOK',subtitle=>'GREETINGS FROM THE 8-BIT WORLD',
        records=>$rows,page=>$page,pages=>$pages,total=>$total,
        rows=>[map {{label=>sprintf('%-10s  %-24s  %-24s',substr($_->{created},0,10),$_->{alias},$_->{message1}),to=>join('_','entry',$_->{id},$page)}} @$rows],
        message=>sprintf('%d GREETINGS    PAGE %d/%d    NEWEST FIRST',$total,$page,$pages),
        actions=>{A=>"sign_$page",R=>"list_$page",($page>1?(P=>'list_'.($page-1)):()),($page<$pages?(N=>'list_'.($page+1)):())},
        controls=>'UP/DOWN SELECT   ENTER READ   A SIGN   N/P PAGE   R RELOAD   Q QUIT'};
}
sub sign {
    my ($s,$page,$notice,$values)=@_; $values||={};
    return {kind=>'form',title=>'SIGN OUR GUESTBOOK',subtitle=>'LEAVE A CHRISTMAS GREETING',
        message=>$notice||'PUBLIC DEMO - USE A NICKNAME, NO PRIVATE INFORMATION.',
        form=>form {
            field alias=>label=>'NICKNAME',maxlength=>24,required=>1,value=>$values->{alias};
            field message1=>label=>'GREETING LINE 1',maxlength=>24,required=>1,value=>$values->{message1};
            field message2=>label=>'GREETING LINE 2',maxlength=>24,value=>$values->{message2};
            submit 'SIGN THE GUESTBOOK?',action=>'sign',hidden=>{p=>$page,nonce=>nonce()};
            cancel 'RETURN',page=>"list_$page";
        },
        controls=>'UP/DOWN FIELD   ENTER NEXT/SAVE   DEL ERASE   HOME CLEAR   ESC CANCEL'};
}
sub detail {
    my ($s,$id,$page,$notice)=@_;
    my $r=$s->entry($id) or return $s->error('GREETING NOT FOUND',"list_$page");
    return {kind=>'detail',title=>'A CHRISTMAS GREETING',subtitle=>'A VISITOR SIGNED THE BOOK',
        record=>$r,message=>$notice||'THANK YOU FOR VISITING PETSGI!',
        back=>"list_$page",controls=>'LEFT / B / RETURN  BACK TO THE GUESTBOOK'};
}
sub error {
    {kind=>'error',title=>'GUESTBOOK MESSAGE',subtitle=>'PLEASE TRY AGAIN',
      message=>$_[1],back=>$_[2]||'list_1',controls=>'LEFT / B / RETURN  BACK TO THE GUESTBOOK'}
}
sub get {
    my ($s,$p)=@_;
    return $s->listing(1) if $p eq 'menu';
    return $s->listing($1) if $p =~ /\Alist_([1-9]\d{0,2})\z/;
    return $s->sign($1) if $p =~ /\Asign_([1-9]\d{0,2})\z/;
    return $s->detail($1,$2) if $p =~ /\Aentry_([1-9]\d{0,8})_([1-9]\d{0,2})\z/;
    return $s->error('PAGE NOT FOUND','list_1');
}
sub mutate {
    my ($s,$action,$f)=@_;
    my %keys=map {$_=>1} qw(p nonce alias message1 message2);
    return $s->error('INVALID FORM','list_1') unless $action eq 'sign' && keys(%$f)==keys(%keys) && !grep {!$keys{$_}} keys %$f;
    return $s->error('INVALID FORM','list_1') unless ($f->{p}//'') =~ /\A[1-9]\d{0,2}\z/ && ($f->{nonce}//'') =~ /\A[a-f0-9]{24}\z/;
    my $p=$f->{p};
    for my $k (qw(alias message1 message2)) {
        return $s->error('USE LETTERS, DIGITS, SPACE, PERIOD, APOSTROPHE OR DASH',"list_$p")
            unless defined $f->{$k} && $f->{$k} =~ /\A[A-Z0-9 .'-]{0,24}\z/;
        $f->{$k} =~ s/\A +| +\z//g;
    }
    return $s->sign($p,'NICKNAME AND FIRST GREETING LINE REQUIRED.',$f) unless length($f->{alias}) && length($f->{message1});
    my $digest=sha256_hex(join "\0",map {$_,$f->{$_}} sort keys %$f);
    my $db=$s->{db}; my ($id,$notice,$error);
    $db->do('BEGIN IMMEDIATE');
    my $ok=eval {
        my $old=$db->selectrow_hashref('SELECT id,digest FROM entry WHERE nonce=?',undef,$f->{nonce});
        if ($old) {
            if ($old->{digest} eq $digest) {$id=$old->{id};$notice='ALREADY SIGNED - NO DUPLICATE GREETING.'}
            else {$error='THIS FORM WAS ALREADY USED. OPEN A FRESH FORM.'}
        } elsif ($db->selectrow_array('SELECT COUNT(*) FROM entry')>=MAX_ENTRIES) {
            $error='THE DEMO GUESTBOOK IS FULL.';
        } else {
            $db->do('INSERT INTO entry(alias,message1,message2,nonce,digest) VALUES(?,?,?,?,?)',undef,@$f{qw(alias message1 message2 nonce)},$digest);
            $id=$db->sqlite_last_insert_rowid;
            $notice='YOUR GREETING IS SAVED. MERRY CHRISTMAS!';
        }
        $db->do('COMMIT');1;
    };
    unless ($ok) {my $e=$@;eval {$db->do('ROLLBACK')};die $e}
    return $s->error($error,"list_$p") if $error;
    return $s->detail($id,1,$notice);
}
1;
