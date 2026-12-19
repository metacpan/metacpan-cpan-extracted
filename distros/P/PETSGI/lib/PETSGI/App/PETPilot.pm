package PETSGI::App::PETPilot;
use strict;
use warnings;
use parent 'PETSGI::Application';
use PETSGI::Page qw(page theme heading text rule cursor_menu item back);
use PETSGI::Materializer::File;
use PETSGI::Resource;
use PETSGI::Target::PET40::Christmas qw(jingle_bells);

sub new {
    my ($class, %args) = @_;
    my $cache = delete $args{cache};
    my $self = $class->SUPER::new(%args,
        ($cache ? (materializer => PETSGI::Materializer::File->new(root=>$cache,ttl=>120)) : ()));
    my @views = (
        ['START', sub { page {
            theme 'christmas'; heading '   *  PETSGI CHRISTMAS PILOT  *';
            rule; text 'CHOOSE A SERVER-GENERATED PROGRAM.';
            text ''; text 'UP/DOWN, RETURN OR NUMBER';
            cursor_menu {}, item(label=>'1  HELLO FROM PERL',key=>'1',to=>'hello'),
                item(label=>'2  ENTER YOUR NAME',key=>'2',to=>'input'),
                item(label=>'3  JINGLE BELLS',key=>'3',to=>'jingle'),
                item(label=>'Q  QUIT',key=>'Q');
        }}],
        ['HELLO', sub { page {
            heading 'HELLO FROM THE SERVER!';
            rule; text 'THIS IS A NEW TOKENIZED BASIC PROGRAM.';
            text 'NOT A SCREEN IN THE START PROGRAM.';
            text ''; text 'MERRY CHRISTMAS!';
            cursor_menu {}, item(label=>'B/LEFT  BACK',to=>back(page=>'start'));
        }}],
    );
    for my $v (@views) {
        my ($name,$build)=@$v;
        $self->view(name=>"$name.PRG",render=>sub { $self->_render($build->()) });
    }
    $self->view(name=>'JINGLE.PRG',render=>sub { jingle_bells($_[0],'START') });
    $self->view(name=>'INPUT.PRG',listed=>0,render=>sub {
        my ($ctx)=@_;
        my $p=$ctx->basic_program; my $unit=$ctx->target->default_device;
        $p->clear_screen(10);
        $p->print_line(20,'*  SEND YOUR NAME TO PERL  *');
        $p->print_line(30,'1-10 LETTERS (A-Z), OR Q TO RETURN.');
        $p->line(40,'INPUT N$');
        $p->line(50,'IF N$="Q" THEN LOAD"START",'.$unit);
        $p->line(60,'IF LEN(N$)<1 OR LEN(N$)>10 THEN 40');
        $p->line(70,'FOR I=1 TO LEN(N$)');
        $p->line(80,'A=ASC(MID$(N$,I,1)):IF A<65 OR A>90 THEN 40');
        $p->line(90,'NEXT I');
        $p->line(100,'LOAD"E_"+N$,'.$unit);
        return $ctx->target->prepare_chained($p);
    });
    return $self;
}

sub _render {
    my ($self,$description)=@_;
    my $unit=$self->target->default_device;
    return $self->target->render($description, action=>sub {
        my ($to)=@_; die "invalid PET filename\n" unless $to =~ /\A[a-z0-9_]{1,16}\z/;
        return 'LOAD"'.uc($to).'",'.$unit;
    });
}

sub _lookup {
    my ($self,$req)=@_;
    my $r=$self->SUPER::_lookup($req); return $r if $r;
    my $name=$self->_canonical($req->resource // '');
    return unless $name =~ /\AE_([A-Z]{1,10})\.PRG\z/;
    my $person=$1;
    return PETSGI::Resource->new(name=>$name,listed=>0,role=>'VIEW',read=>sub {
        return $self->_render(page {
            heading '  *  NORTH POLE GREETINGS  *';
            rule; text "MERRY CHRISTMAS, $person!";
            text ''; text 'PERL RECEIVED YOUR NAME IN A LOAD';
            text 'FILENAME AND GENERATED THIS PRG.';
            cursor_menu {}, item(label=>'B/LEFT  BACK',to=>back(page=>'start'));
        });
    });
}
1;
