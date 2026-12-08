package Proc::ShellSpawn::Programs;
# echo, printf, test and [ (and true, false) as GNU coreutils 9.4 does them, inside the Perl process (X21; the user,
# 2026-11-08).  The subset runs them as programs, and their behaviour is part of the subset's meaning
# (large-subset-state.md, section 2), so these follow coreutils, not the shells' builtins; POSIX.1-2024 first (D7).
# Each function takes (ARGV, ENV, OPT) and returns (STDOUT, STDERR, STATUS, ORDER): the POD at the end describes them, and
# only it.
# Differences known (doc/pspawn-known-issues.md, X21): --help and --version print a short text (echo's are operands: D7);
# printf's floating conversions use Perl's double (coreutils: long double); %q follows gnulib's fixed rule (decision IP2).
# Integers go through Perl's own sprintf, so a perl with 64-bit integers is assumed (ivsize 8: Strawberry, Linux).
# POSIX.1-2024 (D7): [XCU u] as specified; [XCU u unspec|impl-def: RULE] RULE decides; [not POSIX: who]; [≠POSIX XCU u] departs
use strict; use warnings;
use POSIX (); use File::Spec ();   # (Math::BigInt: loaded when a number needs it, X89; big)
our $VERSION = '0.16';

my ($IMAX, $IMIN, $UMAX);   # intmax_t's and uintmax_t's limits, as Math::BigInt (big)
sub big {   # Math::BigInt->new(@_), with the module and the limits above loaded at first use (X89, post-0.14: loading them
  # took 20 ms of the first command run inside Perl, also when no number needed them)
  unless ($UMAX) { require Math::BigInt; $IMAX = Math::BigInt->new('9223372036854775807'); $IMIN = -$IMAX - 1;
                   $UMAX = Math::BigInt->new('18446744073709551615') }
  @_ ? Math::BigInt->new(@_) : undef }
my %CESC = ("\a" => 'a', "\b" => 'b', "\f" => 'f', "\n" => 'n', "\r" => 'r', "\t" => 't', "\013" => 'v');
my $UTF8 = qr/[\xc2-\xdf][\x80-\xbf]|\xe0[\xa0-\xbf][\x80-\xbf]|[\xe1-\xec\xee\xef][\x80-\xbf]{2}|\xed[\x80-\x9f][\x80-\xbf]
             |\xf0[\x90-\xbf][\x80-\xbf]{2}|[\xf1-\xf3][\x80-\xbf]{3}|\xf4[\x80-\x8f][\x80-\xbf]{2}/x;   # one valid character
