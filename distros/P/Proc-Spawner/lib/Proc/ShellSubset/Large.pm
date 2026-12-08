package Proc::ShellSubset::Large;  # The large subset (doc/large-subset/large-subset-spec.md): Proc::ShellSubset, and where it rejects, a wider grammar
our $VERSION = '0.16';
use strict; use warnings; use Proc::ShellSubset; use List::Util qw(pairs pairvalues);

# Proc::ShellSubset::Large::parse($string, %opt): what it returns, its options and what it adds to the tree are described
# in the POD at the end, and only there (FUNCTIONS, parse; THE TREE).  A new option or a new kind of node gets its entry
# there.  It first asks Proc::ShellSubset (with if while for case read assign param_ops on); only if that rejects the
# string does it parse it again by the large grammar: Proc::ShellSubset's own code with some of its subs and tables
# replaced for the time of the parse.
# POSIX.1-2024 marks: as in Proc::ShellSubset.

my @OPTS = qw(if while for case read assign param_ops);
sub parse {
  my ($s, %o) = @_; delete $o{brace};
  return { error => '/dev/tcp or /dev/udp (bash opens a socket)', pos => $-[0], last => 0, tree => [] }
    if $s =~ m{[<>]&?[ \t]*["']?/dev/(?:tcp|udp)/};   # before Proc::ShellSubset too, which takes it for a file [not POSIX: bash]
  my $al = $s =~ /(?:^|[\s;&|(])alias\s/ || %{$o{aliases} // {}};   # B1: aliases are expanded by the large grammar only [XCU 2.3.1]
  my $t = $al ? { error => '' } : Proc::ShellSubset::parse($s, %o, map +($_ => 1), @OPTS);
  $t = Proc::ShellSubset::large($s, %o, map +($_ => 1), @OPTS) if ref $t eq 'HASH' && $t->{error} !~ /^starts with - or \+/;
  my $why = ref $t eq 'ARRAY' && treecheck($t, \%o);
  $why ? { error => $why, pos => 0, last => 0, tree => [] } : $t }
sub treecheck {   # rules for commands the base grammar accepts too: each argv with a literal name and a check (Q1: kill)
  my @todo = (shift); local %Proc::ShellSubset::O = %{shift // {}};
  while (@todo) { my $x = shift @todo;
    if (ref $x eq 'ARRAY') { push @todo, @$x }
    elsif (ref $x eq 'HASH') {
      if (ref $x->{argv} eq 'ARRAY' && @{$x->{argv}} && !ref $x->{argv}[0] && !$x->{fn} and my $c = $Proc::ShellSubset::TREECHK{$x->{argv}[0]}) {
        my $why = $c->(@{$x->{argv}}[1 .. $#{$x->{argv}}]); return $why if $why }
      push @todo, values %$x } }
  '' }

package    # hidden from the PAUSE indexer: the module Proc::ShellSubset lives in lib/Proc/ShellSubset.pm
  Proc::ShellSubset;   # the replacements run inside Proc::ShellSubset, with its variables
our (%O, $M, @OPEN, $ATT, $LAST, $LOOP, $FORALL, $RLIT, $P24, %KW, %BI, %SH, $NM, $END, $B, $BN, %EX, $PIECE);
our ($FUNC, @HD, $AP, $NOAT, %LOC, %UNSET) = 0;
our ($SUBLOOP, $LN, $SRC, $LOFF, $CUT, @ASH) = (0, 0, '', 0, 0);   # loops around the subshell we are in (they end it: break, continue as dash, rule E [XCU break: unspec]);
             #   whether $LINENO is used here, and the text, for line numbers (G8, rule E)
our $NLP;   # X30: where $SRC's newlines are, found once per text, so that a command's line is a search, not a count from the start
sub lineof {   # the line of position $_[0]: LOFF (lines before this text: the rest of a text, P1), and the newlines before it
  my $q = opos(shift); $NLP //= do { my (@n, $i); $i = -1; push @n, $i while ($i = index($SRC, "\n", $i + 1)) >= 0; \@n };
  my ($lo, $hi) = (0, scalar @$NLP); while ($lo < $hi) { my $m = ($lo + $hi) >> 1; $NLP->[$m] < $q ? ($lo = $m + 1) : ($hi = $m) }
  $LOFF + 1 + $lo }
our %FDEF;   # 3A (post-0.04): names this text defines as functions somewhere; commands by these names are left
             #   to run time, where a function defined by then comes before the builtin (POSIX order) [XCU 2.9.1.4 1.c]
our (%ALIAS, @AEXP, $ANEXT);   # B1: alias name -> [[position from which it holds, value or undef], ...] in this text;
    # aliases being expanded [name, end position]; where the word after an alias whose value ends in a blank starts   # depth of function bodies; here-document bodies not yet used;
    # position of the command; true where "$@" would join with IFS (dash) or blanks (bash); names made local; unset
my ($o_command, $o_word, $o_bq, $o_shell) = (\&command, \&word, \&bq, \&shell);   # the originals, called by the replacements
our $TILDEPW;   # G16: true while the large grammar parses
my @INTER = qw(history fc bind help compopt logout);   # B2: interactive only; caller's option interactive => reject|nop|dash [XCU fc: impl-def
                                                        #   in a non-interactive shell; others: not POSIX]
my %LBI = map +($_ => 1), qw(chdir source let declare typeset shopt enable builtin caller dirs pushd popd disown
  mapfile readarray suspend compgen complete), @INTER;                 # builtins the large subset still leaves to sh
my %OWN = map +($_ => 1), qw(: . break cd command continue eval exec exit export getopts local read readonly
  return set shift trap umask unset wait alias unalias jobs fg bg hash type times ulimit), @INTER;   # builtins it runs itself
my %NOFN = map +($_ => 1), qw(break continue eval exec exit export readonly return set shift times trap unset
  local source alias unalias);   # no function by these names: special builtins (dash: also local, bash: source); [XCU 2.9.5: not a special builtin's]
             #   alias, unalias: aliases are a parse-time matter here (B1), so a call must be known to be the builtin
our %REGBI = map +($_ => 1), qw(cd getopts read umask wait jobs fg bg hash type ulimit);   # regular builtins we run, which
             #   'command NAME' and a not-yet-defined function by that name reach at run time (3A, post-0.04)
my %TS = map +($_ => 1), qw(0 EXIT HUP INT QUIT ABRT FPE KILL PIPE ALRM TERM USR1 USR2 STOP);   # trap signals: names in [XCU 2.15 trap; XSI numbers]
my %SIGN; { require Config; my @n = split ' ', $Config::Config{sig_name}; my @v = split ' ', $Config::Config{sig_num};
  @SIGN{@v} = @n; $SIGN{0} = 'EXIT' }   # any case, or their numbers here (P6); KILL and STOP: nothing to do
sub trapsig { my $s = shift; $TS{$s =~ /^[0-9]+\z/ ? $SIGN{$s} // '' : uc $s} }
my %SETO = map +($_ => 1), qw(errexit nounset noglob noclobber allexport ignoreeof notify nolog);   # the last three do nothing (P6) [XCU 2.15 set -o;
  # pipefail, monitor, vi, ...: subset: refused]
my $PN = qr/$NM|[0-9]+|[?!#\$@*]/;   # what ${...} may name [XCU 2.5.1, 2.5.2; ${-}: subset: refused]
my $DELIM = qr/(?:'[^']*'|"(?:[^"\\]|\\.)*"|\\.|[^ \t\n;&|()<>'"\\`])+/s;   # a here-document delimiter as written [XCU 2.10.2 r3]
my $ARITH = qr{(?(DEFINE)                    # $((...)) with assignments (F10) and positional parameters
  (?<w>   [ \t\n]* )
  (?<num> (?: 0[xX][0-9a-fA-F]+ | 0[0-7]* | [1-9][0-9]* ) (?![0-9A-Za-z_]) )
  (?<v>   \$? [A-Za-z_][A-Za-z0-9_]* | \$\{ (?: [A-Za-z_][A-Za-z0-9_]* | [0-9]+ | [?!#\$] ) \} | \$[0-9?!#\$] )
  (?<atom> (?&w) (?: [-+!~] (?&w) )* (?: (?&num) | (?&v) | \( (?&e) (?&w) \) ) )
  (?<op>  (?&w) (?: << | >> | <= | >= | == | != | && | \|\| | [-+*/%<>&^|] ) )
  (?<c>   (?&atom) (?: (?&op) (?&atom) )* (?: (?&w) \? (?&e) (?&w) : (?&c) )? )
  (?<e>   (?&w) [A-Za-z_][A-Za-z0-9_]* (?&w) (?: << | >> | [-+*/%&^|] )? = (?!=) (?&e) | (?&c) ) )}x;   # [XCU 2.6.4: C's assignment
                                                                                                           #   operators]

my $LPIECE = do {   # Proc::ShellSubset's $PIECE, with '{' and '}' literal where no brace expansion can start (P1):
  my $x = "$PIECE";   #   '}' always; '{' when its '}' has no ',' and no '..' inside, or when no '}' follows in the word
  my ($lb, $def) = split /^----\n/m, <<'RE';
(?<lit> \\ \z | \x7b (?= (?&bal) \x7d ) | \x7b (?! [^ \t\n;&|()<>]* \x7d ) | \x7d ) |
----
 (?(DEFINE) (?<bal> (?: [^\x7b\x7d,. \t\n;&|()<>'"\\`\$] | \.(?!\.) | \\. | '[^']*' | "(?:[^"\\]|\\.)*"
    | \$(?![\x7b(]) | \x7b (?&bal) \x7d )* ) )
RE
  my $i = index $x, '(?<cb>'; $i > 0 && $x =~ /\)\z/ or die 'P1: $PIECE changed';
  substr($x, -1, 0) = $def; substr($x, $i, 0) = $lb;
  qr/$x/ };
my %SETOK = map +($_ => 1), qw(PS1 PS4 HOSTNAME PIPESTATUS BASH);   # shell-set names both shells let a string set (P3) [XCU 2.5.3]

our %TREECHK;   # checks applied to the whole tree, also where the base grammar accepted the string (see Large::treecheck)
# P5: [ and test are the program (coreutils), which decides every form; R1: except a literal < or > argument, which both
# shells take as a string comparison and the program refuses.  Rule F (the user, 2026-11-03; post3-0.04): where the program
# is wrong, we may do better: 's1 < s2' and 's1 > s2' alone (also after '!') are compared by the executor itself, by bytes as
# both shells (POSIX 2024 adds them); other forms with < or > stay rejected unless the caller sets the option test_lt_gt.
my $TOP = qr/^(?:!?=|==|<|>|-(?:eq|ne|lt|le|gt|ge|nt|ot|ef|a|o)|!|\()\z/;   # what may stand before an operand
$TREECHK{$_} = sub { my @a = @_; pop @a if @a && !ref $a[-1] && $a[-1] eq ']';   # [XCU test: < >: POSIX.1-2024's; compared by the executor without a PATH search: A28]
  return '' if $O{test_lt_gt};
  my @o = $a[0] && !ref $a[0] && $a[0] eq '!' ? @a[1 .. $#a] : @a;
  return '' if @o == 3 && !ref $o[1] && $o[1] =~ /^[<>]\z/;   # rule F: the executor compares (Proc::ShellSpawn::Large::b_test)
  for my $i (1 .. $#a - 1) { next if ref $a[$i] || $a[$i] !~ /^[<>]\z/ || !ref $a[$i - 1] && $a[$i - 1] =~ $TOP;
    return "'$a[$i]' between two operands in '[' or 'test' (both shells compare strings, the program [ refuses; option test_lt_gt)" }
  '' } for '[', 'test';
sub status { @_ > 1 || @_ && !ref $_[0] && ($_[0] !~ /^(?:0|[1-9][0-9]{0,2})\z/ || $_[0] > 255) ? 'unsupported exit status' : '' }   # [XCU 2.15
sub xstatus { @_ > 1 || @_ && !ref $_[0] && $_[0] !~ /^(?:0|[1-9][0-9]{0,8})\z/ ? 'unsupported exit status' : '' }   # exit: modulo 256 (P4)
  #   return, exit: above 255: undefined (exit: modulo 256, as both); leading zeros, signs: refused]
my %VIACMD = map +($_ => 1), qw(. : eval exit set shift times trap unset);   # special builtins 'command' may run (D7): their
                                                                              #   own checks [XCU command; 2.8.1 note 1]
my %CHK; %CHK = (   # literal arguments of the builtins run by the large subset: (arguments) -> reason to reject, or ''
  '.'     => sub { my @a = @_; shift @a if @a > 1 && !ref $a[0] && $a[0] eq '--'; @a == 1 ? '' : "'.' with other than one argument" },   # [XCU 2.15 dot; XBD 12.2 G10]
  exit    => \&xstatus,
  alias   => sub { (grep !ref && /=/ && !/^[A-Za-z0-9_.\-]+=/, @_) ? "unsupported 'alias' argument" : '' },   # B1 [XBD 3.10: ! % , @
    #   too: refused; '.': impl-def, as both]; a word with an
                                                                                                             #   expansion: P1
  unalias => sub { my $dd = @_ && !ref $_[0] && $_[0] eq '--'; my @a = @_[($dd ? 1 : 0) .. $#_];   # [XCU unalias; XBD 12.2 G10;
    !$dd && @a == 1 && !ref $a[0] && $a[0] eq '-a' || ($dd || @a) && !grep(ref || /^-|=/, @a) ? '' : "unsupported 'unalias' form" },   #   '--' alone: A5]
  jobs    => sub { my @a = @_; shift @a while @a && !ref $a[0] && $a[0] =~ /^-[lp]+\z/; shift @a if @a && !ref $a[0] && $a[0] eq '--';   # B3: as dash; -p, -l (rule E); '--' [XBD 12.2 G10];
    (grep ref || !/^%(?:[1-9][0-9]*|[%+-])\z/, @a) ? "unsupported 'jobs' form" : '' },  #   then %N, %%, %+, %- (post-0.04)
  times   => sub { @_ ? "unsupported 'times' form" : '' },   # [XCU 2.15 times: no operands]
  hash    => sub { my $dd = @_ && !ref $_[0] && $_[0] eq '--'; (grep ref || /^-/ && ($dd || $_ ne '-r'), @_[($dd ? 1 : 0) .. $#_]) ? "unsupported 'hash' form" : '' },   # [XBD 12.2 G10]
  type    => sub { my @a = @_; shift @a if @a && !ref $a[0] && $a[0] eq '--'; @a && !grep(ref || /^-/, @a) ? '' : "unsupported 'type' form" },   # [XCU 1.4: '--']
  ulimit  => sub { my $r = 0; my @a = @_; pop @a if @a && !ref $a[-1] && $a[-1] eq '--';   # reading one limit only: [-H|-S] [-nsctvlmdf] [--]
    for (@a) { return "unsupported 'ulimit' form (only reading a limit)" if ref || !/^-[HS]*[nsctvlmdf]?[HS]*\z/ || /^-\z/; $r += () = /[nsctvlmdf]/g }
    $r > 1 ? "unsupported 'ulimit' form (only reading a limit)" : '' },
  kill    => ($TREECHK{kill} = sub { my $p = '';   # a signal name with SIG, also -sig...: both shells refuse it, so we do too (Q1) [XCU kill:
                                                   #   names without SIG; with it: unspec: refused]
    for (@_) { next if ref; return "a 'SIG' signal name for 'kill' (both shells refuse it)" if /^-[Ss][Ii][Gg]/ || $p =~ /^-[sl]\z/ && /^SIG/i; $p = $_ } '' }),
  pwd     => ($TREECHK{pwd} = sub {   # options both shells refuse: we refuse them too (Q1); also where the base grammar accepts it [XCU pwd]
    for (@_) { last if ref($_) || !/^-/ || $_ eq '--'; /^-[LP]+\z/ or return "unsupported 'pwd' option (both shells refuse it)" } '' }),
  return  => sub { &status },   # outside a function: an error, as bash (rule E) [XCU 2.15 return: unspec: rule E]
  shift   => sub { @_ > 1 || @_ && !ref $_[0] && $_[0] !~ /^[0-9]+\z/ ? "unsupported 'shift' form" : '' },   # [XCU 2.15 shift]
  wait    => sub { (grep !ref && !/^[0-9]+\z/, @_) ? "unsupported 'wait' argument" : '' },   # [XCU wait; job IDs: subset: refused]
  umask   => sub { my @a = @_;   # -S (P4), '--' first; an octal mask or chmod's symbolic mode (post4-0.03; D7: all of it, as the executor)
    while (@a && !ref $a[0] && $a[0] =~ /^-./) { my $o = shift @a; last if $o eq '--'; $o =~ /^-S+\z/ or return "unsupported 'umask' form" }
    my $cl = qr/[ugoa]*(?:[-+=](?:[ugo]|[rwxXst]*))+/;   # [XCU umask; chmod symbolic_mode; XBD 12.2 G10]
    @a > 1 || @a && !ref $a[0] && $a[0] !~ /^(?:[0-7]{1,4}|$cl(?:,$cl)*)\z/ ? "unsupported 'umask' form" : '' },
  command => sub { my $f = $_[0] // return q{};   # command alone; command -v NAME; command [-p] PROGRAM ...: no builtin
    my $dp = $f eq '-p' and shift, $f = $_[0] // return "unsupported 'command' form";            # -p (P4)
    return $CHK{$f} ? $CHK{$f}->(@_[1 .. $#_]) : '' if !ref $f && !$dp && $VIACMD{$f};   # a special builtin (D7)
    ref $f || $f eq '-v' && @_ == 2 || $f !~ /^-/ && (!$OWN{$f} || $REGBI{$f} && !$dp) && !$LBI{$f} ? '' : "unsupported 'command' form" },
  getopts => sub { @_ < 2 ? "'getopts' without a variable name" : ref $_[1] ? ''   # [XCU getopts]
    : $_[1] =~ /^$NM\z/ ? vname($_[1], $AP) && '' : "unsupported 'getopts' name" },
  unset   => sub { my $f = ($_[0] // '') =~ /^-[vf]\z/ && shift;   # [XCU 2.15 unset; -fv, '--': from expansions only, A4 or as dash]
    @_ or return "'unset' without a name";
    for (@_) { if (ref) { return "unsupported 'unset' argument" if grep +(ref ? $$_[0] eq '*' && $$_[1] : $_) =~ /[\[\]]/, @$_; next }   # foo[$i]: bash's array
               /^$NM\z/ or return "unsupported 'unset' argument"; $f eq '-f' or $UNSET{vname($_, $AP)} //= $AP } '' },
  set     => sub { @_ or return "'set' without arguments (it lists)";   # [XCU 2.15 set; listing: subset: refused]
    while (defined(my $o = shift)) { return '' if ref $o || $o eq '--' || $o !~ /^[-+]/;   # operands follow
      if ($o =~ /^[-+]o\z/) { my $n = shift; return '' if ref $n;
        $SETO{$n // ''} || ($n // '') =~ /^(?:vi|emacs)\z/ || ($n // '') eq 'history' && ($O{interactive} // 'nop') ne 'reject'
          or return "unsupported 'set -o' form" }                            # B2: vi, emacs, history do nothing here
      elsif ($o !~ /^[-+][eufCab]+\z/ && $o ne '+m') { return "unsupported 'set' option '$o'" } } '' },   # -b, +m: nothing (P6) [XCU set;
                                                                                    #   -h -m -n -v -x: subset: refused]
  trap    => sub { my @a = @_; shift @a if @a && !ref $a[0] && $a[0] eq '--';   # [XCU 2.15 trap; XBD 12.2 G10]
    @a or return "'trap' without operands (it lists)";
    my $x = $a[0]; return "unsupported 'trap' form" if !ref $x && $x =~ /^-./;   # -p: lists
    shift @a unless !ref $x && $x =~ /^[0-9]+\z/;   # a number first: every operand a condition, reset (D7); else an action, and
    return 'trap action outside the subset'      #   the conditions (none: nothing to do, D7) [XCU 2.15 trap]
      if !ref $x && $x =~ /\S/ && $x ne '-' && $x !~ /^[0-9]+\z/ && ref large($x, %O, nolineno => 1) ne 'ARRAY';
    (grep !ref && !trapsig($_), @a) ? "unsupported signal for 'trap'" : '' });

sub large {   # the large grammar: Proc::ShellSubset::parse with replacements
  my ($s, %o) = @_; no warnings 'redefine'; my $chk = delete $o{check}; $o{fdmulti} //= 1;   # rule E: as bash [XCU 2.7: one or more digits]
  my $why = $s =~ /\0/ ? ['NUL character', $-[0]] : $chk && $chk->($s) ? [$chk->($s), 0] : undef;
  my ($t, $map, @hd) = $why ? () : eval { hdcut($s) }; $why //= $@ if ref $@;
  return { error => $$why[0], pos => $$why[1], last => 0, tree => [] } if $why;
  local (@HD, $FUNC, $NOAT, %LOC, %UNSET, $FORALL, $RLIT, $P24) = (@hd); ($FUNC, $FORALL, $RLIT, $P24) = (0, 1, 1, 1);
  local %FDEF = map +($_ => 1), grep $OWN{$_} || $LBI{$_} || $CHK{$_} || $TREECHK{$_},   # 3A: names with checks of their own;
    $s =~ /(?:^|[\s;&|(){}])($NM)[ \t]*\([ \t]*\)/g;                       #   a loose scan: a false hit only defers checks
  local %BI = %LBI; local %SH = %SH; delete @SH{qw(IFS OPTIND OLDPWD PPID)};   # PPID: both shells set it (post4-0.03)
  local ($SUBLOOP, $LN, $SRC, $LOFF, $CUT, $NLP, @ASH) = (0, $s =~ /LINENO/ && !$o{nolineno}, $s, $o{lineoff} // 0, 0); $LN ? delete $SH{LINENO} : ($SH{LINENO} = 1);   # G8: not in eval or trap text
  delete $SH{UID} if $s =~ /(?:^|[\s;&|(){}])UID=/;   # G15 (rule E, as dash): an ordinary variable where the text sets it [not POSIX: bash's UID]
  local $TILDEPW = 1;   # G16 (rule E, as bash): ~ without HOME is the home in the password file [XCU 2.6.1: HOME unset: unspec: G16]
  local *shell = sub { local $SUBLOOP = $SUBLOOP + ($LOOP // 0); $o_shell->(@_) };
  delete @BI{@INTER} unless ($o{interactive} // 'nop') eq 'reject';
  local %ALIAS = map +($_ => [[0, $o{aliases}{$_}]]), keys %{$o{aliases} // {}}; local (@AEXP, $ANEXT);
  local *P = sub { my $p = shift; $M ? $$M[$p] // $$M[-1] : $map ? $$map[$p] // $$map[-1] : $p };
  local *simple = \&l_simple; local *command = \&l_command; local *dollar = \&l_dollar; local *redir = \&l_redir;
  local *arith = \&l_arith; local *vname = \&l_vname; local *word = \&l_word; local *xc = sub {};
  local *bq = sub { local $NOAT; &$o_bq };   # a $( ) or `...` starts afresh
  local $PIECE = $LPIECE;
  my $r = parse($t, %o);
  if (ref $r eq 'ARRAY') {   # bodies read for a << that turned out to be text; unset of a name some function made local
    @HD && !$CUT and return { error => 'here-document body not used', pos => $HD[0][2], last => 0, tree => $r };   # [XCU 2.3: an io_here's body: refused when
                                                                                                                  #   the grammar did not read the << as one]
    my ($n) = grep $LOC{$_}, sort { $UNSET{$a} <=> $UNSET{$b} } keys %UNSET;
    return { error => "unset of '$n', which a function makes local", pos => $UNSET{$n}, last => 0, tree => $r } if $n }
  $r->{last} = $$map[$r->{last}] if ref $r eq 'HASH' && $map;
  $r }

my $HDQ = qr/\G(?: (?<bn>\\\n) | \\. | (?<cq>") | \$\(\((?<ar>(?:[^()]++|\((?&ar)\))*)\)\) | (?<op>\$\() | (?<bq>`) | [^"\\\$`]+ | . )/sx;   # inside "..."
my $HCODE = qr/\G(?: \$'(?:[^'\\]|\\.)*' | '[^']*' | (?<oq>") | (?<bn>\\\n) | \\. | \$\(\((?<ar>(?:[^()]++|\((?&ar)\))*)\)\)
       | (?<![^ \t\n;&|()<>])\#[^\n]* | <<(?!<)(?<t>-?)[ \t]*(?<d>$DELIM) | (?<nl>\n) | (?<op>\$?\() | (?<cl>\))
       | (?<bq>`) | [^'"\\\$#<\n()`]+ | . )/sx;
sub hdcut {   # cut out the here-document bodies, and each \-newline outside '...' and comments (D2): [XCU 2.3; 2.2.1; 2.7.4]
  my $s = shift; my (@pend, @hd, $t, @m, $inbq, @st, $cut); my ($at, $depth) = (0, 0);   #   (the rest, its
  my $skip = sub { my ($from, $to) = @_; $t .= substr $s, $at, $from - $at; push @m, $at .. $from - 1;   # position
    ($at, $cut) = ($to, 1) };                                                                     # map or undef, bodies)
  while (@st && $st[-1] eq 'q' ? $s =~ /$HDQ/gc : $s =~ /$HCODE/gc) {   # @st: open "...", as 'q', and the depths of $(
    if (defined $+{bn}) { $skip->($-[0], pos $s) }                       #   opened in them
    elsif (defined $+{ar}) { my ($i, $e) = ($-[0], pos $s);             # \-newline inside $(( ))
      $skip->($i, $i + 2), $i += 2 while ($i = index $s, "\\\n", $i) >= 0 && $i < $e }
    elsif (defined $+{oq}) { push @st, 'q' }
    elsif (defined $+{cq}) { pop @st }
    elsif (defined $+{d}) {   # [delimiter as written, <<-, position, depth in ( and $(]
      die [$inbq ? 'here-document inside backquotes' : 'here-document delimiter with an expansion', $-[0]] if $inbq || $+{d} =~ /\$/;   # [XCU
        # 2.6.3: in backquotes: undefined; 2.7: expansions of the delimiter: unspec: refused]
      push @pend, [$+{d}, $+{t}, $-[0], $depth] }
    elsif (defined $+{op}) { push @st, $depth if @st && $st[-1] eq 'q'; $depth++ }
    elsif (defined $+{cl}) { $depth--; die ["here-document in a '(' or '\$(' that ends on its line", $pend[-1][2]] if @pend && $depth < $pend[-1][3];   # [XCU 2.3: unspec]
                             pop @st if @st && $st[-1] ne 'q' && $st[-1] == $depth }
    elsif (defined $+{bq}) { $inbq = !$inbq }
    elsif (defined $+{nl} && @pend) {
      my $b0 = pos $s; $t .= substr $s, $at, $b0 - $at; push @m, $at .. $b0 - 1;
      for (splice @pend) {   # body: [delimiter as written, Word (string) or [text, map], position]
        my ($raw, $tab, $p) = @$_; my ($body, $cont, @bm) = ('');
        my $lit = $raw =~ /['"\\]/;
        (my $d = $raw) =~ s{'([^']*)'|"((?:[^"\\]|\\.)*)"|\\(.)}{$1 // (defined $2 ? $2 =~ s/\\([\$`"\\])/$1/gr : $3)}gse;
        while (1) {
          $s =~ /\G([^\n]*)(\n?)/gc && ($1 ne '' || $2 ne '') or die ['unterminated here-document', $p];   # [XCU 2.7.4: should be an error: refused]
          my ($line, $nl, $c0) = ($1, $2, $-[1]);
          if ($tab && !$cont) { $line =~ s/^(\t*)//; $c0 += length $1 }   # <<-: tabs after line continuation [XCU 2.7.4]
          last if !$cont && $line eq $d;   # not right after a continuation; the end of the string: a newline [XCU 2.7.4]
          $cont = !$lit && $nl && $line =~ /(?<!\\)(?:\\\\)*\\\z/;   # an unquoted body joins a line ending in \ [XCU 2.7.4]
          $body .= $line . $nl; push @bm, $c0 .. $c0 + length($line . $nl) - 1 }
        push @hd, [$raw, $lit ? $body : [$body, [@bm, pos $s]], $p] }
      $at = pos $s } }
  @hd || $cut or return $s;
  $t .= substr $s, $at; push @m, $at .. length($s);
  ($t, \@m, @hd) }

sub settable {   # post-0.04: a name known only at run time (read $v, export "$v"): may the large subset set it?
  my $n = shift; return 0 unless $n =~ /^$NM\z/ && $n !~ /^(?:CDPATH|PPID|LINENO)\z/;
  return 1 if $SETOK{$n};
  local %SH = %SH; delete @SH{qw(IFS OPTIND OLDPWD PPID UID)};   # as large() does (UID: G15, where a string sets it)
  local %O; eval { name($n, 0); 1 } }
sub l_vname { my ($n, $p) = @_; E("assignment to '$n'", $p) if $n =~ /^(?:CDPATH|PPID|LINENO)\z/; $SETOK{$n} ? $n : name($n, $p) }   # HOME: post-0.04
  # [XCU 2.5.3: PPID, LINENO: an assignment: unspec: refused; CDPATH: subset: refused]

sub l_word { local $NOAT = $NOAT || $_[0] =~ /[er]/; &$o_word }   # a setting's value, a redirection target

sub at_in { my $w = shift; ref $w and grep ref && $$_[0] =~ /^"?\$\{?\z/ && $$_[1] eq '@', @$w }   # [XCU 2.5.2 @: no field splitting: unspec]

sub bqdq {   # after '`' inside "${...}" or a here-document: \" there is " in bash, \" in dash [XCU 2.2.3, 2.7.4: unspec: refused]
  my $p = shift; /\G((?:[^`\\]|\\.)*)/s and $1 =~ /\\"/ and E('\\" in backquotes here (dash and bash differ)', $p) }

sub l_command {   # NAME() COMPOUND-COMMAND is a function definition (F1); anything else as in Proc::ShellSubset [XCU 2.9.5; 2.10 function_definition]
  my $pl = shift; my $p = pos;
  unless (/\G($NM)$B\($B\)$BN/gc) {
    my $i = @$pl; my $c = $o_command->($pl);
    $pl->[$i]{line} = lineof($p) if $LN && ref $pl->[$i] eq 'HASH';   # G8: the line where the command starts
    E("'\$\@' as the word of 'case'", $p) if ref $c && exists $c->{case} && at_in($c->{case});   # joined: IFS or blank
    return $c }
  my $n = $1; E("function named '$n'", $p) if $KW{$n} || $NOFN{$n};   # [XCU 2.10.2 r8; 2.9.5: not a special builtin]
  /\G(?=[{(]|(?:if|while|until|for|case)$END)/ or E('function body not a compound command', pos);   # [XCU 2.10 function_body]
  my @b; push @$pl, my $c = { func => $n, body => \@b }; local $FUNC = $FUNC + 1; local ($LOOP, $SUBLOOP) = (0, 0);
  { local $OPEN[@OPEN] = \@b; $o_command->(\@b) } $c->{body} = $b[0];
  $c }

sub l_simple {
  my $pl = shift; my (@env, @np, @av, @ap, @r, $kw, @dv); my $p0 = pos;   # @dv: NAME, Word or undef (declarations)
  if (%ALIAS) { /\G[ \t]*/gc; alias_expand(); $p0 = pos }                 # B1: an alias as the command name [XCU 2.3.1]
  push @$pl, my $c = { argv => \@av }; local $OPEN[@OPEN] = \@av;
  while (/\G$B/gc, !/\G(?=[;&|()\n]|\z)/) {
    my $p = pos;
    if (defined $ANEXT && $p >= $ANEXT) { undef $ANEXT; next if alias_expand() }   # the word after an alias ending in a blank
    E("unexpected '$1'", $p) if !@av && /\G([{}])$END/;   # '{' or '}' as a command name: a reserved word, not text (P1) [XCU 2.4]
    E("'{NAME}' before a redirection (bash: a named descriptor)", $p) if /\G\{$NM\}[<>]/;   # exec {fd}>f (P1) [XCU 2.7: impl-def: refused]
    if (my $r = redir()) { push @r, $r }
    elsif (!@av and /\G($NM)(\+?)=/gc) { E("'$1+='", $p) if $2; my $n = $1; push @np, $n, $p; push @env, $n, word(q{e}) }
    elsif (@av && $kw =~ /^(?:export|readonly|local)\z/) {                 # NAME[=value]: no splitting (F5) [XCU 2.9.1.1 2: declaration
                                                                           #   utilities, known lexically; local: not POSIX, as both]
      if ($kw eq 'export' && /\G(?|"\$(?|\{($NM)\}|($NM))"()$END|\$(?|\{($NM)\}|($NM))(?:(=)|$END))/gc) {   # export $v[=value], "$v": the name at run time (P4)
        # [XCU 2.9.1.1 2: no assignment in isolation: regular expansion]
        my ($v, $eq) = ($1, $2); my $w = $eq ? word(q{a}) : undef;      #   the shells split an unquoted value, and
        E("unsupported 'export' value (not an assignment: split, no ~)", $p)   #   do not expand ~ in it
          if ref $w && grep ref && ($$_[0] !~ /^"/ || $$_[0] eq '~'), @$w;
        push @dv, [['"$', name($v, $p)]], $w; next }
      /\G($NM)(?:(=)|$END)/gc or E("unsupported '$kw' argument", $p);
      my ($n, $eq) = ($1, $2);
      E("'$kw $n' without a value (dash sets it, bash does not)", $p) if $SETOK{$n} && !$eq;
      push @dv, vname($n, $p), $eq ? word(q{e}) : undef }
    else { push @av, word('a'); push @ap, $p; $kw //= substr $_, $p, pos() - $p } }
  vname(@$_) for pairs @np;                                              # settings may outlast special builtins [XCU 2.9.1.2]
  if (!@av) {   # settings alone, redirections alone (D2), or both: dash redirects before it expands the values,
    @env || @r or E('missing command', $p0);                             #   bash after; so both only with no $ or `
    E("'&>' (dash: '&', then a redirection; bash: both outputs)", $p0 - 1) if !@env && $p0 && substr($_, $p0 - 1, 2) eq '&>' && substr($_, $p0 - 2, 1) ne '&';   # [XCU 2.9.3.1:
      # '&' then '>f'; bash's &>: not POSIX: refused]
    E("an input redirection without a command (bash: \$(<file) reads the file)", $p0) if !@env && grep $$_[1] =~ /^</, @r;   # [XCU 2.6.3:
      # redirections alone in $( ): unspec: refused]
    # settings with redirections and a $, ` or here-document: redirected first, as dash and POSIX (rule E) [XCU 2.9.1.1 3, 4: may be reversed]
    return %$c = (@env ? (set => \@env) : (argv => []), @r ? (redir => \@r) : ()) }
  E("keyword '$kw'", $ap[0]) if $KW{$kw};                                # also when it is a pattern, as [[ is
  E("'NAME[' as a command (bash reads an array)", $ap[0]) if $kw =~ /^$NM\[/;   # [not POSIX: bash's arrays: refused]
  if (!ref $av[0] && $av[0] eq 'exec') {                                 # anywhere: it ends the shell (F3)
    shift @av; shift @ap;
    if (!@av) { @r && !@env or E("'exec' without a command", $p0); return %$c = (exec => 1, redir => \@r) }
    E("unsupported 'exec' form", $ap[0]) if !ref $av[0] && ($av[0] =~ /^-/ || $OWN{$av[0]} || $LBI{$av[0]});   # [XCU 2.15 exec: a non-built-in utility]
    $c->{exec} = 1 }
  elsif (!ref($av[0]) && $FDEF{$av[0]}) { $c->{fn} = 1 }                # 3A: maybe a function; else the builtin's checks at run time
  elsif (!ref(my $n = $av[0])) {                                          # a literal name; else decided at run time
    local $AP = $ap[0];
    if ($n =~ /^(?:break|continue)\z/) {
      E("'$n' outside a loop", $AP) unless $LOOP + $SUBLOOP;   # in a subshell inside a loop: it ends the subshell (as dash) [XCU break: unspec]
      E("unsupported '$n' form", $AP) if @env || @r || @av > 2 || @av == 2 && $av[1] !~ /^[1-9][0-9]*\z/ }   # N > the loops: the
                                                                           #   outermost (D7) [XCU break, continue]
    elsif ($n eq 'read') {   # read [-r] [-d DELIM] [-p PROMPT] [--] NAME..., grouped, as the executor reads them (-p: P6)
      my $i = 1;   # [XCU read OPTIONS; XBD 12.2 G5, G10; -p: not POSIX, as both]
      while (!ref $av[$i] && ($av[$i] // '') =~ /^-(.+)\z/s) { my $o = $1; $i++; last if $o eq '-';
        $o =~ /^r*(?:([dp])(.*))?\z/s or E("unsupported 'read' option", $ap[$i - 1]);
        next unless $1; my $v = length $2 ? $2 : $av[$i++];
        defined $v or E("'read -$1' without its argument", $ap[$i - 2]);
        E("'read -d' with a delimiter of more than one byte", $ap[$i - 1]) if $1 eq 'd' && !ref $v && length $v > 1 }
      $i <= $#av or E("'read' without a variable name", $AP);
      for my $j ($i .. $#av) {
        if (ref $av[$j]) { E("unsupported 'read' argument", $ap[$j]) if grep +(ref ? $$_[0] eq '*' && $$_[1] : $_) =~ /[\[\]]/, @{$av[$j]}; next }   # a name from an
        $av[$j] =~ /^$NM\z/ or E("unsupported 'read' argument", $ap[$j]); vname($av[$j], $ap[$j]) } }       #   expansion: checked at run time (post-0.04)
    elsif ($BI{$n}) { E("builtin '$n'", $AP) }
    elsif ($n =~ /^(?:export|readonly|local)\z/) {
      @dv && !@env && !@r or E(@dv ? "settings or redirections on '$n'" : "'$n' without arguments, or quoted", $AP);
      if ($n eq 'local') { $FUNC or E("'local' outside a function", $AP);   # [not POSIX: local, as both]
        E("'local NAME' without a value", $AP) if grep !defined, pairvalues @dv; $LOC{$_->[0]} = 1 for pairs @dv }
      return %$c = ($n => \@dv) }
    elsif ($n eq 'cd') {                                                   # cd [-L|-P]... [--] [DIR] (P6: the last of -L, -P counts)
      my ($i, $phys, $dd) = (1, 0, 0);   # -e: no effect here (cd -P fails when it cannot tell the path) [XCU cd OPTIONS -e]
      while (!ref $av[$i] && ($av[$i] // '') =~ /^-[LPe]+\z/) { $phys = $1 eq 'P' if $av[$i] =~ /.*([LP])/; $i++ }
      if ($i > 1 && !ref $av[$i] && ($av[$i] // '') eq '--') { $i++; $dd = 1 }
      !@env && !defined $ENV{CDPATH} && (ref $av[$i] || ($av[$i] // '') !~ /^-./ && ($i == 1 || ($av[$i] // '') ne '-'))
        or E('unsupported cd form', $AP);                                  # 'cd -' is allowed (F12), but not after options
      return %$c = (cd => $av[$i], $phys ? (cd_p => 1) : (), $dd ? (cd_dd => 1) : (),   # X80: every operand word kept, for the
        @av > $i + 1 ? (cd_more => [@av[$i + 1 .. $#av]]) : (), @r ? (redir => \@r) : ()) }   # executor to expand; then more than one
                                                                           # operand is an error, as bash (rule E, X54)
    if (my $chk = $CHK{$n}) { E($_, $AP) for grep $_, $chk->(@av[1 .. $#av]) }   # (the builtins' own marks: %CHK)
    if ($n eq 'unalias' || $n eq 'alias' && grep ref || /=/, @av[1 .. $#av]) {                     # listing: anywhere
      (grep ref, @av[1 .. $#av]) ? ($CUT = 1) : alias_def($n, $p0, \@env, \@r, @av[1 .. $#av]) } }   # P1: known only when it runs
  $c->{env} = \@env if @env; $c->{redir} = \@r if @r;
  $c }

sub alias_at { my ($n, $p) = @_; my $v; for (@{$ALIAS{$n} // []}) { last if $$_[0] > $p; $v = $$_[1] } $v }
sub alias_expand {   # B1: if the word at pos is an alias in force here, put its value in its place in the text; 1 if so [XCU 2.3.1]
  my $p = pos; @AEXP = grep $$_[1] > $p, @AEXP;
  /\G([A-Za-z0-9_.\-]+)(?=[ \t\n;&|()<>]|\z)/ or return 0; my $n = $1;
  return 0 if grep $$_[0] eq $n, @AEXP;                               # not again inside its own value [XCU 2.3.1]
  my $v = alias_at($n, $p); return 0 unless defined $v;
  E("alias '$n' whose value starts with a keyword", $p) if $v =~ /^[ \t]*(\S+)/ && $KW{$1};   # [subset: refused]
  substr($_, $p, length $n) = $v; pos = $p; push @AEXP, [$n, $p + length $v]; push @ASH, [$p + length $v, length($v) - length $n];
  $ANEXT = $v =~ /[ \t]\z/ ? $p + length $v : undef; 1 }   # [XCU 2.3.1: a value ending in a blank: the next word too]
sub alias_def {   # B1: alias NAME=VALUE / unalias: only as a whole top-level command, so that it surely runs before
  my ($n, $p0, $env, $r, @a) = @_;                                    #   the lines after it, where the aliases hold
  my $before = substr $_, 0, $p0;
  return $CUT = 1   # P1 (the user, 2026-11-03: "go with better aliases"): whether it runs is known only when it runs,
    unless @OPEN == 4 && !$FUNC && !@$env && !@$r && $before =~ /(?:\A|\n|[^;];)[ \t]*\z/ && /\G[ \t]*(?:#[^\n]*)?(?:\n|;(?!;)|\z)/;   #   so the text after
  my $e = index $_, "\n", pos; $e = length($_) + 1 if $e < 0;          # from the next line on
  if ($n eq 'alias') { for (@a) { push @{$ALIAS{$1}}, [$e, $2] if /^([^=]+)=(.*)\z/s } }
  else { shift @a if @a && $a[0] eq '--'; push @{$ALIAS{$_}}, [$e, undef] for @a && $a[0] eq '-a' ? keys %ALIAS : @a } }

sub l_redir {   # Proc::ShellSubset's, plus here-documents (F4) [XCU 2.7, 2.7.4]
  my $p = pos;
  E('process substitution (bash)', $p) if /\G[<>]\(/;
  E('here-string (bash)', $p) if /\G[0-9]*<<</;   # [not POSIX: bash, refused]
  /\G([0-9]*)(<<-?|>>|<>|>\||<&|>&|<|>)$B/gc or return;
  E('target followed by a redirection operator (dash: a descriptor)', pos) if /\G[0-9]+[<>]/;   # x >&2>f (U4)
  my ($n, $op) = ($1, $2);
  E('multi-digit descriptor', $p) if length $n > 1 && !$O{fdmulti};
  my $fd = length $n ? 0 + $n : $op =~ /^</ ? 0 : 1;
  return [$fd, $op, /\G([0-9-])$END/gc ? $1 : E("'$op' takes one digit or '-'", pos)] if $op =~ /&/;
  return [$fd, $op, word('r')] if $op !~ /^<</;
  /\G($DELIM)/gc or E('missing here-document delimiter', pos);
  my $h = shift @HD; $h && $$h[0] eq $1 or E('here-document body not found', $p);
  my $bd = $$h[1]; ref $bd or return [$fd, '<<', $bd];                   # quoted delimiter: the body is literal [XCU 2.7.4]
  my @s; local $_ = $$bd[0]; local $M = $$bd[1]; local $NOAT = 1;        # as inside "...", but " is ordinary [XCU 2.7.4]
  until (/\G\z/gc) {
    next if /\G\\\n/gc;
    if    (/\G(?:([^\\\$`]+)|\\([\$`\\])|(\\))/gc) { push @s, $+ }
    elsif (/\G([\$`])/gc) { my $x = $1; bqdq(pos() - 1) if $x eq '`'; push @s, $EX{$x}->('"', pos() - 1) } }
  [$fd, '<<', mkword(@s)] }

sub l_dollar {   # after '$': Proc::ShellSubset's forms, plus $1 $# $@ $* $$ and all POSIX ${...} forms (F1, F2, F9) [XCU 2.6.2; 2.5]
  my ($q, $p) = @_;
  return '$' unless /\G[A-Za-z_0-9{(@*#?\$!\[-]/ or !$q && /\G['"]/;
  return [$q . '$((', arith($p)] if /\G\(\(/gc;
  if (/\G\(/gc) { local $NOAT; my $l = shell(')', []); /\G\)/gc; return [$q . '$(', $l] }
  if (/\G(?|\{($PN)\}|($NM|[0-9?!#\$@*]))/gc) {
    E("'\$\@' where it is not split (dash joins with IFS, bash with blanks)", $p) if $1 eq '@' && $NOAT;   # [XCU 2.5.2 @: unspec]
    return [$q . '$', name("$1", $p)] }
  return [$q . '${#', name("$1", $p)] if /\G\{#($NM|[0-9]+|[#?!\$])\}/gc;   # ${##} ${#?} ${#!} ${#$}: both shells (post-0.04)
  if (!/\G\{#/ && /\G\{($PN)(:?[-+=?]|%%?|##?)/gc) {                    # not ${##} ${#-} ...: lengths in sh [XCU 2.6.2: with @ *: unspec,
                                                                           #   rule E (G4); # with a missing word: ${#}]
    my ($n, $op) = ($1, $2);

    E("'\$\@' where it is not split (dash joins with IFS, bash with blanks)", $p) if $n eq '@' && $NOAT;
    $op =~ /=/ ? $n =~ /^$NM\z/ ? vname($n, $p) : E("assignment to '\$$n'", $p) : name($n, $p);   # [XCU 2.6.2 =: variables only]
    local $NOAT = $NOAT || $q || $op =~ /=/;
    return [$q . '${', $n, $op, pword($q, $op =~ /[%#]/)] }
  E(/\G['"\[]/ ? 'bash-only $ form' : 'unsupported parameter form', $p) }

sub pword {   # the Word of ${NAME OP word}, up to its '}'; $pat: a % or # form, whose Word is a pattern [XCU 2.6.2; 2.2.3: in "${...}" ' is
              #   ordinary, \ escapes $ ` " \ } newline; " inside: unspec, as both (quotes); the 4 pattern forms: the outer "..." no effect]
  my ($q, $pat) = @_; my @s;   # [kind, text]: u(nquoted) q(uoted) g(lob character) x(pansion)
  until (/\G\}/gc) {
    my $p = pos;
    next if /\G\\\n/gc;
    if    (/\G([^"'\\~*?\[{}\$`\n]+)/gc) { push @s, [u => $1] }
    elsif (/\G([\$`])/gc) { my $x = $1; bqdq($p) if $x eq '`' && $q;   # X41: in a pattern the outer "..." does not quote
      push @s, [x => $EX{$x}->($pat ? '' : $q, $p)] }                    #   an expansion's characters (POSIX; both shells)
    elsif (/\G\\(.)/sgc) { my $c = $1; push @s, $q && !$pat && $c !~ /[\$`"\\}]/ ? [u => "\\$c"] : [q => $c] }
    elsif (/\G'/gc) { push @s, $q && !$pat ? [u => "'"] : /\G([^']*)'/gc ? [q => $1] : E('unterminated quote', $p) }
    elsif (/\G"/gc) { push @s, [q => '']; dq(\@s, $p) }
    elsif ($pat && /\G([*?])/gc) { push @s, [g => $1] }
    elsif ($pat && /\G\[/gc) { push @s, /\G(!?\]?[^\] \t\n;&|()<>'"\\\$`{}^\/,]*\])/gc ? [g => "[$1"]
                                 : bracket(\@s, $p, '') ? () : [u => '['] }   # quotes, expansions inside (post4-0.04; X41: active)
    elsif (!$pat && /\G([*?\[])/gc) { push @s, [u => $1] }   # ${x:-a?}: active only where the ${...} is unquoted (post4-0.04)
    else  { E(/\G\z/ ? "unterminated '\${'" : 'unsupported character in a ${...} word', $p) } }   # ~ { }: subset: refused
  my $k = join '', map $$_[0], @s; my @v;
  if ($pat) { push @v, defined $1 ? ['*', join '', map $$_[1], splice @s, 0, length $1] : (shift @s)->[1]
                while $k =~ /([ug]*g[ug]*)|./g }
  else { while ($k =~ /(q+)|./g) { my $t = join '', map $$_[1], my @x = splice @s, 0, length($1 // 1);
           push @v, !defined $1 ? $x[0][1] : $q ? $t : ["'", $t] } }   # quoted text in an unquoted ${...}: not split
  mkword(@v) }

sub l_arith {   # after '$((': the grammar with assignments; a variable assigned to must be assignable.  $( ), `...`, [XCU 2.6.4]
  my $p = shift; my ($t, $d, @w) = ('', 0, '');   # ${#NAME} and $((...)) inside are expanded first (P2): then the Word
  until (!$d && /\G\)\)/gc) {                      # of the text and those Parts, else the text alone
    if    (/\G([^()\$`]+)/gc) { $t .= $1; $w[-1] .= $1 }
    elsif (/\G\(/gc) { $d++; $t .= '('; $w[-1] .= '(' }
    elsif (/\G\)/gc) { --$d >= 0 or E('bad arithmetic expression', $p); $t .= ')'; $w[-1] .= ')' }
    elsif (/\G(\$(?:\{(?:$NM|[0-9]+|[?!#\$])\}|$NM|[0-9?!#\$]))/gc) { $t .= $1; $w[-1] .= $1 }   # substituted as text
    elsif (/\G(?=\$\(|\$\{#|`)/) { my $x = /\G\$/gc ? '$' : /\G`/gc && '`';
      push @w, $EX{$x}->('"', pos() - 1), ''; $t .= '1' }   # the grammar sees an operand
    else { E('bad arithmetic expression', $p) } }
  "$t" =~ /^((?&e))(?&w)\z$ARITH/ && $t !~ /\+\+|--/ or E('bad arithmetic expression', $p);
  while ($t =~ /\b($NM)(?=[ \t\n]*(?:<<|>>|[-+*\/%&^|])?=(?!=))|\b($NM)/g) { defined $1 ? vname("$1", $p) : name("$2", $p) }
  @w > 1 ? [grep ref || length, @w] : $w[0] }

1;
__END__

=head1 NAME

Proc::ShellSubset::Large - parse as much of POSIX sh as dash and bash run alike (EXPERIMENTAL)

=head1 SYNOPSIS

  use Proc::ShellSubset::Large;
  my $t = Proc::ShellSubset::Large::parse('f() { local x=$1; echo "${x%.c}"; }; for a; do f "$a"; done');
  if (ref $t eq 'ARRAY') { ... }                        # the tree
  else { warn "$t->{error} at $t->{pos}\n" }            # outside the subset

=head1 DESCRIPTION

The largest of the three parsers.  It takes what L<Proc::ShellSubset> takes
with all its options for compound commands on, and a much wider grammar
besides: most of the shell language of POSIX, as far as dash and bash run it
alike, and two forms of POSIX.1-2024 that dash 0.5.12 does not have yet.  It
is part of the distribution Proc-Spawner, whose L<Proc::ShellSpawn> runs the
trees: C<Proc::ShellSpawn::run($tree)>, or C<run($string)>, which calls the
parser itself.  Nothing is exported.

Where dash and bash run a construct differently, the parser takes it only if
one of the two ways is plainly the logical one, or if POSIX.1-2024 decides;
then that way is what L<Proc::ShellSpawn> does.  Otherwise it refuses the
construct, so that the caller can give the string to F</bin/sh>.  The
choices are listed, one by one, in
F<doc/large-subset/large-subset-logical.md>.

=head1 FUNCTIONS

=head2 parse

  my $tree_or_error = Proc::ShellSubset::Large::parse($string, %options);

Returns the tree, or the error hash, as L<Proc::ShellSubset/parse> does.
It first gives the string to L<Proc::ShellSubset>, always with C<if>,
C<while>, C<for>, C<case>, C<read>, C<assign> and C<param_ops> on, whatever
the caller gives for these (an C<< if => 0 >> has no effect).  The caller's
other options hold for both grammars.  Only if that parser refuses the
string does it
parse the string again, by the wider grammar.  So a string that the smaller
parser takes has, as a rule, the same tree here.  There are three
exceptions:

=over 4

=item *

Either tree is checked once more: the arguments of C<test>, C<[>, C<kill> and
C<pwd>, where they are written in the string, for forms that dash and bash
run differently (the table "Builtins" of
F<doc/large-subset/large-subset-spec.md> has them).  So a few strings that
the smaller parser takes are refused here (C<< test a \< b -a c >>, unless the
option C<test_lt_gt> is given).

=item *

A string that has the word C<alias>, and any string when the option
C<aliases> is given, goes to the wider grammar at once.

=item *

A redirection to or from a name under F</dev/tcp/> or F</dev/udp/> is
refused: bash would open a network connection.

=back

The options are those of L<Proc::ShellSubset/parse>, with two differences:
C<brace> is ignored (brace expansion is bash's alone), and C<fdmulti> is on
unless the caller gives it as C<0>.  The parser has five more options; the
second, third and fourth are for the use of L<Proc::ShellSpawn>, and a
program that only parses does not need them.

=over 4

=item C<< interactive => 'nop' | 'dash' | 'reject' >>

What to do with the commands that make sense only in an interactive shell
(C<history>, C<fc>, C<bind>, C<help>, C<compopt>, C<logout>, and
C<set -o history>): C<reject> refuses them; C<nop> (the default) and C<dash>
both take them.  For the parser the last two are the same; what the
commands then do when the tree is run is decided by the option of the same
name of L<Proc::ShellSpawn/run>.

=item C<< aliases => { NAME => VALUE, ... } >>

Aliases that are already defined when the string starts.  L<Proc::ShellSpawn>
gives them when it parses the text of C<eval> or of C<.>.

=item C<< nolineno => 1 >>

Refuses C<$LINENO>.  L<Proc::ShellSpawn> sets it for the text of C<eval> and
of a trap's action.

=item C<< lineoff => N >>

The number of lines that come before the string in a longer text, so that
C<$LINENO> counts from there.  L<Proc::ShellSpawn> gives it when it parses
the rest of a text (the node C<rest> under L</THE TREE>).

=item C<< test_lt_gt => 1 >>

The programs C<test> and C<[> do not know C<< < >> and C<< > >>; dash and bash
compare two strings with them.  So the parser looks at the arguments of
C<test> and C<[>, and without this option takes these two only in the plain
comparisons C<< s1 < s2 >> and C<< s1 > s2 >> (also after C<!>), which
L<Proc::ShellSpawn> does itself.  With the option every form is taken; that
suits an executor whose C<test> knows the two, as the one inside Perl of
L<Proc::ShellSpawn::Programs> does.

=back

=head1 THE SUBSET

In outline; the rules in full are in
F<doc/large-subset/large-subset-spec.md>, section 3.

Taken, besides what L<Proc::ShellSubset> takes:

=over 4

=item *

function definitions (C<f() { ...; }>), with C<local> and C<return>;

=item *

the positional parameters and C<$#>, C<$@>, C<$*>, C<$$>, C<$0>, with
C<shift> and C<set>; C<for NAME> without C<in>;

=item *

every parameter form of POSIX: C<${x:=w}>, C<${x:?w}>, C<${x%p}>, C<${x%%p}>,
C<${x#p}>, C<${x##p}>, also for the positional parameters;

=item *

here-documents (C<<< << >>> and C<<< <<- >>>);

=item *

assignments in arithmetic (C<$((x += 1))>);

=item *

redirections without a command (C<< >file >>), and C<exec> with redirections
only;

=item *

a command name that comes from an expansion (C<$cmd args>);

=item *

aliases: an C<alias NAME=VALUE> written as a command of its own holds from
the next line on, and the parser puts VALUE in place of NAME;

=item *

C<$'...'>, and C<;&> in C<case>, which POSIX.1-2024 added;

=item *

a backslash before a newline anywhere outside single quotes and comments;

=item *

the built-in commands C<.>, C<alias>, C<bg>, C<command>, C<eval>,
C<export>, C<fg>, C<getopts>, C<hash>, C<jobs>, C<kill>, C<local>,
C<readonly>, C<return>, C<set>, C<shift>, C<times>, C<trap>, C<type>,
C<ulimit>, C<umask>, C<unalias>, C<unset> and C<wait>, each in the forms that
dash and bash run alike (the table "Builtins" of the file named above).

=back

Still refused: what only bash has (C<[[ ]]>, C<(( ))> as a command, arrays,
C<< <( ) >>, C<<<< <<< >>>>, C<< &> >>, C<function f>, C<${x/a/b}>, C<${!x}>, ...);
C<++> and C<--> in arithmetic; the commands C<builtin>, C<caller>, C<chdir>,
C<compgen>, C<complete>, C<declare>, C<dirs>, C<disown>, C<enable>, C<let>,
C<mapfile>, C<popd>, C<pushd>, C<readarray>, C<shopt>, C<source>,
C<suspend> and C<typeset>.

What can be known only when the string runs (the text of C<eval>, a command
name from an expansion) cannot be refused here.  If it turns out to be
outside the subset, L<Proc::ShellSpawn> stops that shell with the status
248.

=head1 THE TREE

The tree of L<Proc::ShellSubset/THE TREE>, with these additions.

  Command  = { func => NAME, body => Command }
           | { export => [NAME, Word, ...] } | { readonly => [NAME, Word, ...] } | { local => [NAME, Word, ...] }
           | { exec => 1, redir => [Redir, ...] }
           | { argv => [], redir => [Redir, ...] }
           | { set => [...], redir => [Redir, ...] }
           | { case => Word, in => [...], fall => [N, ...] }
           | { rest => TEXT, lineoff => N }
  Redir    = [ FD, '<<', Word ]
  Part     = [ '$', N ] | [ '${', N, OP, Word ]
           | [ "'", 'text' ]

=over 4

=item Command

C<func> is a function definition; its C<body> is the compound command, with
the body's redirections.  In C<export> and C<readonly> a name without a value
has C<undef> in the place of the Word.  C<exec> with only C<redir> is C<exec>
with redirections and no command; C<argv> empty with C<redir> is redirections
alone (C<< >file >>); C<set> with C<redir> is assignments with redirections.
C<fall> lists the items of a C<case> (its pairs of patterns and List),
counted from 0, that end in C<;&>.

In a simple command, C<< argv->[0] >> may now be a Word with expansions, and
a simple command with C<< exec => 1 >> may stand anywhere in the string.  A
simple command in which C<$LINENO> is used has C<< line => N >>, the number of
its line (counted from 1, plus the option C<lineoff>).  A C<cd> command may also have C<< cd_p => 1 >> (C<cd -P>),
C<< cd_dd => 1 >> (a C<--> was written) and C<< cd_more => [Word, ...] >> (further
operands; what C<cd> does with them is a setting of L<Proc::ShellSpawn>,
C<PROC_SHELLSPAWN_CD_EXTRA_OPERANDS>).

C<rest> is the last command of a tree whose text defines an alias in a way
that the parser cannot follow (C<alias $1=...>, or C<alias> inside a
function).  The parser then stops at the end of the line on which that
command ends: TEXT is the unparsed rest of the string, from the next line
on, and N the number of lines before it.  L<Proc::ShellSpawn> parses TEXT
when it gets there, with the aliases that are defined by then.  A program
that only parses can do the same: parse TEXT in turn, with the options
C<aliases> and C<< lineoff => N >>.

=item Redir

A here-document: the Word is its body, with the leading tabs already removed
for C<<< <<- >>>.

=item Part

In C<< ['$', N] >> and C<< ['${', N, OP, Word] >>, N may also be a digit, a
number in braces (C<${10}>), or one of C<@>, C<*>, C<#>, C<$>; OP may also be
C<=>, C<:=>, C<?>, C<:?>, C<%>, C<%%>, C<#>, C<##>.  In the Word after C<%> or
C<#> a C<< ['*', TEXT] >> part is a pattern.  C<< ["'", TEXT] >> is quoted text
in the Word of an unquoted C<${x:-word}>, which is not split into fields.
The same Part with empty text stands for an empty quoted piece (C<''>)
written beside C<"$@"> in a word; the executor needs to know of it there.
The text of C<$(( ))> may also hold assignments and C<$1>, C<${10}>, C<$#>,
C<$$>.

=back

=head1 POSIX CONFORMANCE

As L<Proc::ShellSubset/"POSIX CONFORMANCE">: where POSIX.1-2024 decides how a
text is read, the parser reads it so; a string outside the subset is
refused, which is not counted as a departure; each choice cites the standard
in the code.  Beyond POSIX the parser takes a few forms that dash and bash
share, such as C<local>.  It also takes two forms that POSIX.1-2024 added and
dash 0.5.12 lacks: C<$'...'> (XCU 2.2.4) and C<;&> in C<case> (XCU 2.9.4.3).
What a review of the parsers against POSIX.1-2024 found and fixed is listed
under the number X100 in F<doc/pspawn-known-issues.md>.  The whole account:
L<README.md, "POSIX conformance"|https://metacpan.org/dist/Proc-Spawner/view/README.md#my-posix-conformance>.

=head1 SEE ALSO

L<Proc::ShellSubset>, L<Proc::ShellSpawn>;
F<doc/large-subset/large-subset-spec.md>, the rules and the tree in full;
F<doc/large-subset/README.md>, the map of the documents on this parser,
among them the counts of how many command strings from real programs it
takes.

=cut
