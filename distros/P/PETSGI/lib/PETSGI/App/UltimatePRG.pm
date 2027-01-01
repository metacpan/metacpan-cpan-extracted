package PETSGI::App::UltimatePRG;
use strict;
use warnings;
use POSIX qw(strftime);
use PETSGI;
use PETSGI::BASIC::Program;
use PETSGI::Request;
use PETSGI::Response;

my %machine = (c64 => 'C64 / ULTIMATE II+', c64u => 'C64 ULTIMATE');
my @title = ('PETSGI PROGRAMS', 'HELLO FROM PERL!', 'SERVER STATUS',
    'WHAT IS PETSGI?', 'HOW DOES IT WORK?', 'WHY PERL?',
    "SANTA'S GOOD LIST", 'CHRISTMAS GUESTBOOK');

sub run_cgi {
    my ($class, $target) = @_;
    my $binding = PETSGI::App::UltimatePRG::Binding->new(target=>$target);
    return PETSGI->run(app => $class, binding => $binding, body_limit => 1);
}

sub call {
    my ($class, $request) = @_;
    my $op = $request->operation;
    return _browser($request->target) if $op eq 'BROWSER';
    return PETSGI::Response->error(405) if $op eq 'METHOD_NOT_ALLOWED';
    return PETSGI::Response->error(400) unless $op eq 'READ';
    return PETSGI::Response->bytes(_program($request->target, $request->page));
}

