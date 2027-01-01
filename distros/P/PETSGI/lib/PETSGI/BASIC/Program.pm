package PETSGI::BASIC::Program;

use strict;
use warnings;

use Util::H2O::More qw(baptise);

my %TOKEN = (
    'END'     => 0x80, 'FOR'    => 0x81, 'NEXT'   => 0x82,
    'DATA'    => 0x83, 'INPUT#' => 0x84, 'INPUT'  => 0x85,
    'DIM'     => 0x86, 'READ'   => 0x87, 'LET'    => 0x88,
    'GOTO'    => 0x89, 'RUN'    => 0x8A, 'IF'     => 0x8B,
    'RESTORE' => 0x8C, 'GOSUB'  => 0x8D, 'RETURN' => 0x8E,
    'REM'     => 0x8F, 'STOP'   => 0x90, 'ON'     => 0x91,
    'WAIT'    => 0x92, 'LOAD'   => 0x93, 'SAVE'   => 0x94,
    'VERIFY'  => 0x95, 'DEF'    => 0x96, 'POKE'   => 0x97,
    'PRINT#'  => 0x98, 'PRINT'  => 0x99, 'CONT'   => 0x9A,
    'LIST'    => 0x9B, 'CLR'    => 0x9C, 'CMD'    => 0x9D,
    'SYS'     => 0x9E, 'OPEN'   => 0x9F, 'CLOSE'  => 0xA0,
    'GET'     => 0xA1, 'NEW'    => 0xA2, 'TAB('   => 0xA3,
    'TO'      => 0xA4, 'FN'     => 0xA5, 'SPC('   => 0xA6,
    'THEN'    => 0xA7, 'NOT'    => 0xA8, 'STEP'   => 0xA9,
    '+'       => 0xAA, '-'      => 0xAB, '*'      => 0xAC,
    '/'       => 0xAD, '^'      => 0xAE, 'AND'    => 0xAF,
    'OR'      => 0xB0, '>'      => 0xB1, '='      => 0xB2,
    '<'       => 0xB3, 'SGN'    => 0xB4, 'INT'    => 0xB5,
    'ABS'     => 0xB6, 'USR'    => 0xB7, 'FRE'    => 0xB8,
    'POS'     => 0xB9, 'SQR'    => 0xBA, 'RND'    => 0xBB,
    'LOG'     => 0xBC, 'EXP'    => 0xBD, 'COS'    => 0xBE,
    'SIN'     => 0xBF, 'TAN'    => 0xC0, 'ATN'    => 0xC1,
    'PEEK'    => 0xC2, 'LEN'    => 0xC3, 'STR$'   => 0xC4,
    'VAL'     => 0xC5, 'ASC'    => 0xC6, 'CHR$'   => 0xC7,
    'LEFT$'   => 0xC8, 'RIGHT$' => 0xC9, 'MID$'   => 0xCA,
    'GO'      => 0xCB,
);
my @KEYWORDS = sort { length($b) <=> length($a) } keys %TOKEN;

# BASIC 7 token values, checked against VICE petcat -w70. Only the
# explicitly selected dialect uses these tokens; legacy bytes stay stable.
my %V7 = (%TOKEN, map { my ($key,$hex)=split /=/; ($key,pack('H*',$hex)) }
    qw(RGR=cc RCLR=cd JOY=cf RDOT=d0 DEC=d1 HEX$=d2 ERR$=d3 INSTR=d4
       ELSE=d5 RESUME=d6 TRAP=d7 TRON=d8 TROFF=d9 SOUND=da VOL=db AUTO=dc
       PUDEF=dd GRAPHIC=de PAINT=df CHAR=e0 BOX=e1 CIRCLE=e2 GSHAPE=e3
       SSHAPE=e4 DRAW=e5 LOCATE=e6 COLOR=e7 SCNCLR=e8 SCALE=e9 HELP=ea
       DO=eb LOOP=ec EXIT=ed DIRECTORY=ee DSAVE=ef DLOAD=f0 HEADER=f1
       SCRATCH=f2 COLLECT=f3 COPY=f4 RENAME=f5 BACKUP=f6 DELETE=f7
       RENUMBER=f8 KEY=f9 MONITOR=fa USING=fb UNTIL=fc WHILE=fd
       BANK=fe02 FILTER=fe03 PLAY=fe04 TEMPO=fe05 MOVSPR=fe06 SPRITE=fe07
       SPRCOLOR=fe08 RREG=fe09 ENVELOPE=fe0a SLEEP=fe0b CATALOG=fe0c
       DOPEN=fe0d APPEND=fe0e DCLOSE=fe0f BSAVE=fe10 BLOAD=fe11 RECORD=fe12
       CONCAT=fe13 DVERIFY=fe14 DCLEAR=fe15 SPRSAV=fe16 COLLISION=fe17
       BEGIN=fe18 BEND=fe19 WINDOW=fe1a BOOT=fe1b WIDTH=fe1c SPRDEF=fe1d
       QUIT=fe1e STASH=fe1f FETCH=fe21 SWAP=fe23 OFF=fe24 FAST=fe25 SLOW=fe26
       POT=ce02 BUMP=ce03 PEN=ce04 RSPPOS=ce05 RSPRITE=ce06 RSPCOLOR=ce07
       XOR=ce08 RWINDOW=ce09 POINTER=ce0a GETKEY=a1f9));
