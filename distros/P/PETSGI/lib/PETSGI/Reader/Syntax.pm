package PETSGI::Reader::Syntax;

use strict;
use warnings;

# A deliberately small display lexer, not a Perl parser or BASIC tokenizer.
# Its contract is to reproduce every input character with a semantic role.
# The renderer chooses the colors; unsupported forms remain printable text.
my %perl_keyword = map {$_ => 1} qw(use no package require my our local state sub return
    if elsif else unless while until for foreach do next last redo goto die warn
    print say open close read write split join map grep sort keys values exists
    defined delete undef ref bless eval qw q qq);
my %perl_api = map {$_ => 1} qw(get post put patch del any page text view call
    reader section preformatted deck_screen cursor_menu);
my %basic_keyword = map {$_ => 1} qw(PRINT LOAD SAVE LIST RUN END STOP REM
    GOTO GOSUB RETURN IF THEN ELSE FOR TO STEP NEXT INPUT GET READ DATA
    RESTORE DIM LET NEW CLR CONT POKE PEEK SYS OPEN CLOSE AND OR NOT
    CHR$ STR$ LEFT$ RIGHT$ MID$ LEN ASC VAL INT ABS SCREEN COLOR LOCATE
    BLOAD VLOAD);
sub _append {
    my ($runs, $role, $text) = @_;
    return unless length $text;
    if (@$runs && $runs->[-1][0] eq $role) {
        $runs->[-1][1] .= $text;
    } else {
        push @$runs, [$role, $text];
    }
}

sub highlight {
    my ($language, $text) = @_;
    return [['text', $text]] unless defined $language && $language =~ /\A(?:perl|basic)\z/;
    my @runs;
    pos($text) = 0;
    while (pos($text) < length($text)) {
        my ($role, $token);
        if ($language eq 'perl') {
            if ($text =~ /\G(\#.*)/gc) { ($role,$token) = ('comment',$1) }
            elsif ($text =~ /\G('(?:\\.|[^'\\])*'|"(?:\\.|[^"\\])*")/gc) { ($role,$token) = ('string',$1) }
            elsif ($text =~ /\G([\$\@%][A-Za-z_]\w*(?:::\w+)*)/gc) { ($role,$token) = ('variable',$1) }
            elsif ($text =~ /\G([A-Za-z_]\w*(?:::\w+)*)/gc) {
                $token = $1;
                $role = $perl_keyword{$token} ? 'keyword' : ($perl_api{$token} || $token =~ /::/ ? 'name' : 'text');
            }
        } else {
            if ($text =~ /\G("(?:[^"]*)"|".*\z)/gc) { ($role,$token) = ('string',$1) }
            elsif ($text =~ /\G(REM\b.*)/igc) { ($role,$token) = ('comment',$1) }
            elsif ($text =~ /\G([A-Za-z][A-Za-z0-9]*[\$%]?)/gc) {
                $token = $1;
                $role = $basic_keyword{uc($token)} ? 'keyword' : 'variable';
            }
        }
        if (!defined $token && $text =~ /\G(\d+(?:\.\d+)?)/gc) { ($role,$token) = ('number',$1) }
        if (!defined $token && $text =~ /\G(\s+|.)/gcs) { ($role,$token) = ('text',$1) }
        _append(\@runs, $role, $token);
    }
    return \@runs;
}

# Wrap without losing the role of text that spans a display row.
sub wrap {
    my ($runs, $width) = @_;
    die "invalid highlight width\n" unless $width && $width > 0;
    my (@rows, @row);
    my $used = 0;
    for my $run (@$runs) {
        my ($role, $text) = @$run;
        while (length $text) {
            my $space = $width - $used;
            my $part = substr($text, 0, $space, '');
            _append(\@row, $role, $part);
            $used += length $part;
            if ($used == $width) {
                push @rows, [@row];
                @row = ();
                $used = 0;
            }
        }
    }
    push @rows, [@row] if @row || !@rows;
    return \@rows;
}

1;
