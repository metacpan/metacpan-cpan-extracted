package Text::Visible;

use v5.26;
use warnings;
use utf8;

our $VERSION = "0.01";

use List::Util qw(pairmap);
use charnames ':loose';

##
## name => [ default kind, character, { kind => string } ]
##
my @TABLE = (
    nul    => [ 'm', "\x00", { s => "\x{2400}",      # ␀ SYMBOL FOR NULL
			       m => "\x{2205}" } ],  # ∅ EMPTY SET
    soh    => [ 's', "\x01", { s => "\x{2401}" } ],  # ␁ SYMBOL FOR START OF HEADING
    stx    => [ 's', "\x02", { s => "\x{2402}" } ],  # ␂ SYMBOL FOR START OF TEXT
    etx    => [ 's', "\x03", { s => "\x{2403}" } ],  # ␃ SYMBOL FOR END OF TEXT
    eot    => [ 's', "\x04", { s => "\x{2404}" } ],  # ␄ SYMBOL FOR END OF TRANSMISSION
    enq    => [ 's', "\x05", { s => "\x{2405}" } ],  # ␅ SYMBOL FOR ENQUIRY
    ack    => [ 's', "\x06", { s => "\x{2406}" } ],  # ␆ SYMBOL FOR ACKNOWLEDGE
    bel    => [ 's', "\x07", { s => "\x{2407}",      # ␇ SYMBOL FOR BELL
			       m => "\x{237E}" } ],  # ⍾ BELL SYMBOL
    bs     => [ 's', "\x08", { s => "\x{2408}" } ],  # ␈ SYMBOL FOR BACKSPACE
    ht     => [ 't', "\x09", { s => "\x{2409}" } ],  # ␉ SYMBOL FOR HORIZONTAL TABULATION
    nl     => [ 'm', "\x0a", { s => "\x{240A}",      # ␊ SYMBOL FOR LINE FEED
			       m => "\x{23CE}" } ],  # ⏎ RETURN SYMBOL
    vt     => [ 's', "\x0b", { s => "\x{240B}" } ],  # ␋ SYMBOL FOR VERTICAL TABULATION
    np     => [ 'm', "\x0c", { s => "\x{240C}",      # ␌ SYMBOL FOR FORM FEED
			       m => "\x{2398}" } ],  # ⎘ NEXT PAGE
    cr     => [ 's', "\x0d", { s => "\x{240D}" } ],  # ␍ SYMBOL FOR CARRIAGE RETURN
    so     => [ 's', "\x0e", { s => "\x{240E}" } ],  # ␎ SYMBOL FOR SHIFT OUT
    si     => [ 's', "\x0f", { s => "\x{240F}" } ],  # ␏ SYMBOL FOR SHIFT IN
    dle    => [ 's', "\x10", { s => "\x{2410}" } ],  # ␐ SYMBOL FOR DATA LINK ESCAPE
    dc1    => [ 's', "\x11", { s => "\x{2411}" } ],  # ␑ SYMBOL FOR DEVICE CONTROL ONE
    dc2    => [ 's', "\x12", { s => "\x{2412}" } ],  # ␒ SYMBOL FOR DEVICE CONTROL TWO
    dc3    => [ 's', "\x13", { s => "\x{2413}" } ],  # ␓ SYMBOL FOR DEVICE CONTROL THREE
    dc4    => [ 's', "\x14", { s => "\x{2414}" } ],  # ␔ SYMBOL FOR DEVICE CONTROL FOUR
    nak    => [ 's', "\x15", { s => "\x{2415}" } ],  # ␕ SYMBOL FOR NEGATIVE ACKNOWLEDGE
    syn    => [ 's', "\x16", { s => "\x{2416}" } ],  # ␖ SYMBOL FOR SYNCHRONOUS IDLE
    etb    => [ 's', "\x17", { s => "\x{2417}" } ],  # ␗ SYMBOL FOR END OF TRANSMISSION BLOCK
    can    => [ 's', "\x18", { s => "\x{2418}" } ],  # ␘ SYMBOL FOR CANCEL
    em     => [ 's', "\x19", { s => "\x{2419}" } ],  # ␙ SYMBOL FOR END OF MEDIUM
    sub    => [ 's', "\x1a", { s => "\x{241A}" } ],  # ␚ SYMBOL FOR SUBSTITUTE
    esc    => [ '0', "\x1b", { s => "\x{241B}",      # ␛ SYMBOL FOR ESCAPE
			       m => "\x{21B0}" } ],  # ↰ UPWARDS ARROW WITH TIP LEFTWARDS
    fs     => [ 's', "\x1c", { s => "\x{241C}" } ],  # ␜ SYMBOL FOR FILE SEPARATOR
    gs     => [ 's', "\x1d", { s => "\x{241D}" } ],  # ␝ SYMBOL FOR GROUP SEPARATOR
    rs     => [ 's', "\x1e", { s => "\x{241E}" } ],  # ␞ SYMBOL FOR RECORD SEPARATOR
    us     => [ 's', "\x1f", { s => "\x{241F}" } ],  # ␟ SYMBOL FOR UNIT SEPARATOR
    sp     => [ 'm', "\x20", { s => "\x{2420}",      # ␠ SYMBOL FOR SPACE
			       m => "\x{00B7}" } ],  # · MIDDLE DOT
    del    => [ 'm', "\x7f", { s => "\x{2421}",      # ␡ SYMBOL FOR DELETE
			       m => "\x{232B}" } ],  # ⌫ ERASE TO THE LEFT
    nbsp   => [ 's', "\x{00A0}", { s => "\x{237D}" } ], # ⍽ SHOULDERED OPEN BOX
    nnbsp  => [ 's', "\x{202F}", { s => "\x{237D}" } ], #   for NARROW NO-BREAK SPACE
    ensp   => [ 's', "\x{2002}", { s => "\x{237D}" } ], #   for EN SPACE
    emsp   => [ 's', "\x{2003}", { s => "\x{237D}" } ], #   for EM SPACE
    thinsp => [ 's', "\x{2009}", { s => "\x{237D}" } ], #   for THIN SPACE
    hairsp => [ 's', "\x{200A}", { s => "\x{237D}" } ], #   for HAIR SPACE
    zwsp   => [ 's', "\x{200B}", { s => "\x{237D}" } ], #   for ZERO WIDTH SPACE
    fwsp   => [ 's', "\x{3000}", { s => "\x{303C}" } ], # 〼 MASU MARK
);

