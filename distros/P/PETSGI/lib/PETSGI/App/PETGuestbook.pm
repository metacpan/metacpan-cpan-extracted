package PETSGI::App::PETGuestbook;
use strict;
use warnings;
use parent 'PETSGI::Application';
use PETSGI::App::Guestbook;
use PETSGI::Materializer::File;
use PETSGI::Page qw(page theme heading text cursor_menu item back);
use PETSGI::Resource;
use PETSGI::Response;
use PETSGI::BASIC::Program;

sub new {
    my ($class,%args)=@_;
    my $db=delete $args{db} or die "SQLite database required\n";
    my $cache=delete $args{cache};
    die "Guestbook database not initialized\n" unless -f $db;
    my $self=$class->SUPER::new(%args,
        model=>PETSGI::App::Guestbook->new(db=>$db,platform=>'pet40',interface=>'petdisk-max'),
        ($cache ? (materializer=>PETSGI::Materializer::File->new(root=>$cache,ttl=>120)) : ()));
    $self->view(name=>'GUESTBOOK.PRG',render=>sub { $self->_render('list_1') });
    return $self;
}

sub _lookup {
    my ($self,$request)=@_;
    my $resource=$self->SUPER::_lookup($request); return $resource if $resource;
    my $name=$self->_canonical($request->resource // '');
    return unless $name =~ /\A(LIST_[1-9]\d{0,2}|SIGN_[1-9]\d{0,2}|E_[1-9]\d{0,8}_[1-9]\d{0,2}|R_[A-F0-9]{12})\.PRG\z/;
    my $selector=lc $1;
    return if length($selector)>16;
    return PETSGI::Resource->new(name=>$name,listed=>0,role=>'VIEW',
        read=>sub { $self->_render($selector) });
}

sub _action {
    my ($key,$label,$to)=@_;
    return item(label=>"$key  $label",key=>$key,to=>$to);
}
sub _back { item(label=>'B/LEFT  BACK TO GUESTBOOK',to=>back(page=>$_[0])) }
sub _screen {
    my ($s,$limit)=@_;
    $s='' unless defined $s;
    $s=uc $s;
    $s =~ s/[^A-Z0-9 .'\-\/+!?:]/?/g;
    return substr($s,0,$limit||38);
}
sub _page {
    my ($self,$d)=@_;
    return page {
        theme 'christmas';
        heading 'CHRISTMAS GUESTBOOK';
        if ($d->{kind} eq 'list') {
            text 'GREETINGS FROM THE 8-BIT WORLD';
            text sprintf('%d GREETINGS  PAGE %d/%d',$d->{total},$d->{page},$d->{pages});
            text 'UP/DOWN RETURN  A SIGN  N/P  R/Q';
            my @entries=map {
                # Each row previews the alias and first few greeting characters;
                # Return opens the full two-line greeting.
                item(label=>sprintf('%-24s %.12s',_screen($_->{alias},24),_screen($_->{message1},12)),
                     to=>join('_','e',$_->{id},$d->{page}))
            } @{$d->{records}};
            text 'NO GREETINGS YET. SIGN THE BOOK!' unless @entries;
            push @entries,_action('A','SIGN GUESTBOOK',$d->{actions}{A}),
                _action('R','RELOAD',$d->{actions}{R});
            push @entries,_action('P','PREVIOUS PAGE',$d->{actions}{P}) if $d->{actions}{P};
            push @entries,_action('N','NEXT PAGE',$d->{actions}{N}) if $d->{actions}{N};
            push @entries,_action('Q','QUIT',undef);
            cursor_menu {}, @entries;
        } elsif ($d->{kind} eq 'detail') {
            my $r=$d->{record};
            text 'A GREETING FROM';
            heading _screen($r->{alias},24);
            text '';
            text _screen($r->{message1},24);
            text _screen($r->{message2},24) if length($r->{message2}//'');
            text '';
            text _screen($r->{created},19).' UTC';
            text _screen(PETSGI::App::Guestbook::origin_label($r));
            text '';
            text _screen($d->{message});
            cursor_menu {}, _back($d->{back});
        } else {
            text 'GUESTBOOK MESSAGE';
            # Split long error messages to fit 40 columns.
            my $message=_screen($d->{message},120);
            while (length($message)>38) {
                my $cut=rindex(substr($message,0,39),' ');
                $cut=38 if $cut<1;
                text substr($message,0,$cut,'');$message=~s/\A +//;
            }
            text $message if length $message;
            cursor_menu {}, _back($d->{back}||'list_1');
        }
    };
}

sub _data {
    my ($self,$selector)=@_;
    my $model=$self->model;
    if ($selector =~ /\Ae_([1-9]\d{0,8})_([1-9]\d{0,2})\z/) {
        return $model->detail($1,$2);
    }
    if ($selector =~ /\Ar_([a-f0-9]{12})\z/) {
        my $id=$model->receipt_entry($1);
        return $id ? $model->detail($id,1,'GREETING SAVED. MERRY CHRISTMAS!')
                   : $model->error('NO SAVE RECEIPT. OPEN A FRESH FORM.','list_1');
    }
    return $model->get($selector);
}

sub _render {
    my ($self,$selector)=@_;
    my $d=$self->_data($selector);
    return $self->_form_program($d)->prg if $d->{kind} eq 'form';
    my $unit=$self->target->default_device;
    return $self->target->render($self->_page($d),action=>sub {
        my ($to)=@_; die "invalid PET destination\n" unless $to =~ /\A[a-z0-9_]{1,16}\z/;
        return 'LOAD"'.uc($to).'",'.$unit;
    });
}

sub _form_program {
    my ($self,$d)=@_;
    my $p=PETSGI::BASIC::Program->new(start=>$self->target->basic_start);
    my $unit=$self->target->default_device;
    my $f=$d->{form}; my $h=$f->{submit}{hidden};
    my $prefix=join(',', 'SIGN',$h->{p},uc($h->{nonce}));
    my $receipt='R_'.uc(substr($h->{nonce},0,12));
    my $back=uc($f->{cancel}{page});
    $p->clear_screen(10);
    $p->line(20,'PRINT CHR$(18);"SIGN OUR GUESTBOOK";CHR$(146)');
    $p->print_line(30,'PUBLIC DEMO - USE A NICKNAME.');
    $p->print_line(40,'24 CHARS EACH. RETURN TO FINISH.');
    $p->print_line(50,'DEL ERASES / LEFT CANCELS');
    $p->print_line(60,'LETTERS, NUMBERS, SPACE, . - AND '."'");
    $p->print_line(70,'');
    $p->print_line(100,'NICKNAME:');
    $p->line(110,'GOSUB 600:IF LEN(I$)=0 THEN 100');
    $p->line(120,'N$=I$');
    $p->print_line(130,'GREETING LINE 1:');
    $p->line(140,'GOSUB 600:IF LEN(I$)=0 THEN 130');
    $p->line(150,'A$=I$');
    $p->print_line(160,'GREETING LINE 2 (OPTIONAL):');
    $p->line(170,'GOSUB 600:B$=I$');
    $p->line(180,'W$="'.$prefix.',"+N$+","+A$+","+B$');
    $p->print_line(190,'');
    $p->print_line(200,'Y SIGN / N CANCEL');
    $p->lines(sprintf <<'ENDBASIC',
    210 GET K$:IF K$="N" OR K$=CHR$(157) THEN LOAD"%s",%s
    220 IF K$<>"Y" THEN 210
    230 OPEN 2,%s,2,"PETGUEST,S,W"
    240 PRINT#2,W$:CLOSE 2
    250 LOAD"%s",%s
    260 END
ENDBASIC
        $back, $unit, # 210
        $unit, # 230
        $receipt, $unit); # 250
    # Input editor: bounded characters, no BASIC INPUT delimiters or quoting,
    # DEL backspace, left-arrow cancel, RETURN accepts a blank optional line.
    $p->lines(sprintf <<'ENDBASIC',
    600 I$=""
    610 GET K$:IF K$="" THEN 610
    620 C=ASC(K$):IF C=157 THEN LOAD"%s",%s
    630 IF C=13 THEN PRINT:RETURN
    640 IF C=20 AND LEN(I$)>0 THEN I$=LEFT$(I$,LEN(I$)-1):PRINT CHR$(20);:GOTO 610
    650 IF C>=193 AND C<=218 THEN C=C-128:K$=CHR$(C)
    655 IF C=32 AND LEN(I$)=0 THEN 610
    660 IF LEN(I$)>=24 THEN 610
    670 IF C=32 OR C=39 OR C=45 OR C=46 THEN 700
    680 IF C>=48 AND C<=57 THEN 700
    690 IF C<65 OR C>90 THEN 610
    700 I$=I$+K$:PRINT K$;:GOTO 610
ENDBASIC
        $back, $unit); # 620
    return $self->target->prepare_chained($p);
}

sub _write {
    my ($self,$request)=@_;
    return $self->SUPER::_write($request) unless
        $self->_canonical($request->resource//'') eq 'PETGUEST.SEQ';
    return PETSGI::Response->error(405) unless $request->method eq 'PUT' && $request->operation eq 'CREATE';
    my $body=$request->body;
    return PETSGI::Response->error(400) unless defined($body) && length($body)<=140;
    $body =~ tr/\xC1-\xDA/A-Z/;
    $body =~ s/\r\n?\z//;
    return PETSGI::Response->error(400) if $body =~ /[^\x20-\x7e]/;
    my ($action,$page,$nonce,@values)=split /,/, $body,-1;
    return PETSGI::Response->error(400) unless defined($nonce) && $action eq 'SIGN' &&
        @values==3 && $page =~ /\A[1-9]\d{0,2}\z/ && $nonce =~ /\A[A-Fa-f0-9]{24}\z/;
    my %form=(p=>$page,nonce=>lc($nonce));
    @form{qw(alias message1 message2)}=@values;
    my $result=$self->model->mutate('sign',\%form);
    return $result->{kind} eq 'detail' ? PETSGI::Response->empty : PETSGI::Response->error(409);
}
1;