sub utf8_locale { my ($env, @cat) = @_; (grep $_, map $env->{$_}, 'LC_ALL', @cat, 'LANG')[0] // '' }
sub is_utf8 { utf8_locale(@_) =~ /utf-?8/i }
sub printable { my ($c, $u) = @_;   # a character (one byte, or a valid UTF-8 sequence in a UTF-8 locale)
  return $c =~ /\A[\x20-\x7e]\z/ if length $c == 1; return 0 unless $u; utf8::decode($c); $c =~ /\A\p{Print}\z/ }
sub chars { my ($s, $u) = @_; $u ? $s =~ /$UTF8|./gs : split //, $s }
sub c_esc { my ($s, $t) = @_;   # bytes that cannot be printed: each as C's escape from the table %$t, else in octal
  join '', map $t->{$_} ? "\\$t->{$_}" : sprintf('\\%03o', ord), split //, $s }

# "The same file?" is Proc::ShellSpawn's files_eq (the user, 2026-11-14: who uses whom decides the place), loaded only
# when test -ef or pwd -L asks: everything else here runs without that module
sub files_eq { require Proc::ShellSpawn; Proc::ShellSpawn::files_eq(@_) }

sub q_ { my ($env, $s) = @_;   # coreutils' quote(): 'x' in the C locale, curly quotes in a UTF-8 one; inside, a backslash
  # doubled, control characters as C escapes, what the locale cannot print in octal, and (C locale) \' for '
  my $u = is_utf8($env, 'LC_MESSAGES');
  my $t = join '',
    map { printable($_, $u) ? ($_ eq '\\' ? '\\\\' : $_ eq "'" && !$u ? "\\'" : $_) : c_esc($_, \%CESC) } chars($s, $u);
  $u ? "\xe2\x80\x98$t\xe2\x80\x99" : "'$t'" }

# ------------------------------------------------------------------ echo
# OPT's echo (Proc::ShellSpawn: PROC_SHELLSPAWN_ECHO; decision EC1, the user, 2026-11-09) picks whose echo this is:
#   coreutils (the default): coreutils 9.4's; POSIXLY_CORRECT in ENV changes it (escapes always, options only a first -n)
#   dash: dash 0.5.12's builtin: escapes always (not \x), options only a first -n; POSIXLY_CORRECT changes nothing
#   bash: bash 5.2's builtin (xpg_echo off, as bash --posix starts): options -n -e -E, escapes with -e (also \E, \u, \U)
# [XCU echo impl-def: R-program, EC1] a first -n -e -E, backslashes; XSI's rules: not the default
our @ECHO = qw(coreutils dash bash);
sub echo {
  my ($argv, $env, $opt) = @_; $env //= {}; my $style = ($opt && $opt->{echo}) || 'coreutils';
  my @a = @$argv[1 .. $#$argv];
  my ($nl, $esc, $mode) = (1, 0, $style eq 'coreutils' ? 'echo' : $style);
  if ($style eq 'dash') { $esc = 1; if (@a && $a[0] eq '-n') { shift @a; $nl = 0 } }   # [XCU echo impl-def: EC1]
  elsif ($style eq 'bash') { while (@a && $a[0] =~ /^-([eEn]+)\z/) { shift @a;   # [XCU echo impl-def: EC1]
    for (split //, $1) { $_ eq 'n' ? ($nl = 0) : ($esc = $_ eq 'e') } } }
  elsif ($style eq 'coreutils') {
    my $posix = defined $env->{POSIXLY_CORRECT};   # [XCU 1.4 unspec (no POSIX variable): R-program]
    $esc = $posix;   # POSIXLY_CORRECT: escapes always, options only for a first -n
    if (!$posix || (@a && $a[0] eq '-n')) {   # --help, --version: operands [XCU echo] "shall not support any options"
      while (@a && $a[0] =~ /^-([eEn]+)\z/) { shift @a;   # [XCU echo impl-def: R-program] a first -[eEn]+
        for (split //, $1) { $_ eq 'n' ? ($nl = 0) : ($esc = $_ eq 'e' || $posix) } } } }
  else { die "PROC_SHELLSPAWN_ECHO: '$style' is none of @ECHO\n" }
  my $out = join ' ', @a;   # [XCU echo STDOUT] single spaces, a newline; "--" a string
  if ($esc) { ($out, my $stop) = esc($out, $mode, $env); return ($out, '', 0) if $stop }   # \c: nothing more, not the newline
  ($out . ($nl ? "\n" : ''), '', 0) }

# The backslash escapes of echo -e and printf's %b (MODE 'echo' or 'b'), or of printf's format ('fmt'); of dash's and
# bash's builtin echo (MODE 'dash', 'bash').  Returns (TEXT, STOP, ERROR): STOP after \c, ERROR for printf's "missing
# hexadecimal number" and "invalid universal character name".  ENV: the command's environment, for \u and \U (the locale).
# [XCU printf] format: XBD 5's escapes, \ddd; %b: those, \0ddd, \c; else [XCU printf unspec: R-program]
# echo: XSI's list [XCU echo impl-def: R-program]; \e \E \x \u \U: [not POSIX: coreutils, bash]
my %SIMPLE = (a => "\a", b => "\b", e => "\e", f => "\f", n => "\n", r => "\r", t => "\t", v => "\013", '\\' => '\\');
sub esc {
  my ($s, $mode, $env) = @_; my $o = ''; my $printf = $mode eq 'b' || $mode eq 'fmt';
  my $oct = $mode eq 'fmt' ? qr/([0-7]{1,3})/ : $mode eq 'bash' ? qr/0([0-7]{0,3})/   # bash: \1 stays as it is
          : qr/0([0-7]{0,3})|([1-7][0-7]{0,2})/;   # echo, dash and %b: \0NNN or \NNN; \NNN: [XCU printf unspec: R-program]
  while ($s =~ /\G(?:([^\\]+)|\\)/gc) {
    if (defined $1) { $o .= $1; next }
    if ($s =~ /\G$oct/gc) { $o .= chr(oct('0' . ($1 // $2)) & 255) }
    elsif ($s =~ /\G([abefnrtv\\])/gc) { $o .= $SIMPLE{$1} }
    elsif ($s =~ /\Gc/gc) { return ($o, 1) }   # \c: [XCU printf %b], [XCU echo] XSI
    elsif ($mode eq 'bash' && $s =~ /\GE/gc) { $o .= "\e" }
    elsif ($mode ne 'dash' && $s =~ /\Gx([0-9A-Fa-f]{1,2})/gc) { $o .= chr hex $1 }
    elsif ($mode eq 'bash' && $s =~ /\G(?:u([0-9A-Fa-f]{1,4})|U([0-9A-Fa-f]{1,8}))/gc) { $o .= bash_unichar(hex($1 // $2), $env) }
    elsif ($printf && $s =~ /\G(?:(u)([0-9A-Fa-f]{4})|(U)([0-9A-Fa-f]{8}))/gc) {
      my ($k, $h) = defined $1 ? ($1, $2) : ($3, $4); my $v = hex $h;
      return ($o, 0, "invalid universal character name \\$k\L$h") if $v >= 0xd800 && $v <= 0xdfff;   # (coreutils: \%c%0*x)
      $o .= unichar($v, $env) }
    elsif ($printf && $s =~ /\G[xuU]/gc) { return ($o, 0, 'missing hexadecimal number in escape') }
    elsif ($mode eq 'fmt' && $s =~ /\G"/gc) { $o .= '"' }
    else { $o .= '\\' }   # anything else (and a final backslash): the backslash as it is; [XCU printf unspec: R-program]
  }
  ($o, 0) }

sub bash_unichar {   # bash 5.2's \u and \U in echo -e (u32cconv): ASCII as it is; in a UTF-8 locale (LC_CTYPE) the
  # character in UTF-8's old form up to 6 bytes (surrogates too), else the escape \uXXXX or \UXXXXXXXX; above 0x7FFFFFFF
  # nothing (checked against bash 5.2.21 in C and C.UTF-8)
  my ($v, $env) = @_;
  return '' if $v > 0x7fffffff; return chr $v if $v < 0x80;
  return sprintf($v <= 0xffff ? '\\u%04X' : '\\U%08X', $v) unless is_utf8($env, 'LC_CTYPE');
  my $c = chr $v; utf8::encode($c); $c }   # (Perl's own encoder writes that old form; utf8::encode is built in: no module)

sub unichar {   # gnulib's print_unicode_char, as coreutils 9.4's printf uses it (X37): ASCII as it is; another character
  # encoded where the locale can (here: a UTF-8 locale), else (the C locale) the escape \uXXXX or \UXXXXXXXX, as above
  # U+10FFFF everywhere.  (A legacy locale such as ISO-8859-1, which coreutils would convert to by iconv, gets the escape.)
  my ($v, $env) = @_;
  return chr $v if $v < 0x80;
  if ($v <= 0x10ffff && is_utf8($env // {}, 'LC_CTYPE')) { my $c = chr $v; utf8::encode($c); return $c }
  sprintf $v < 0x10000 ? '\u%04X' : '\U%08X', $v }

# ------------------------------------------------------------------ printf
# coreutils' printf.c: the flags each conversion takes (' and I not with a A c e E o s x X, # not with c d i s u, 0 not
# with c s, a precision not with c); %q takes nothing between % and the letter, %b (D7) what %s takes but a length.
# [XCU printf] OPTIONS None: a first "--" discarded; --help, --version: [not POSIX: coreutils] (XCU 1.4)
my %NOT = ("'" => 'aAceEosxX', I => 'aAceEosxX', '#' => 'cdisu', 0 => 'cs');
sub printf {
  my ($argv, $env) = @_; $env //= {};
  my ($name, @a) = @$argv;
  if (my @i = info('printf', @a)) { return @i }   # [not POSIX: coreutils]
  shift @a if @a && $a[0] eq '--';   # [XCU 1.4] "--" discarded; -v: the format (Q2)
  return ('', "$name: missing operand\nTry '$name --help' for more information.\n", 1) unless @a;
  my $fmt = shift @a;
  if (defined(my $o = printf_now($fmt, \@a))) { return ($o, '', 0) }   # (X89)
  my ($out, $err, $bad, $flushed, @seq) = ('', '', 0, 0);
  my $msg = sub { push @seq, [1, substr $out, $flushed], [2, "$name: $_[0]\n"]; $flushed = length $out; $err .= "$name: $_[0]\n" };
  my $warn = sub { $msg->(q_($env, $_[0]) . ": $_[1]"); $bad = 1 };
  my $done = sub { ($out, $err, $_[0] // $bad, [@seq, [1, substr $out, $flushed]]) };
  my $num = sub {   # an argument as a number, with coreutils' messages; KIND i (intmax_t), u (uintmax_t), f (double)
    my ($s, $kind) = @_;
    return 0 if !defined $s || $s eq '';
    # [XCU printf] 'c: "the numeric value in the underlying codeset of the character" (a UTF-8 LC_CTYPE: its code point;
    # an invalid sequence: its first byte); more after it: not "completely converted" [XCU printf], an error (its EXAMPLES:
    # "a diagnostic message is generated and the exit status is non-zero"; XCU 1.4 STDERR)
    if ($s =~ /^\s*['"](?=.)/s) {
      my $r = substr $s, $+[0]; my ($c) = is_utf8($env, 'LC_CTYPE') && $r =~ /^($UTF8)/ ? $1 : $r =~ /^(.)/s;
      $warn->($s, 'value not completely converted') if length $r > length $c; utf8::decode($c) if length $c > 1; return ord $c }
    if ($kind eq 'f') {   # [XCU printf] as if by strtod() (under ENV's LC_NUMERIC)
      my ($v, $left) = numeric($env, sub { POSIX::strtod($s) }); $left //= length $s;
      $warn->($s, $left == length $s ? 'expected a numeric value' : 'value not completely converted') if $left;
      return $left == length $s ? 0 : $v }
    # [XCU printf] C integer constants, a sign; blanks before: [not POSIX: coreutils]
    my ($sign, $body, $rest) = $s =~ /^\s*([-+]?)(0[xX][0-9A-Fa-f]+|0[0-7]*|[1-9][0-9]*)(.*)\z/s
      or do { $warn->($s, 'expected a numeric value'); return 0 };
    if (length $body <= ($body =~ /^0[xX]/ ? 17 : 18)) {   # X89 (post-0.14): Perl's own integer where it holds the value
      no warnings 'portable'; my $v = $body =~ /^0[xX]/ ? hex $body : $body =~ /^0./ ? oct $body : 0 + $body; $v = 0 - $v if $sign eq '-';
      unless ($kind eq 'u' && $v < 0) { $warn->($s, 'value not completely converted') if length $rest; return "$v" } }
    my $from = $body =~ /^0[xX]/ ? 'from_hex' : $body =~ /^0./ ? 'from_oct' : 'new';
    big(); my $v = Math::BigInt->$from($body);
    $v->bneg if $sign eq '-';
    my ($lo, $hi) = $kind eq 'u' ? (-$UMAX, $UMAX) : ($IMIN, $IMAX);   # (strtoumax: -N is 2**64 - N)
    if ($v < $lo || $v > $hi) { $warn->($s, 'Numerical result out of range'); $v = $kind eq 'u' || $v > 0 ? $hi : $lo }
    elsif (length $rest) { $warn->($s, 'value not completely converted') }   # [XCU printf] a message, >0, the value so far
    $v += $UMAX + 1 if $v < 0 && $kind eq 'u';
    "$v" };
  # [XCU printf] %n$: the nth operand; on reuse "the nth argument operand following the highest numbered argument operand
  # consumed by the previous use"; one missing: a diagnostic, status 1 (POSIX's "should"), then "" or 0 as unnumbered
  my ($used, $i, $base, $numbered, $radix) = (undef, 0, 0);   # $i: the next unnumbered operand; $numbered: 1 %n$, 0 not
  while (1) {
    my ($took, $high) = (0, 0);
    while ($fmt =~ /\G(?:([^%\\]+)|\\(0?[0-7]{1,3}|x[0-9A-Fa-f]{0,2}|u[0-9A-Fa-f]{0,4}|U[0-9A-Fa-f]{0,8}|.?)|%(%)
                       |%(?:([0-9]+)\$)?([-+ #0'I]*)(\*|[0-9]*)(?:\.(\*|[0-9]*))?([lLhjtz]*)(.?))/gcsx) {
      my ($text, $e, $pct, $n, $fl, $w, $p, $len, $cv, $from) = ($1, $2, $3, $4, $5, $6, $7, $8, $9, $-[0]);
      if (defined $text) { $out .= $text; next }
      if (defined $pct) { $out .= '%'; next }   # [XCU printf] %% also with %n$
      if (defined $e) {
        my ($t, $stop, $error) = esc("\\$e", 'fmt', $env); $out .= $t;
        if ($error) { $msg->($error); return $done->(1) }
        return $done->() if $stop; next }
      # invalid: [XCU printf unspec: R-program]; %b takes flags, a width, a precision as %s does [XCU printf %b], %q nothing
      # [XCU printf] numbered and unnumbered (also *) mixed, %0$: unspecified: refused as invalid
      my $as = $cv eq 'b' ? 's' : $cv;
      my $invalid = $cv eq 'q' ? "$fl$w$len" ne '' || defined $p
        : $cv eq 'b' && $len ne '' || $as !~ /^[aAcdeEfFgGiosuxX]\z/ || grep(index($NOT{$_} // "", $as) >= 0, split //, $fl)
          || defined $p && $cv eq 'c';
      $invalid ||= defined $n ? $n == 0 || $w eq '*' || ($p // '') eq '*' || defined $numbered && !$numbered : $numbered;
      if ($invalid) {   # (as written)
        $msg->(substr($fmt, $from, pos($fmt) - $from) . ": invalid conversion specification"); return $done->(1) }
      $used = 1; $numbered = defined $n ? 1 : 0;
      if ($w eq '*') { $w = 0 + $num->($a[$i++], 'i'); $took++; $fl .= '-', $w = -$w if $w < 0 }
      if (defined $p && $p eq '*') { $p = 0 + $num->($a[$i++], 'i'); $took++; undef $p if $p < 0 }
      my $arg;
      if (defined $n) { $high = $n if $n > $high; $arg = $a[$base + $n - 1];
        $msg->(substr($fmt, $from, pos($fmt) - $from) . ": missing operand " . ($base + $n)), $bad = 1 unless defined $arg }
      else { $arg = $a[$i++]; $took++ if defined $arg }   # [XCU printf] none: "" or 0
      $fl =~ tr/'I//d;   # (grouping, the locale's digits: none in the C locale); I: [not POSIX: coreutils]
      my $spec = "%$fl$w" . (defined $p ? ".$p" : '');
      if ($cv eq 'q') { $out .= shell_quote($arg, $env) if defined $arg }   # (no argument: nothing); [not POSIX: coreutils]
      elsif ($cv eq 'b') {
        my ($t, $stop, $error) = esc($arg // '', 'b', $env);
        if ($error) { $out .= $t; $msg->($error); return $done->(1) }   # what came before the bad escape, as coreutils
        $out .= sprintf "${spec}s", $t; return $done->() if $stop }   # [XCU printf %b] \c ends all (after a precision too: unspec)
      elsif ($cv eq 's') { $out .= sprintf "${spec}s", $arg // '' }
      # [XCU printf %c] the first byte; for "": [XCU printf unspec: R-program] (a NUL)
      elsif ($cv eq 'c') { my $c = substr $arg // '', 0, 1; $out .= sprintf "${spec}s", length $c ? $c : "\0" }   # (none: a NUL)
      elsif ($cv =~ /[di]/) { $out .= sprintf "${spec}d", $num->($arg, 'i') }   # [XCU printf]
      elsif ($cv =~ /[ouxX]/) { $out .= sprintf "$spec$cv", $num->($arg, 'u') }
      else { $radix //= numeric($env, sub { $_[0] });   # [XCU printf] LC_NUMERIC: the radix of e E f g G (here a A F too)
        $out .= float($spec, $fl, $w, $p, $cv, $num->($arg, 'f'), $arg) =~ s/\./$radix/r } }
    if ($numbered) { last unless $high && $base + $high < @a; $base += $high }   # [XCU printf] the format reused
    else { last unless $i < @a && $took }
    pos $fmt = 0 }
  # no conversion took an operand, operands left: [XCU printf unspec: R-program]
  $msg->("warning: ignoring excess arguments, starting with " . q_($env, $a[$i])) if $i < @a && !$used;
  $done->() }

# X89 (post-0.14): the common case at once, by one call of Perl's sprintf, which gives what the code above gives for it: a
# format of text, the escapes \\ \a \b \f \n \r \t \v \", %%, and %s (flag -), %d and %i (flags - + space 0) with a width and
# a precision in digits, used once (no more operands than conversions), each operand of %d or %i a decimal integer of at
# most 18 digits (or empty: 0).  The output, or undef: the general way (another conversion or escape, %n$ or *, a
# format reused, a number with blanks, octal, hexadecimal, 'c, invalid or larger).  Each format is read once.
my %NOW; my $NOWN = 0;   # format => [Perl's format, the conversions' kinds], or 0: not this case
sub printf_now {
  my ($fmt, $a) = @_;
  my $f = $NOW{$fmt} // do {
    %NOW = (), $NOWN = 0 if ++$NOWN > 500;   # (formats made at run time: a bounded cache)
    my ($pf, @k) = ('');
    while ($fmt =~ /\G(?:([^%\\]+)|\\([abfnrtv\\"])|(%%)|%([-+ 0]*)([0-9]*)((?:\.[0-9]*)?)([sdi]))/gc) {
      if (defined $1) { $pf .= $1 } elsif (defined $2) { $pf .= $2 eq '"' ? '"' : $SIMPLE{$2} } elsif (defined $3) { $pf .= '%%' }
      else { my ($fl, $cv) = ($4, $7); if ($cv eq 's' && $fl =~ /[^-]/) { undef $pf; last }
             $pf .= "%$fl$5$6" . ($cv eq 's' ? 's' : 'd'); push @k, $cv eq 's' ? 's' : 'd' } }
    $NOW{$fmt} = defined $pf && (pos($fmt) // 0) == length $fmt ? [$pf, \@k] : 0 };   # (all of it read)
  $f or return;
  my $k = $f->[1]; return if @$a > @$k || !@$k && @$a;
  my @v;
  for my $i (0 .. $#$k) {
    my $v = $a->[$i];
    if ($k->[$i] eq 'd') { $v = 0 if !defined $v || $v eq ''; $v =~ /^[-+]?(?:0|[1-9][0-9]{0,17})\z/ or return; $v += 0 }
    push @v, $v // '' }
  sprintf $f->[0], @v }

sub numeric {   # CODE's results, run with LC_NUMERIC set to ENV's locale (POSIX::strtod heeds it) and given its radix
  # character (Perl's own sprintf writes '.'); an unknown locale: C.  In the C locale nothing changes.
  my ($env, $code) = @_; my $loc = (grep defined && length, map $env->{$_}, qw(LC_ALL LC_NUMERIC LANG))[0] // 'C';
  my $old = POSIX::setlocale(POSIX::LC_NUMERIC()); my $set = !defined $old || $old ne $loc;
  $set &&= defined POSIX::setlocale(POSIX::LC_NUMERIC(), $loc) || POSIX::setlocale(POSIX::LC_NUMERIC(), 'C');
  my $dp = POSIX::localeconv()->{decimal_point} // '.'; utf8::encode($dp) if utf8::is_utf8($dp); my @r = $code->($dp);
  POSIX::setlocale(POSIX::LC_NUMERIC(), $old) if $set && defined $old; wantarray ? @r : $r[0] }

sub float {   # a floating conversion: Perl's sprintf, but inf and nan as glibc writes them, and an integer below 2**64
  my ($spec, $fl, $w, $p, $cv, $v, $arg) = @_;   # under %f exact, as coreutils' long double has it (a double rounds)
  # [XCU printf] LC_NUMERIC: the caller puts its radix for the '.'; a A e E f F g G need not be: [XCU printf]
  my $sign = $fl =~ /\+/ ? '+' : $fl =~ / / ? ' ' : '';
  if ($v != $v || abs $v == 9**9**9) {
    my $t = ($v < 0 ? '-' : $sign) . ($v != $v ? 'nan' : 'inf');
    return pad($fl =~ tr/0//dr, $w, $cv =~ /[EFGA]/ ? uc $t : $t) }
  if ($cv =~ /[fF]/ && defined $arg && $arg =~ /^\s*([-+]?)0*([0-9]{16,20})\s*\z/ && do { my $b = big($2); $b <= $UMAX }) {
    my $prec = $p // 6; $prec ||= 0;
    return pad($fl, $w, ($1 eq '-' ? '-' : $sign) . $2 . ($prec || $fl =~ /#/ ? '.' . '0' x $prec : '')) }
  sprintf "$spec$cv", $v }
sub pad { my ($fl, $w, $t) = @_;   # a number's text in WIDTH, by the flags - and 0 (zeros after the sign)
  my $n = ($w || 0) - length $t; return $t if $n <= 0;
  $fl =~ /-/ ? $t . ' ' x $n : $fl =~ /0/ ? $t =~ s/^([-+ ]?)/$1 . '0' x $n/er : ' ' x $n . $t }

# %q: gnulib's quotearg in shell_escape_quoting_style, as coreutils' printf, with gnulib's later fix (decision IP2): a
# word needing no quotes as it is; else in '...', a ' as '\'', what must be escaped (controls; what the locale cannot
# print, byte by byte in octal) in $'...' runs; a word whose only trouble is a ' (and spaces, #, ~ in front) in "...".
# %q: [not POSIX: coreutils]
my %QESC = (%CESC, "\0" => '0');
sub shell_quote {
  my ($w, $env) = @_; my $u = is_utf8($env // {}, 'LC_CTYPE');
  my @c = chars($w, $u); my $plain = !grep !printable($_, $u), @c;
  return $w if $w ne '' && $plain && $w !~ /[\\?'\s!"\$&()*;<=>\[^`|]|^[#~]|^[{}]\z/;
  return qq{"$w"} if $plain && $w =~ /'/ && $w !~ /[\\?!"\$&()*;<=>\[^`|{}]|.[#~]/s;
  my ($q, $dollar) = ("'", 0);
  for (@c) {
    if (!printable($_, $u)) { $q .= q{'$'} unless $dollar; $dollar = 1; $q .= c_esc($_, \%QESC) }
    elsif ($_ eq "'") { $q .= q{'\''}; $dollar = 0 }
    else { $q .= "''" if $dollar; $dollar = 0; $q .= $_ } }
  "$q'" }

# ------------------------------------------------------------------ test and [
# coreutils' grammar: with 1 to 4 arguments the POSIX rules, else (and inside them where they say so) the expression
# -o, -a, !, ( ), -l STRING as an integer.  The words are consumed from @W; for [, the ] stays in $BEYOND, past the
# end, where coreutils' messages still see it ("')' expected, found ']'").
# [XCU test] 0 to 4 arguments by their number; where it says unspecified, and >4: [XCU test unspec: R-program]
# -G -k -N -O: [XCU test impl-def: R-program] (of the form -operator)
my %UNARY = map +($_ => 1), qw(-b -c -d -e -f -g -G -h -k -L -N -O -p -r -s -S -t -u -w -x -z -n);
my %BINARY = map +($_ => 1), qw(= == != < > -eq -ne -lt -le -gt -ge -nt -ot -ef);   # ==: [not POSIX: coreutils]; < >: [XCU test]
our (@W, $LAST, $BEYOND, $CMDENV, $OPT);
sub test {
  my ($argv, $env, $opt) = @_;
  my ($name, @a) = @$argv; my $br = $name =~ m{(?:^|/)\[\z};   # [XCU test] [ by its name
  if ($br) {
    if (my @i = info('[', @a)) { return @i }   # [not POSIX: coreutils] (no ])
    return ('', "$name: missing " . q_($env // {}, ']') . "\n", 2) unless @a && pop(@a) eq ']' }   # [XCU test] >1
  local (@W, $LAST, $BEYOND, $CMDENV, $OPT) = (@a); ($LAST, $BEYOND, $CMDENV, $OPT) = ($a[-1], $br ? ']' : undef, $env // {}, $opt // {});
  my $r = eval { my $v = @W ? posix(scalar @W) : 0; die "extra argument " . q_($CMDENV, $W[0]) . "\n" if @W; $v ? 1 : 0 };
  defined $r ? ('', '', $r ? 0 : 1) : ('', "$name: " . $@, 2) }   # [XCU test] 0 true, 1 false, >1 error

sub beyond { die "missing argument after " . q_($CMDENV, $LAST) . "\n" }
sub next_word { shift @W; beyond() unless @W; 1 }   # coreutils' advance(true)
sub dash1 { defined $_[0] && $_[0] =~ /^-.\z/s }
sub posix {
  my $n = shift;
  if ($n == 1) { return length shift @W }   # [XCU test] 1 argument
  if ($n == 2) {
    return !posix(1) if $W[0] eq '!' && shift @W;   # [XCU test] 2: !
    return unary_op() if $UNARY{$W[0]};   # [XCU test] 2: a unary primary
    dash1($W[0]) ? die q_($CMDENV, $W[0]) . ": unary operator expected\n" : beyond() }   # [XCU test unspec: R-program]
  if ($n == 3) {
    return binary_op(0) if $BINARY{$W[1]};   # [XCU test] 3: a binary primary first
    return next_word() && !posix(2) if $W[0] eq '!';   # [XCU test] 3: !
    return (shift @W, posix(1), shift @W)[1] if $W[0] eq '(' && $W[2] eq ')';   # [XCU test unspec: R-program]
    return expr() if $W[1] =~ /^-[ao]\z/;   # -a -o: gone in 2024: [XCU test unspec: R-program]
    die q_($CMDENV, $W[1]) . ": binary operator expected\n" }   # [XCU test unspec: R-program]
  if ($n == 4) {
    return next_word() && !posix(3) if $W[0] eq '!';   # [XCU test] 4: !
    return (shift @W, posix(2), shift @W)[1] if $W[0] eq '(' && $W[3] eq ')' }   # [XCU test unspec: R-program]
  expr() }   # >4: [XCU test unspec: R-program]
sub expr { beyond() unless @W; my $v = and_(); while (@W && $W[0] eq '-o') { shift @W; my $r = and_(); $v ||= $r } $v }
sub and_ { my $v = term(); while (@W && $W[0] eq '-a') { shift @W; my $r = term(); $v &&= $r } $v }   # (every term evaluated)
sub term {
  my $neg = 0;
  next_word(), $neg = !$neg while @W && $W[0] eq '!';
  beyond() unless @W;
  my $v;
  if ($W[0] eq '(') {
    next_word();
    my ($close) = grep $W[$_] eq ')', 1 .. ($#W < 4 ? $#W : 4);   # the POSIX rules up to a ')' at most 4 words on
    $v = posix($close // scalar @W);
    my $at = @W ? $W[0] : $BEYOND;
    die q_($CMDENV, ')') . " expected" . (defined $at ? ", found " . q_($CMDENV, $at) : '') . "\n" unless defined $at && $at eq ')';
    shift @W }
  elsif (@W >= 4 && $W[0] eq '-l' && $BINARY{$W[2]}) { shift @W; $v = binary_op(1) }   # -l: [not POSIX: coreutils]
  elsif (@W >= 3 && $BINARY{$W[1]}) { $v = binary_op(0) }
  elsif (dash1($W[0])) { die q_($CMDENV, $W[0]) . ": unary operator expected\n" unless $UNARY{$W[0]}; $v = unary_op() }
  else { $v = length shift @W }
  $neg ? !$v : $v }
sub unary_op { my $op = shift @W; beyond() unless @W; unary($op, shift @W) }
sub binary_op {   # L: -l STRING before (already taken); -l STRING after counts for the integer operators only
  my $l = shift;
  my ($x, $op) = splice @W, 0, 2; my $y = shift @W;
  my $r = $y eq '-l' && @W ? shift @W : undef;   # (coreutils: -l after the operator, with a word after it)
  if ($op =~ /^-(?:eq|ne|lt|le|gt|ge)\z/) { $x = length $x if $l; $y = length $r if defined $r }
  binary($x, $op, $y) }

sub int_of { my $s = shift;   # an integer of test: blanks around, a sign, digits (any length); else [XCU test unspec: R-program]
  # (X89, post-0.14: Perl's own integer where it holds the value, up to 18 digits; a Math::BigInt beyond)
  $s =~ /^[ \t]*([-+]?)0*([0-9]+)[ \t]*\z/ or die "invalid integer " . q_($CMDENV, $s) . "\n";
  length $2 <= 18 ? ($1 eq '-' ? 0 - $2 : 0 + $2) : big("$1$2") }
sub path { my $f = shift; defined $OPT->{cwd} && length $f && !File::Spec->file_name_is_absolute($f) ? "$OPT->{cwd}/$f" : $f }
sub mtime { my @s = eval { require Time::HiRes; Time::HiRes::stat($_[0]) }; @s = stat $_[0] unless @s; @s ? $s[9] : undef }
sub collate {   # S1 against S2 by ENV's LC_COLLATE (strcoll: <0, 0, >0); an unknown locale: C (bytes) [XCU test < >]
  my ($x, $y, $env) = @_; my $loc = (grep defined && length, map $env->{$_}, qw(LC_ALL LC_COLLATE LANG))[0] // 'C';
  my $old = POSIX::setlocale(POSIX::LC_COLLATE()); my $set = !defined $old || $old ne $loc;
  $set &&= defined POSIX::setlocale(POSIX::LC_COLLATE(), $loc) || POSIX::setlocale(POSIX::LC_COLLATE(), 'C');
  my $r = POSIX::strcoll($x, $y); POSIX::setlocale(POSIX::LC_COLLATE(), $old) if $set && defined $old; $r }
my %CMP = (eq => sub { $_[0] == 0 }, ne => sub { $_[0] != 0 }, lt => sub { $_[0] < 0 }, le => sub { $_[0] <= 0 },
           gt => sub { $_[0] > 0 }, ge => sub { $_[0] >= 0 });
sub binary {
  my ($x, $op, $y) = @_;
  return $x eq $y if $op eq '=' || $op eq '==';   # [XCU test] =; ==: [not POSIX: coreutils]
  return $x ne $y if $op eq '!=';   # [XCU test] !=
  return collate($x, $y, $CMDENV) * ($op eq '<' ? -1 : 1) > 0 if $op eq '<' || $op eq '>';   # [XCU test] < > "in the current locale"
  return $CMP{$1}->(int_of($x) <=> int_of($y)) if $op =~ /^-(eq|ne|lt|le|gt|ge)\z/;   # [XCU test]
  ($x, $y) = (path($x), path($y));
  return files_eq($x, $y) if $op eq '-ef';   # [XCU test -ef]
  my ($new, $old) = map mtime($_), $op eq '-nt' ? ($x, $y) : ($y, $x);
  defined $new && (!defined $old || $new > $old) }   # [XCU test -nt -ot]
sub unary {
  my ($op, $f) = @_;
  return !length $f if $op eq '-z';   # [XCU test -z]
  return length $f if $op eq '-n';   # [XCU test -n]
  # [XCU test -t] "False if file_descriptor is not a valid file descriptor number" (abc, -1, beyond an int: false)
  if ($op eq '-t') { my ($d) = $f =~ /^[ \t]*([-+]?[0-9]+)[ \t]*\z/ or return 0; $d = $d =~ /^[-+]?0*[0-9]{1,18}\z/ ? 0 + $d : big($d);
    return $d >= 0 && $d <= 2147483647 && ($OPT->{isatty} ? $OPT->{isatty}->("$d") : POSIX::isatty("$d")) }
  $f = path($f);
  return -l $f if $op eq '-h' || $op eq '-L';   # [XCU test -h -L] not followed
  my @s = stat $f or return 0;   # [XCU test] links followed; none: false
  return { -e => 1, -f => -f _, -d => -d _, -b => -b _, -c => -c _, -p => -p _, -S => -S _, -u => -u _, -g => -g _,
           -k => -k _, -s => $s[7] > 0, -O => $s[4] == $>, -G => $s[5] == (split ' ', $))[0], -N => $s[9] > $s[8],
           -r => -r $f, -w => -w $f, -x => -x $f }->{$op} }   # [XCU test] (Perl's -r -w -x: mode bits)

# ------------------------------------------------------------------ pwd
# As coreutils 9.4: -L, -P, --logical, --physical (abbreviated too), the last counts; options also after operands,
# unless POSIXLY_CORRECT; operands only draw a warning.  By POSIX (D7), not as coreutils: -L the default (coreutils: -P
# unless POSIXLY_CORRECT), and a directory gone is an error.  -L prints PWD from ENV if
# it is absolute, has no . or .. component and is the directory (same device and inode); else, and for -P, the
# directory with symbolic links resolved.  OPT: { cwd => DIR }, the directory (default: Perl's).
# [XCU pwd] -L, -P, the last counts; long options, options after operands: [not POSIX: coreutils]
my @PWDLONG = qw(logical physical help version);   # (coreutils' order, for its messages)
my %PWDLONG = (logical => 'L', physical => 'P', help => 'help', version => 'version');
sub pwd {
  my ($argv, $env, $opt) = @_; $env //= {}; $opt //= {};
  my ($name, @a) = @$argv; my $posix = defined $env->{POSIXLY_CORRECT};
  # [XCU pwd] "If neither -L nor -P is specified, the pwd utility shall behave as if -L had been specified."
  my ($logical, @ops, $err) = (1); my $try = "Try '$name --help' for more information.\n";
  while (@a) {
    my $w = shift @a;
    if ($w eq '--') { push @ops, @a; last }   # [XBD 12.2] G10
    if ($w =~ /^--([^=]*)(=?)/) {
      my $arg = $2; my @m = grep /^\Q$1\E/, @PWDLONG;
      return ('', "$name: option '$w' is ambiguous; possibilities:" . join('', map " '--$_'", @m) . "\n$try", 1) if @m > 1;
      @m == 1 or return ('', "$name: unrecognized option '$w'\n$try", 1);
      return ('', "$name: option '--$m[0]' doesn't allow an argument\n$try", 1) if $arg;
      my $o = $PWDLONG{$m[0]};
      return info('pwd', "--$o") if length $o > 1;
      $logical = $o eq 'L'; next }
    if ($w =~ /^-(.+)/s) {
      for my $l (split //, $1) {
        $l =~ /^[LP]\z/ or return ('', "$name: invalid option -- '$l'\n$try", 1);
        $logical = $l eq 'L' } next }   # [XCU pwd] the last counts
    push @ops, $w; if ($posix) { push @ops, @a; last } }
  $err = "$name: ignoring non-option arguments\n" if @ops;   # [XCU pwd unspec (OPERANDS None): R-program]
  my $dir = $opt->{cwd} // '.';
  my $wd = $env->{PWD};
  my $ok = $logical && defined $wd && File::Spec->file_name_is_absolute($wd)   # [XCU pwd -L]
    && ($^O eq 'MSWin32' ? $wd =~ s{^[/\\]{2}[^/\\]+}{}r : $wd) !~ m{[/\\]\.\.?(?:[/\\]|\z)}   # (a UNC server, as '.',
      # is no . or ..)
    && files_eq($wd, $dir);
  require Cwd; $wd = -d $dir ? Cwd::abs_path($dir) : undef unless $ok;
  # [XCU pwd] CONSEQUENCES OF ERRORS (the directory gone): "no output shall be written to standard output, a diagnostic
  # message shall be written to standard error, and the exit status shall be non-zero" (the message: coreutils')
  return ('', ($err // '') . "$name: couldn't find directory entry in '..' with matching i-node\n", 1) unless defined $wd;
  ("$wd\n", $err // '', 0) }

sub info {   # NAME's result when --help or --version is its only argument: (TEXT, '', 0); else nothing; [not POSIX: coreutils]
  my ($n, @a) = @_; @a == 1 && $a[0] =~ /^--(help|version)\z/ or return;
  ($1 eq 'help' ? help($n) : version($n), '', 0) }
sub help { my $n = shift; "Usage: $n ...\n(in the Perl process: Proc::ShellSpawn::Programs, after GNU coreutils 9.4's $n)\n" }
sub version { my $n = shift; "$n (Proc::ShellSpawn::Programs $VERSION, after GNU coreutils 9.4)\n" }
sub true { ('', '', 0) }   # [XCU true]
sub false { ('', '', 1) }   # [XCU false] 1 to 125

1;

__END__

=head1 NAME

Proc::ShellSpawn::Programs - echo, printf, test, [, pwd, true and false as GNU coreutils 9.4 does them, inside the Perl process (EXPERIMENTAL)

=head1 SYNOPSIS

  use Proc::ShellSpawn::Programs;
  my ($out, $err, $status) =
    Proc::ShellSpawn::Programs::printf(['printf', '%s|%5.2f\n', 'x', 3.14159], { LC_ALL => 'C' });
  # $out is "x| 3.14\n", $err is '', $status is 0

  ($out, $err, $status) = Proc::ShellSpawn::Programs::test(['test', '-d', '/tmp'], {});
  # $status is 0 if /tmp is a directory, 1 if not, 2 for a wrong expression (with a message in $err)

=head1 DESCRIPTION

Each function does the work of the program of the same name without
starting a process, and returns what the program would write and its exit
status.  It writes nothing itself and reads nothing: the caller does with
the text what it wants.  The model is GNU coreutils 9.4, not the built-in
commands of dash or bash.

The module is part of the distribution Proc-Spawner.  There
L<Proc::ShellSpawn>, which runs shell command strings, calls these functions
in place of the programs, unless the environment variable
C<PROC_SHELLSPAWN_INPROC> says otherwise (L<Proc::ShellSpawn/ENVIRONMENT>).
Nothing is exported.

=head1 FUNCTIONS

=head2 echo, printf, test, pwd, true, false

  my ($stdout, $stderr, $status) = Proc::ShellSpawn::Programs::echo(\@argv, \%env, \%opt);

All six are called in this way; C<\%env> and C<\%opt> may be left out.
C<test> also does the work of C<[>, when C<< $argv[0] >> is C<[> or ends in
C</[>.  None of them dies for a wrong command line: as the program would,
it returns a message for the standard error and a status (C<test> 2, the
others 1).

=over 4

=item C<\@argv>

The command's words.  The first is the command's name as it was written;
the messages name the command by it, as coreutils does.

=item C<\%env>

The command's environment, a hash; without it the environment is empty
(C<%ENV> is not read).  Of it are read: C<POSIXLY_CORRECT> (C<echo>,
C<pwd>); the locale, from C<LC_ALL>, C<LC_CTYPE>, C<LC_MESSAGES>, C<LC_NUMERIC>,
C<LC_COLLATE> and C<LANG> (whether it is UTF-8, for the quotes in messages
and for C<printf>'s C<%q>; the decimal point; the order of strings); and
C<PWD> (C<pwd>).

=item C<\%opt>

C<< cwd => DIR >>: the command's directory: C<test> takes relative file names
from it, and C<pwd> reports it.  Default: the Perl process's.  The Perl
process does not change its own directory.
C<< isatty => CODE >>: called as C<< CODE->(FD) >>, with a descriptor's number,
for C<test -t FD>; it returns true for a terminal.  So the caller can answer
for the command's descriptor; without it the answer is for the Perl
process's descriptor of that number.
C<< echo => 'coreutils' | 'dash' | 'bash' >>: whose C<echo> to be:
C<coreutils> (the default), which heeds C<POSIXLY_CORRECT>; or the built-in
command of dash 0.5.12 or of bash 5.2.21, which do not.

=back

They return a list of three: the text for the standard output, the text
for the standard error, and the exit status.  C<printf> may return a fourth
element: the same text as a list of C<[FD, TEXT]> pieces, FD being 1 or 2,
in the order in which coreutils writes them, for a caller that sends both to
one place.  It may be absent when there is nothing for the standard error.
The words of C<\@argv> and the texts returned are strings of bytes.

=head2 help, version

  my $text = Proc::ShellSpawn::Programs::help('printf');
  my $text = Proc::ShellSpawn::Programs::version('printf');

The short texts that C<printf>, C<test>, C<[> and C<pwd> give for C<--help>
and for C<--version>; the argument is the command's name.

=head1 DIFFERENCES FROM COREUTILS

Where POSIX.1-2024 specifies something that coreutils 9.4 does otherwise,
these functions follow POSIX:

=over 4

=item *

C<echo --help> and C<echo --version> write their operand;

=item *

for a number, C<printf> takes an argument that starts with a quote (C<'c> or
C<"c>): it gives the code point of the character C<c> in a UTF-8 locale, and
further characters after C<c> are an error; C<printf> takes C<%n$>, and C<%b>
with flags, a width and a precision, both of which coreutils 9.4 refuses,
and it heeds C<LC_NUMERIC>;

=item *

C<test> has C<< < >> and C<< > >>, which the program of coreutils does not know;
they compare two strings by C<LC_COLLATE>.  And C<-t> with something that is
no descriptor number is false;

=item *

C<pwd> is C<pwd -L> by default (in coreutils: C<pwd -P>), and fails when the
directory is gone.

=back

The other known differences are listed under the number X21 in
F<doc/pspawn-known-issues.md>.  Among them: C<--help> and C<--version> print a
short text of their own, and C<true> and C<false> ignore them; C<printf>
computes with Perl's floating-point numbers (a C<double>, where coreutils
has a C<long double>); integers need a Perl with 64-bit integers.

=head1 POSIX CONFORMANCE

Where POSIX.1-2024 specifies what coreutils 9.4 does otherwise, these
functions follow POSIX (above).  Where POSIX leaves the choice to the
implementation, they do as coreutils 9.4 does, and C<echo> as the option
C<echo> says.

All three C<echo>s conform: they differ only where XCU echo (the page of
C<echo> in the standard's volume Shell & Utilities) makes the results
implementation-defined, that is, for a first operand C<-n>, C<-e>, C<-E> or a
combination of these letters, and for a backslash in any operand.  None is
the C<echo> of XSI, an option of POSIX that is not claimed here.

Extensions, as in coreutils: C<printf --help> and C<[ --help> (with no
closing C<]>), and C<--version> likewise, print a short text.  This is
permitted: for a utility whose OPTIONS section reads "None", as C<printf>'s
and C<test>'s do, XCU 1.4 says that the implementation "need not support any
options".  C<echo --help> and C<echo --version> write their operand, as XCU
echo requires ("Implementations shall not support any options").  Other
extensions, such as C<test>'s C<==>, C<printf>'s C<%q> and C<pwd>'s long
options, are marked C<[not POSIX: coreutils]> in the code.

L<Proc::ShellSpawn> runs these functions whatever C<PATH> holds, also when
C<PATH> has another program of the name or none.  That departs from XCU
2.9.1.4; its setting C<PROC_SHELLSPAWN_INPROC> turns it off.  The whole
account:
L<README.md, "POSIX conformance"|https://metacpan.org/dist/Proc-Spawner/view/README.md#my-posix-conformance>.

=head1 SEE ALSO

L<Proc::ShellSpawn>.

=cut