$V7{$_}=chr $TOKEN{$_} for keys %TOKEN;
my @V7_KEYWORDS=sort {length($b)<=>length($a) || $a cmp $b} keys %V7;

sub new {
    my ($class, %args) = @_;
    my $dialect=$args{dialect} // "common";
    die "unsupported BASIC dialect\n" unless $dialect eq "common" || $dialect eq "basic7";
    my %self = (
        dialect => $dialect,
        start => defined $args{start} ? 0 + $args{start} : ($dialect eq "basic7" ? 0x1c01 : 0x0401),
        _program_lines => [],
    );
    return baptise \%self, $class, qw(start _program_lines dialect);
}

# No arguments: existing accessor. An array reference retains the previous
# setter's behavior; a scalar BASIC listing appends a validated block.
sub lines {
    my ($self, @args) = @_;
    return $self->_program_lines unless @args;
    die "lines expects one BASIC source string or array reference\n" unless @args == 1;
    my ($source) = @args;
    return $self->_program_lines($source) if ref($source) eq 'ARRAY';
    die "lines expects BASIC source text\n" if !defined($source) || ref($source);
    $source =~ s/\r\n/\n/g;
    my %seen = map { (0 + $_->[0]) => 1 } @{ $self->_program_lines };
    my @pending;
    my $row = 0;
    for my $record (split /\n/, $source, -1) {
        ++$row;
        next if $record =~ /\A[ \t]*\z/;
        die "invalid BASIC source at row $row: expected numbered line\n"
            unless $record =~ /\A[ \t]*([0-9]+)[ \t]([^\r\x00]*)\z/;
        my ($number, $text) = ($1, $2);
        die "invalid BASIC line number at row $row: $number\n"
            if $number > 63999;
        $number = 0 + $number;
        die "duplicate BASIC line number: $number (source row $row)\n"
            if $seen{$number}++;
        push @pending, [$number, $text];
    }
    # Parse the entire block before mutating the program; use the same
    # insertion/tokenization path as individually generated lines.
    $self->line(@$_) for @pending;
    return $self;
}

sub line {
    my ($self, $number, $text) = @_;
    die "invalid BASIC line number\n"
        unless defined $number && $number =~ /\A\d+\z/ && $number <= 63999;
    die "duplicate BASIC line number: $number\n"
        if grep { $_->[0] == $number } @{ $self->lines };
    push @{ $self->lines }, [0 + $number, defined $text ? $text : ''];
    return $self;
}

sub clear_screen {
    my ($self, $number) = @_;
    return $self->line($number, 'PRINT CHR$(147)');
}

sub print_line {
    my ($self, $number, $text, $stay) = @_;
    $text = '' unless defined $text;
    my $expression = join ';', map { $_ eq '"' ? 'CHR$(34)' : qq{"$_"} }
        split /(")/, $text, -1;
    return $self->line($number, 'PRINT ' . ($expression || '""') . ($stay ? ';' : ''));
}

sub source {
    my ($self) = @_;
    return join '', map { $_->[0] . ' ' . $_->[1] . "\n" }
        sort { $a->[0] <=> $b->[0] } @{ $self->lines };
}

sub _tokenize {
    my ($self, $text) = @_;
    return $self->_tokenize_v7($text) if $self->dialect eq 'basic7';
    my $out = '';
    my $quoted = 0;
    my $rem = 0;
    my $i = 0;

    while ($i < length $text) {
        my $ch = substr($text, $i, 1);
        if ($ch eq '"') {
            $quoted = !$quoted;
            $out .= $ch;
            $i++;
            next;
        }

        if (!$quoted && !$rem) {
            my $rest = substr($text, $i);
            my $matched;
            for my $keyword (@KEYWORDS) {
                next unless index(uc($rest), $keyword) == 0;
                $out .= chr $TOKEN{$keyword};
                $i += length $keyword;
                $rem = 1 if $keyword eq 'REM';
                $matched = 1;
                last;
            }
            next if $matched;
        }

        $out .= $ch;
        $i++;
    }

    return $out;
}

# DATA is literal up to an unquoted colon; REM is literal to end of
# line. BASIC 7 extended tokens are one or two bytes. Source uses the
# same PETSCII-oriented uppercase convention as the common compiler.
sub _tokenize_v7 {
    my ($self,$text)=@_;
    my ($out,$quoted,$data)=('',0,0);
    while (length $text) {
        my $ch=substr($text,0,1);
        if ($ch eq '"') { $quoted=!$quoted }
        elsif (!$quoted && $data && $ch eq ':') {$data=0}
        elsif (!$quoted && !$data) {
            my ($key)=grep {index(uc($text),$_)==0} @V7_KEYWORDS;
            if (defined $key) {
                $out.=$V7{$key};
                substr($text,0,length($key),'');
                return $out.$text if $key eq 'REM';
                $data=1 if $key eq 'DATA';
                next;
            }
        }
        $out.=substr($text,0,1,'');
    }
    return $out;
}

sub prg {
    my ($self) = @_;
    my @lines = sort { $a->[0] <=> $b->[0] } @{ $self->lines };
    my $address = $self->start;
    my $body = '';

    for my $line (@lines) {
        my ($number, $text) = @$line;
        my $tokens = $self->_tokenize($text);
        my $record_length = 2 + 2 + length($tokens) + 1;
        my $next = $address + $record_length;
        $body .= pack('v', $next) . pack('v', $number) . $tokens . "\0";
        $address = $next;
    }

    return pack('v', $self->start) . $body . "\0\0";
}

1;