my %ESCAPE = (
    "\t" => '\t', "\n" => '\n', "\r" => '\r', "\f" => '\f',
    "\b" => '\b', "\a" => '\a', "\e" => '\e',
);

sub _escape {
    my $code = shift;
    $ESCAPE{$code} // sprintf(ord($code) > 0xff ? '\x{%x}' : '\x%02x', ord $code);
}

sub _entry {
    my %e = @_;
    $e{e} //= _escape($e{code});
    \%e;
}

our %TABLE = pairmap {
    my($default, $code, $kinds) = @$b;
    $a => _entry(%$kinds, code => $code, default => $default);
} @TABLE;

sub _copy { +{ pairmap { $a => { %$b } } %{+shift} } }

sub new {
    my $class = shift;
    my %opt = @_;
    bless {
	table => _copy($opt{table} // \%TABLE),
	alias => {},
    }, $class;
}

sub names { sort keys %{$_[0]{table}} }

sub table { %{ _copy($_[0]{table}) } }

sub define {
    my($obj, $name, $fields) = @_;
    my %new = (%{ $obj->{table}{$name} // {} }, %$fields);
    delete $new{e} if exists $fields->{code} and not exists $fields->{e};
    $new{default} //= 's';
    defined $new{code} or die "$name: no code\n";
    $obj->{table}{$name} = _entry(%new);
    $obj->_changed;
}

sub undefine {
    my($obj, $name) = @_;
    delete $obj->{table}{$name};
    $obj->_changed;
}

sub alias {
    my($obj, $alias, $name) = @_;
    $obj->{alias}{$alias} = $name;
    $obj;
}

sub kind_of {
    my($obj, $name, $kind) = @_;
    my $e = $obj->{table}{$name} // die "$name: unknown name\n";
    $e->{$kind} // $e->{$e->{default} || 's'} // $e->{s};
}

sub _changed {
    my $obj = shift;
    delete $obj->{cache};
    $obj;
}

##
## Settings
##

sub _resolve {
    my($obj, $name) = @_;
    my $real = $obj->{alias}{$name} // $name;
    exists $obj->{table}{$real} or die "$name: unknown name\n";
    $real;
}

sub setting {
    my($obj, $name) = @_;
    my $real = $obj->_resolve($name);
    $obj->{set}{$real} // $obj->{table}{$real}{default};
}

sub set {
    my $obj = shift;
    @_ % 2 and die "set: odd number of arguments\n";
    while (my($name, $value) = splice @_, 0, 2) {
	# a Unicode name, as the --NAME options of cat-v take it
	if (length $value > 1 and defined(my $c = charnames::string_vianame($value))) {
	    $value = $c;
	}
	$obj->{set}{ $obj->_resolve($name) } = $value;
    }
    $obj->_changed;
}

sub load_params {
    my $obj = shift;
    my @param = map {
	my $p = $_;
	$p = "all=$p" if $p !~ /^[\w*?]+=/;
	$p =~ s{ (?<![\w*?]) all (?==) }{ join '=', $obj->names }xger;
    } @_;
    tie my %hash, 'Text::Visible::Settings', $obj;
    require Getopt::EX::LabeledParam;
    local $SIG{__WARN__} = sub { die $_[0] };
    Getopt::EX::LabeledParam
	->new(HASH => \%hash, NEWLABEL => 0)
	->load_params(@param);
    $obj->_changed;
}

sub reset {
    my $obj = shift;
    $obj->{set} = { map { $_ => 0 } $obj->names };
    $obj->{repeat} = [];
    $obj->_changed;
}

sub repeat {
    my $obj = shift;
    return @{ $obj->{repeat} // [] } if not @_;
    $obj->{repeat} = [ map { $obj->_resolve($_) } @_ ];
    $obj->_changed;
}

sub escape_backslash {
    my $obj = shift;
    $obj->{escape_backslash} = shift;
    $obj->_changed;
}

sub colorize {
    my $obj = shift;
    $obj->{colorize} = shift;
    $obj;
}

##
## Conversion
##


sub _shown {
    my($obj, $name, $value) = @_;
    my $code = $obj->{table}{$name}{code};
    return undef if $value eq '' or $value eq '0';
    if ($value eq '1') {
	$value = $obj->{table}{$name}{default};
	$value = 's' if $value eq '0';
    }
    if ($value =~ /^[a-z\d]$/i) {
	return undef if $value eq 't' and $name eq 'ht';
	if ($value eq 'c') {
	    return $code =~ /^[\x00-\x1f]$/ ? '^' . chr(ord($code) + 64) : undef;
	}
	return $obj->kind_of($name, $value);
    }
    $value;
}

sub _cache {
    my $obj = shift;
    $obj->{cache} //= do {
	my %map;
	for my $name ($obj->names) {
	    my $shown = $obj->_shown($name, $obj->setting($name)) // next;
	    $map{ $obj->{table}{$name}{code} } = $shown;
	}
	$map{"\\"} = "\\\\" if $obj->{escape_backslash};
	my %repeat = map { $obj->{table}{$_}{code} => 1 }
		     grep { exists $obj->{table}{$_} } $obj->repeat;
	my $re = %map ? do {
	    my $chars = join '', sort keys %map;
	    qr/[\Q$chars\E]/;
	} : qr/(*F)/;
	{ map => \%map, repeat => \%repeat, regex => $re };
    };
}

sub map   { %{ $_[0]->_cache->{map} } }
sub regex { $_[0]->_cache->{regex} }

##
## Tabs
##

use Text::ANSI::Fold qw($reset_re $erase_re);
my $end_re = qr{ $reset_re | $erase_re }x;

our $TABSTYLE = 'needle';
our $TABSTOP  = 8;

sub tabstyles { sort keys %Text::ANSI::Fold::TABSTYLE }

sub _tab {
    my($obj, $name, $value) = @_;
    if ($name =~ /^tab(?:head|space)$/ and length $value > 1) {
	$value = charnames::string_vianame($value)
	    // die "$value: invalid name\n";
    }
    $obj->{tab}{$name} = $value;
    delete $obj->{fold};
    $obj;
}

sub tabstyle {
    my($obj, $style) = @_;
    exists $Text::ANSI::Fold::TABSTYLE{$style}
	or die "$style: unknown tab style\n";
    $obj->_tab(tabstyle => $style);
}
sub tabstop  { $_[0]->_tab(tabstop  => $_[1]) }
sub tabhead  { $_[0]->_tab(tabhead  => $_[1]) }
sub tabspace { $_[0]->_tab(tabspace => $_[1]) }

sub _expand_tabs {
    my $obj = shift;
    my $v = $obj->setting('ht') // return 0;
    $v eq 't' or ($v eq '1' and $obj->{table}{ht}{default} eq 't');
}

sub _fold {
    my $obj = shift;
    $obj->{fold} //= do {
	my %tab = %{ $obj->{tab} // {} };
	# a tab style first: tabhead and tabspace override it
	Text::ANSI::Fold->new(
	    width => -1, expand => 1,
	    tabstyle => $tab{tabstyle} // $TABSTYLE,
	    tabstop  => $tab{tabstop}  // $TABSTOP,
	)->configure(
	    map { defined $tab{$_} ? ($_ => $tab{$_}) : () } qw(tabhead tabspace)
	);
    };
}

##
## Characters are replaced first and tabs expanded after, so that the
## symbols are counted in the width, and the spaces of a tab style are
## not replaced.
##
sub convert {
    my($obj, $text) = @_;
    my $c = $obj->_cache;
    my($map, $repeat, $re) = @$c{qw(map repeat regex)};
    my $color = $obj->{colorize};
    $text =~ s{($re)}{
	my $s = $map->{$1};
	($color ? $color->($s) : $s) . ($repeat->{$1} ? $1 : '');
    }ge;
    if (exists $obj->{table}{ht} and $obj->_expand_tabs and $text =~ /\t/) {
	# as Text::ANSI::Tabs::expand does, with a fold object of our own
	my $fold = $obj->_fold;
	$text =~ s{^ (?>.*\t) (?: [^\e\n]* $end_re+ )? }{
	    join q(), $fold->text(${^MATCH})->chops();
	}xmgpe;
    }
    $text;
}

##
## A hash given to Getopt::EX::LabeledParam: aliases are resolved
## when stored, and are not in the keys, so that a wildcard does not
## take them.
##
package Text::Visible::Settings {
    sub TIEHASH  { my($class, $v) = @_; bless { v => $v }, $class }
    sub FETCH    { $_[0]{v}->setting($_[1]) }
    sub STORE    { my($s, $k, $val) = @_; $s->{v}{set}{ $s->{v}->_resolve($k) } = $val }
    sub EXISTS   { my($s, $k) = @_; exists $s->{v}{table}{ $s->{v}{alias}{$k} // $k } }
    sub FIRSTKEY { my $s = shift; $s->{keys} = [ $s->{v}->names ]; shift @{$s->{keys}} }
    sub NEXTKEY  { shift @{$_[0]{keys}} }
}

1;

__END__

=encoding utf-8

=head1 NAME

Text::Visible - visible symbols for invisible characters

=head1 SYNOPSIS

    use Text::Visible;

    my $v = Text::Visible->new;          # the defaults of the table
    $v->set(ht => 1, sp => 'm');         # name => value
    $v->load_params('ht=1,sp=1', 'nl=s');  # strings of --visible options
    $v->repeat(qw(nl np));               # keep the character after its symbol
    print $v->convert($text);

    my %map = $v->map;                   # character => string shown
    my $re  = $v->regex;                 # class of the characters in %map

    $v->define(nbsp => { s => "\x{2423}" });   # change the table
    $v->alias(idesp => 'fwsp');                # another name

=head1 VERSION

Version 0.01

=head1 DESCRIPTION

B<Text::Visible> shows invisible characters, control characters and
special spaces, as visible symbols.  It holds the table of the
characters and the symbols, reads a specification of what to show and
how, and converts text.  It is used by B<cat-v> and B<cdif>, so that a
character looks the same in both.

A symbol takes as many columns as the character it stands for: the
ideographic space (U+3000, two columns) is shown as C<〼> (MASU MARK,
two columns), and a tab is expanded to the next tab stop with a tab
style.  Zero width space is the exception, shown in one column.

=head1 CHARACTERS

    NAME    CODE      s  m  DEFAULT
    nul     \x00      ␀  ∅  m
    soh     \x01      ␁     s
    ...     ...       ...   s        (all C0 controls, as cat-v)
    bel     \x07      ␇  ⍾  s
    ht      \x09      ␉     t        (expanded with a tab style)
    nl      \x0a      ␊  ⏎  m
    np      \x0c      ␌  ⎘  m
    esc     \x1b      ␛  ↰  0
    sp      \x20      ␠  ·  m
    del     \x7f      ␡  ⌫  m
    nbsp    \x{a0}    ⍽     s
    nnbsp   \x{202f}  ⍽     s
    ensp    \x{2002}  ⍽     s
    emsp    \x{2003}  ⍽     s
    thinsp  \x{2009}  ⍽     s
    hairsp  \x{200a}  ⍽     s
    zwsp    \x{200b}  ⍽     s
    fwsp    \x{3000}  〼    s

Every character also has the kind C<e>, its escape form (C<\t>,
C<\x01>, C<\x{3000}>).  Use the B<table> method for the whole table.

=head1 VALUES

A value given to a name by B<set> is one of these.

=over 4

=item C<0>

Not converted.

=item C<1>

The default kind of the character; C<s> when the default is C<0>.

=item C<s>, C<m>, C<e>, and other letters or digits

That kind of symbol; a kind the character does not have falls back to
its default kind, then to C<s>.

=item C<c>

C<^X> form for C0 controls; other characters are not converted.

=item C<t>

For C<ht>, expand tabs with the tab style.

=item a Unicode name

Given to B<set>, a string of two or more characters that is the name
of a Unicode character, such as C<OPEN BOX>, gives that character.

=item any other string

Shown as it is.

=back

=head1 METHODS

=over 4

=item B<new>(I<table> => I<\%table>)

Make an object with its own copy of the table of the module, or of the
table given.  Changes made by an object are not seen by others, nor by
the module.

=item B<set>(I<name> => I<value>, ...)

Set values.  A value of two or more characters that is the name of a
Unicode character (loosely matched: C<open box>) gives that character.
An unknown name is an error.

=item B<load_params>(I<string>, ...)

Set values by strings of the form of L<Getopt::EX::LabeledParam>, as
given to a C<--visible> option: C<ht=1,sp=1>, C<ht=sp=1>, C<*=0>.
C<all> stands for every name, and a string without a name is for all
of them: C<load_params('s', 'm')> sets all to C<s>, then to C<m>.  An
unknown name is an error.  Unicode names are not read here, as
the C<-c> option of B<cat-v> does not read them.

=item B<setting>(I<name>)

The current value of a name.

=item B<reset>

Set every name to C<0> and clear the repeat list.

=item B<repeat>(I<name>, ...)

Put the character itself after its symbol, for the names given, so
that C<nl> still ends a line.  Without arguments, returns the list.

=item B<escape_backslash>(I<bool>)

Show a backslash as C<\\>, for the C<e> kind.

=item B<colorize>(I<code>)

A function called with each symbol shown, returning the string to
show in its place.

=item B<tabstyle>(I<name>), B<tabstop>(I<n>), B<tabhead>(I<char>), B<tabspace>(I<char>)

The tab style (default C<needle>) and tab stop (default 8) used to
expand tabs, and the characters that override the style.  A string of
two or more characters is a Unicode name.  See L<Text::ANSI::Fold>.

=item B<tabstyles>

Names of the tab styles (a function).

=item B<convert>(I<text>)

Return the text converted: characters replaced, then tabs expanded,
if C<ht> is C<t> or C<1>, so that the symbols are counted in the width.

=item B<map>, B<regex>

The characters converted and what they are shown as, and a pattern of
these characters, for a program that converts the text itself.  Tabs
that are expanded are not included.

=item B<names>, B<table>

The names of the characters, and a copy of the table: name =E<gt> {
code, default, s, m, e, ... }.

=item B<define>(I<name> =E<gt> I<\%fields>), B<undefine>(I<name>)

Add a character, or change the fields given of one; remove one.

=item B<alias>(I<alias> =E<gt> I<name>)

Make another name for a character.  An alias is not in B<names>, nor
taken by C<all> or a wildcard.

=item B<kind_of>(I<name>, I<kind>)

The symbol of a kind for a name.

=back

=head1 SEE ALSO

L<App::cat::v>, L<App::sdif>, L<Text::ANSI::Fold>,
L<Getopt::EX::LabeledParam>

=head1 AUTHOR

Kazumasa Utashiro

=head1 LICENSE

Copyright ©︎ 2026 Kazumasa Utashiro.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

=cut