# Keep input data inside PRINT strings. Do this before adding trusted PETSCII
# colour codes. Never take BASIC keywords, keys or SYS destinations from a row.
sub _field {
    my $s = substr($_[0] // '', 0, 30);
    $s =~ tr/a-z/A-Z/;
    $s =~ s/[^A-Z0-9 .?!,+()\/'\-]/?/g;
    return $s;
}

my ($white,$cyan,$gold,$green) = ("\x05","\x9f","\x9e","\x99");
sub _center {
    my ($colour, $s) = @_;
    return $colour . (' ' x int((40 - length($s))/2)) . $s;
}
sub _bar {
    my ($colour, $s) = @_;
    my $pad = 38-length($s);
    return " $colour\x12".(' ' x int($pad/2)).$s.(' ' x ($pad-int($pad/2)))."\x92";
}

sub _latest {
    my ($santa) = @_;
    my $path = $ENV{$santa ? 'PETSGI_SANTA_DB' : 'PETSGI_GUESTBOOK_DB'};
    return unless defined($path) && $path =~ m{\A/} && -f $path;
    require PETSGI::BrowserView;
    my $db = PETSGI::BrowserView::_read_db($path);
    # These pages only need a single read snapshot and never create a schema.
    my $r = $db->selectrow_hashref($santa
        ? 'SELECT name,toy1,toy2,checks FROM child ORDER BY updated DESC,id DESC LIMIT 1'
        : 'SELECT * FROM entry ORDER BY id DESC LIMIT 1');
    return [_center($white,'NO ENTRIES YET')] unless $r;
    if ($santa) {
        return [_center($gold,'LATEST LETTER'), '', _center($white,_field($r->{name})), '',
            _center($cyan,'TOY 1   '._field(length($r->{toy1}) ? $r->{toy1} : '(OPEN)')),
            _center($cyan,'TOY 2   '._field(length($r->{toy2}) ? $r->{toy2} : '(OPEN)')), '',
            _center($green,'CHECKS   '._field($r->{checks}).' OF 2')];
    }
    return [_center($gold,'LATEST POSTCARD'), '', _center($white,_field($r->{alias})), '',
        _center($cyan,_field($r->{message1})), _center($cyan,_field($r->{message2})), '',
        _center($green,_field(PETSGI::App::Guestbook::origin_label($r)))];
}

sub _program {
    my ($target, $page) = @_;
    my @rows = ("\x93"._bar($cyan,$title[$page]), '',
        _center($green,"$machine{$target}  /  BASIC V2"), '');
    my @keys = (Q => 8);
    my $footer = 'R REFRESH    B MENU    Q QUIT';
    push @keys, B => 0, R => $page if $page;
    if (!$page) {
        my @items = ('HELLO WORLD','SERVER STATUS','CONFERENCE',"SANTA'S GOOD LIST",'CHRISTMAS GUESTBOOK');
        for my $i (1..5) {
            push @rows, "     $gold\x12 $i \x92  $white$items[$i-1]", '';
        }
        push @rows, _center($cyan,'CHOOSE A PROGRAM WITH 1 TO 5');
        push @keys, 1 => 1, 2 => 2, 3 => 3, 4 => 6, 5 => 7, U => 9;
        $footer = 'U OPEN URL       Q QUIT';
    } elsif ($page==1) {
        push @rows, '', _center($gold,'***   HELLO, COMMODORE!   ***'), '',
            _center($white,'PERL BUILT THIS BASIC PROGRAM'),
            _center($white,'ON PETSGI.ORG.'), '',
            _center($cyan,'YOUR COMMODORE IS RUNNING IT'),
            _center($cyan,'DIRECTLY FROM MEMORY.');
    } elsif ($page==2) {
        push @rows, '', _center($white,'PETSGI.ORG  /  SERVER CLOCK'), '',
            _center($gold,strftime('%Y-%m-%d %H:%M:%S UTC',gmtime)), '',
            _center($cyan,'WAIT A FEW SECONDS, THEN PRESS R.'),
            _center($cyan,'A NEW PRG BRINGS THE LATEST TIME.');
    } elsif ($page<=5) {
        my @slides = (
            ['A PERL CGI BUILDS A PROGRAM', 'FOR YOUR COMMODORE.', '',
                'EACH SLIDE IS A NEW BASIC PRG.', 'THE C64 RUNS IT AT ADDRESS $0801.'],
            ['PRESSING A KEY CALLS THE LOADER.', 'IT ASKS PETSGI.ORG FOR A NEW PRG.', '',
                'THE ULTIMATE HANDLES TCP.', 'THE LOADER CHECKS THE PROGRAM', 'BEFORE REPLACING THIS SLIDE.'],
            ['PERL CAN READ A DATABASE AND', 'GENERATE A SCREEN FOR EACH MACHINE.', '',
                'TRY THE GUESTBOOK FROM THE MENU.', 'ONE POSTCARD CAN REACH A PET,', 'AN X16 AND YOUR COMMODORE.'],
        );
        push @rows, _center($gold,'CONFERENCE   '.($page-2).' / 3'), '',
            map { _center($white,$_) } @{$slides[$page-3]};
        push @keys, P => $page-1 if $page>3;
        push @keys, N => $page+1 if $page<5;
        $footer = join(' ', ($page>3?'P PREV':()), ($page<5?'N NEXT':()), 'R REFRESH','B MENU','Q QUIT');
    } else {
        my $latest = eval { _latest($page==6) };
        warn $@ if $@;
        push @rows, @{ $latest || [_center($gold,'LIST UNAVAILABLE. TRY R LATER.')] };
        push @rows, '', '', _center($white,'READ ONLY  /  USE PETSGI.PRG TO WRITE');
    }
    die "too many Ultimate PRG rows\n" if @rows > 19;
    push @rows, ('') x (19-@rows), _center($green,'POWERED BY PERL PETSGI'), '', _bar($gold,$footer);
    my $p = PETSGI::BASIC::Program->new(start=>0x0801);
    my $n = 10;
    for my $row (@rows) {
        my $visible = $row;
        $visible =~ s/[\x05\x12\x92\x93\x99\x9e\x9f]//g;
        die "invalid Ultimate PRG row\n" if length($visible)>39 || $visible =~ /[^\x20-\x21\x23-\x5f]/;
        $p->line($n,qq{PRINT"$row"});
        $n += 10;
    }
    # The resident loader owns ten jump-table entries starting at $4000.
    $p->line(500,'GETK$');
    $n = 510;
    while (@keys) {
        my ($k,$dest) = splice @keys,0,2;
        $p->line($n,sprintf('IFK$="%s"THENSYS%d',$k,16384+3*$dest));
        $n += 10;
    }
    $p->line($n,'GOTO500');
    my $prg = $p->prg;
    utf8::downgrade($prg,1) or die "invalid Ultimate PRG encoding\n";
    die "oversized Ultimate PRG\n" if length($prg)>4096;
    return $prg;
}

sub _browser {
    my ($target) = @_;
    my $url = "/uci/$target/prg";
    my $html = <<"HTML";
<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Run BASIC from memory | $machine{$target} | PETSGI</title><link rel="stylesheet" href="/assets/petsgi.css"></head><body>
<header class="site"><a class="wordmark" href="/">PETSGI</a><nav aria-label="Main">
<a href="/uci/">Ultimate networking</a><a href="/uci/$target/">Machine guide</a></nav></header>
<main><p class="kicker">$machine{$target} / Ultimate Command Interface</p>
<h1>Run BASIC from memory</h1><p class="lede">A Perl CGI generates each BASIC program. Your Commodore runs it from RAM.</p>
<div class="actions"><a class="button" download href="/downloads/ultimate/PETSGI-UCI.PRG">Download PETSGI-UCI.PRG</a></div>
<p>Enable Command Interface in the Ultimate settings. Start PETSGI-UCI.PRG on a trusted network.
Press <kbd>U</kbd> for a C64 Ultimate or <kbd>C</kbd> for a C64 with an Ultimate-II+.
Use 1 for Hello, 2 for the UTC clock and 3 for Conference. Press N or P to turn slides, R to refresh, B for the menu and Q to quit.</p>
<p>Choose 4 or 5 for a read-only view of the latest Santa letter or Guestbook postcard.
To write an entry, use <a href="/downloads/ultimate/PETSGI.PRG">PETSGI.PRG</a>.</p>
<h2>For developers</h2><p>The <a href="$url?p=0">menu PRG</a> and <a href="$url?p=2">clock PRG</a>
need the resident PETSGI-UCI loader for navigation. Try <kbd>L</kbd> at startup and enter <code>petsgi.org$url?p=2</code>.
The loader checks a restricted BASIC format.
Plain HTTP does not authenticate the server.</p>
<p>Powered by Perl PETSGI</p></main></body></html>
HTML
    return PETSGI::Response->bytes($html, content_type=>'text/html');
}

# Separate request grammar so existing Ultimate text and POST routes stay unchanged.
package PETSGI::App::UltimatePRG::Binding;
use strict;
use warnings;
use parent 'PETSGI::Binding::Ultimate';
use PETSGI::BrowserInfo qw(browser_request);

sub new {
    my ($class,%args) = @_;
    die "invalid Ultimate target\n" unless defined($args{target}) && exists $machine{$args{target}};
    return bless {target=>$args{target}}, $class;
}

sub request_from_cgi {
    my ($self,$cgi) = @_;
    my ($method,$query)=($cgi->method,$cgi->query);
    my $request = sub {
        return PETSGI::Request->new(method=>$method, binding=>'ultimate',
            target=>$self->{target}, resource=>'prg', operation=>shift, @_);
    };
    return $request->('METHOD_NOT_ALLOWED') unless $method eq 'GET' || $method eq 'HEAD';
    return $request->('BAD_REQUEST') if length($cgi->path_info) || length($ENV{HTTP_RANGE}//'');
    return $request->('BROWSER') if browser_request();
    return $request->('BAD_REQUEST') if length($query) && $query !~ /\Ap=[0-7]\z/;
    return $request->('READ',page=>length($query) ? substr($query,2) : 0);
}

sub encode_response {
    my $self = shift;
    my $wire = $self->SUPER::encode_response(@_);
    $wire->{headers}{'X-Content-Type-Options'} = 'nosniff';
    $wire->{headers}{'Content-Disposition'} = 'attachment; filename="PAGE.PRG"'
        if $wire->{status} == 200 && $wire->{content_type} eq 'application/octet-stream';
    return $wire;
}
1;
