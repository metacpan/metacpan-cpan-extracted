package PETSGI::App::PETSanta;
use strict;
use warnings;
use parent 'PETSGI::Application';
use PETSGI::App::Santa;
use PETSGI::Materializer::File;
use PETSGI::Page qw(page theme heading text rule status cursor_menu item back);
use PETSGI::Resource;
use PETSGI::Response;
use PETSGI::BASIC::Program;
use PETSGI::Target::PET40::Christmas qw(tree_banner jingle_bells);

sub new {
    my ($class,%args)=@_;
    my $db=delete $args{db} or die "SQLite database required\n";
    my $cache=delete $args{cache};
    my $writable=delete $args{writable} ? 1 : 0;
    my $self=$class->SUPER::new(%args,
        model=>PETSGI::App::Santa->new(db=>$db,read_only=>!$writable),
        ($cache ? (materializer=>PETSGI::Materializer::File->new(root=>$cache,ttl=>120)) : ()));
    $self->view(name=>'SANTA.PRG',render=>sub { $self->_render('list_1') });
    $self->view(name=>'JINGLE.PRG',listed=>0,render=>sub { jingle_bells($_[0],'WORKSHOP') });
    return $self;
}

sub _lookup {
    my ($self,$request)=@_;
    my $resource=$self->SUPER::_lookup($request); return $resource if $resource;
    my $name=$self->_canonical($request->resource // '');
    my $selector;
    if ($name =~ /\A(LIST_[1-9]\d{0,2}|LIST_FOCUS_[1-9]\d{0,5}|CHILD_[1-9]\d{0,5}_[1-9]\d{0,2}|WORKSHOP)\.PRG\z/) {
        $selector=lc $1;
    } elsif ($self->model->writable &&
        $name =~ /\A(ADD_[1-9]\d{0,2}|(?:EDIT|CHECK)_[1-9]\d{0,5}_[1-9]\d{0,2}|R_[A-F0-9]{12})\.PRG\z/) {
        $selector=lc $1;
    } else { return }
    return if length($selector)>16;
    return PETSGI::Resource->new(name=>$name,listed=>0,role=>'VIEW',
        read=>sub { $self->_render($selector) });
}

sub _control {
    my ($key,$label,$to)=@_;
    return item(label=>"$key  $label",key=>$key,to=>$to);
}
sub _back { item(label=>'B/LEFT  BACK TO THE GOOD LIST',to=>back(page=>$_[0])) }
sub _mark { $_[0]==2?'[XX]':$_[0]==1?'[X-]':'[--]' }

sub _page {
    my ($self,$selector)=@_;
    my $d=$self->_data($selector);
    return page {
        theme 'christmas';
        if ($d->{kind} eq 'ledger') {
            my @banner=tree_banner("SANTA'S GOOD LIST",'CHRISTMAS 2026','NORTH POLE LEDGER',
                sprintf('PAGE %d/%d [XX] TWICE',$d->{page},$d->{pages}),$self->model->writable?'PETSGI LIVE EDITION':'READ-ONLY PET EDITION');
            heading shift @banner; text($_) for @banner;
            my @entries=map {
                item(label=>sprintf('%-25s %s',$_->{name},_mark($_->{checks})),
                     to=>join('_','child',$_->{id},$d->{page}))
            } @{$d->{records}};
            push @entries,_control('P','PREVIOUS PAGE',$d->{actions}{P}) if $d->{actions}{P};
            push @entries,_control('N','NEXT PAGE',$d->{actions}{N}) if $d->{actions}{N};
            push @entries,_control('A','ADD A CHILD',$d->{actions}{A}) if $self->model->writable;
            push @entries,_control('W','SANTA\'S WORKSHOP','workshop'),_control('Q','QUIT',undef);
            text $self->model->writable?'UP/DOWN-RETURN  A ADD N/P W/Q':'UP/DOWN-RETURN  N/P PAGE W/Q';
            cursor_menu {selected=>$d->{selected}}, @entries;
        } elsif ($d->{kind} eq 'letter') {
            my $r=$d->{record};
            my @banner=tree_banner('A LETTER TO SANTA','SPECIAL DELIVERY','NORTH POLE','CHRISTMAS 2026','MERRY CHRISTMAS!');
            heading shift @banner; text($_) for @banner;
            text ''; text "DEAR SANTA, MY NAME IS"; heading $r->{name};
            text ''; text 'MY CHRISTMAS WISHES:';
            text '1. '.($r->{toy1}||'(OPEN)');
            text '2. '.($r->{toy2}||'(OPEN)');
            text ''; status 'SANTA\'S CHECKS: '._mark($r->{checks});
            text $r->{checks}==2?'READY FOR THE SLEIGH!':$r->{checks}==1?'ONE MORE CHECK TO GO.':'AWAITING BOTH CHECKS.';
            text ''; text $self->model->writable ? $d->{message} : 'READ-ONLY PET EDITION';
            my @controls;
            if ($self->model->writable) {
                push @controls,_control('E','EDIT LETTER',join('_','edit',$r->{id},1));
                push @controls,_control('C','CHECK THE LIST',join('_','check',$r->{id},1)) if $r->{checks}<2;
            }
            cursor_menu {}, @controls,_back('list_focus_'.$r->{id});
        } elsif ($d->{kind} eq 'workshop') {
            my $t=$d->{stats};
            my @banner=tree_banner("SANTA'S WORKSHOP",'CHRISTMAS EVE','PREPARATION REPORT','NORTH POLE','MERRY CHRISTMAS!');
            heading shift @banner; text($_) for @banner; text '';
            text "CHILDREN          $t->{total}";
            text "TOYS ASSIGNED     $t->{toys}";
            text "CHECKED TWICE     $t->{ready}";
            text "CHECKED ONCE      $t->{once_count}";
            text "AWAITING CHECKS   $t->{unchecked}";
            text '';
            my $n=$t->{total}?int(30*$t->{ready}/$t->{total}):0;
            text '['.('*' x $n).('.' x (30-$n)).']';
            text '             SLEIGH READINESS';
            text ''; text $self->model->writable?'PETSGI LIVE EDITION':'READ-ONLY PET EDITION';
            cursor_menu {}, _back('list_1'),_control('J','PLAY JINGLE BELLS','jingle');
        } else {
            heading 'NORTH POLE MESSAGE'; text($d->{message});
            cursor_menu {}, _back('list_1');
        }
    };
}

sub _render {
    my ($self,$selector)=@_;
    my $unit=$self->target->default_device;
    if ($self->model->writable && $selector =~ /\A(?:add|edit|check)_/) {
        my $data=$self->_data($selector);
        return $self->_form_program($data)->prg if $data->{kind} eq 'form' || $data->{kind} eq 'check';
    }
    return $self->target->render($self->_page($selector),action=>sub {
        my ($to)=@_; die "invalid PET destination\n" unless $to =~ /\A[a-z0-9_]{1,16}\z/;
        return 'LOAD"'.uc($to).'",'.$unit;
    });
}
sub _data {
    my ($self,$selector)=@_;
    if ($selector =~ /\Ar_([a-f0-9]{12})\z/) {
        my $id=$self->model->receipt_child($1);
        return $id ? $self->model->detail($id,1,'CHANGE SAVED ON THE SERVER!')
                   : $self->model->error('NO SAVE RECEIPT. REOPEN THE LETTER.','list_1');
    }
    return $self->model->get($selector);
}

sub _form_program {
    my ($self,$d)=@_;
    my $p=PETSGI::BASIC::Program->new(start=>$self->target->basic_start);
    my $unit=$self->target->default_device;
    my $f=$d->{form}; my $h=$f->{submit}{hidden};
    my $action=$f->{submit}{action};
    my $prefix=join(',',uc($action),@$h{qw(id rev p)},uc($h->{nonce}));
    my $receipt='R_'.uc(substr($h->{nonce},0,12));
    my $back=uc($f->{cancel}{page});
    $p->clear_screen(10);
    $p->print_line(20,$d->{title});
    $p->print_line(30,$d->{subtitle});
    $p->print_line(40,'');
    if ($action eq 'save') {
        $p->print_line(50,'RETURN KEEPS VALUE; - CLEARS IT.');
        my $line=100; my @vars=qw(N$ A$ B$);
        for my $field (@{$f->{fields}}) {
            my $v=shift @vars; my $value=$field->{value};
            $p->lines(sprintf <<'ENDBASIC',
            %d %s="%s"
            %d PRINT "%s":PRINT %s
            %d I$="":INPUT I$
            %d IF I$="-" THEN %s=""
            %d IF I$<>"" AND I$<>"-" THEN %s=I$
            %d IF LEN(%s)>22 THEN %d
ENDBASIC
                $line, $v, $value,
                $line+10, $field->{label}, $v,
                $line+20,
                $line+30, $v,
                $line+40, $v,
                $line+50, $v, $line+10);
            $line+=60;
        }
        $p->line(400,'IF LEN(N$)=0 THEN GOTO 100');
        $p->line(410,'W$="'.$prefix.',"+N$+","+A$+","+B$');
    } else {
        $p->print_line(100,$d->{record}{name});
        $p->print_line(110,'1. '.($d->{record}{toy1}||'(OPEN)'));
        $p->print_line(120,'2. '.($d->{record}{toy2}||'(OPEN)'));
        $p->line(410,'W$="'.$prefix.'"');
    }
    $p->print_line(420,$f->{submit}{label});
    $p->print_line(430,'Y CONFIRM / N CANCEL');
    $p->lines(sprintf <<'ENDBASIC',
    440 GET K$:IF K$="N" OR K$=CHR$(157) THEN LOAD"%s",%s
    450 IF K$<>"Y" THEN 440
    460 OPEN 2,%s,2,"PETFORM,S,W"
    470 PRINT#2,W$:CLOSE 2
    480 LOAD"%s",%s
ENDBASIC
        $back, $unit, # 440
        $unit, # 460
        $receipt, $unit); # 480
    return $self->target->prepare_chained($p);
}

sub _write {
    my ($self,$request)=@_;
    return $self->SUPER::_write($request) unless $self->model->writable &&
        $self->_canonical($request->resource//'') eq 'PETFORM.SEQ';
    return PETSGI::Response->error(405) unless $request->method eq 'PUT' && $request->operation eq 'CREATE';
    my $body=$request->body;
    return PETSGI::Response->error(400) unless defined($body) && length($body)<=200;
    # Uppercase PETSCII letters in either character set use the same data model.
    $body =~ tr/\xC1-\xDA/A-Z/;
    $body =~ s/\r\n?\z//;
    return PETSGI::Response->error(400) if $body =~ /[^\x20-\x7e]/;
    my ($action,$id,$rev,$page,$nonce,@values)=split /,/, $body,-1;
    return PETSGI::Response->error(400) unless defined($nonce) &&
        (($action eq 'SAVE' && @values==3) || ($action eq 'CHECK' && !@values));
    my %form=(id=>$id,rev=>$rev,p=>$page,nonce=>lc($nonce));
    @form{qw(name toy1 toy2)}=@values if $action eq 'SAVE';
    my $result=$self->model->mutate(lc($action),\%form);
    return $result->{kind} eq 'letter' ? PETSGI::Response->empty : PETSGI::Response->error(409);
}
1;
