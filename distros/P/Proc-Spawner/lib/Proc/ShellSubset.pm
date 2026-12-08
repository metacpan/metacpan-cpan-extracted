package Proc::ShellSubset;  # Parser for the Bourne-shell subset of doc/parsers/shell-subset-spec.md
our $VERSION = '0.16';
use strict; use warnings; use List::Util qw(pairs pairvalues);

# Proc::ShellSubset::parse($string, %opt): what it returns (the tree, or the error hash { error, pos, last, tree }), every
# option and the format of the tree are described in the POD at the end, and only there (FUNCTIONS, parse; THE TREE).  A
# new option or a new kind of node gets its entry there.
#
# POSIX.1-2024 marks (D7), as in Proc::ShellSpawn: [XCU 2.x] specified, done as specified; [XCU x unspec: RULE] and
# [... impl-def: RULE] left open there, RULE decides ('refused': the string goes to sh); [subset: refused] specified but
# outside this grammar (sh runs it); [not POSIX: who] an extension; [≠POSIX x] a departure.  A refusal is no departure.
#
# (The tree: List, AndOr, Pipeline, Command, Redir, Word, Part, as the POD's section THE TREE defines them.)

our ($CUT, $SRC, $LOFF, @ASH) = (0, '', 0);   # P1, set by Proc::ShellSubset::Large: stop after this line; the text; lines before
sub opos { my $q = shift; $q -= $$_[1] for grep $$_[0] <= $q, @ASH; P($q) }   #   it; [where, how much] alias values moved the rest (B1)
our (%O, $M, @OPEN, $ATT, $LAST, $LOOP, $FORALL, $RLIT, $P24);   # options; position map of a backquote's inside;
    # arrays being filled (for the partial tree); how many of them are in the tree; end of the last top-level chain;
    # depth of the loops around the current command in its shell; Proc::ShellSubset::Large: 'for NAME' loops over "$@",
    # and a pattern in a redirection target is literal text (P6: dash, and bash in POSIX mode, do not expand it);
    # Proc::ShellSubset::Large: POSIX.1-2024's additions that dash 0.5.12 lacks: $'...', ';&' (D7)
our %KW = map +($_ => 1), qw(if then else elif fi case esac for while until do done in [[ ]] function select coproc !);   # [XCU 2.4;
  # [[ ]] function select: may be reserved, unspec: refused; namespace, time: unspec: not reserved, as dash (time: the program);
  # a first word ending in ":": reserved, unspec: a word, as both; coproc: not POSIX: bash, refused]
our %BI = map +($_ => 1), qw(. break continue eval export readonly return set shift times trap unset alias
  unalias read wait umask ulimit jobs fg bg command getopts hash type fc chdir local source let declare
  typeset shopt enable builtin caller dirs pushd popd disown mapfile readarray suspend logout help
  history bind compgen complete compopt);   # [subset: refused] (the large grammar runs most; bash's own: [not POSIX: bash])
our %SH = map +($_ => 1), qw(IFS PS1 PS2 PS4 OPTIND PPID OLDPWD LINENO _ BASH BASHOPTS BASHPID DIRSTACK
  EPOCHREALTIME EPOCHSECONDS EUID FUNCNAME GROUPS HISTCMD HOSTTYPE MACHTYPE OPTERR OSTYPE PIPESTATUS
  POSIXLY_CORRECT RANDOM SECONDS SHELLOPTS SHLVL SRANDOM UID);   # set by the shell: [XCU 2.5.3; bash's: not POSIX: refused]
our $NM  = qr/[A-Za-z_][A-Za-z0-9_]*/;   # [XBD 3.216 Name]
our $END = qr/(?=[ \t\n;&|()<>]|\z)/;   # what ends a word: a blank, an operator's first character [XCU 2.3 r6, r7; XBD 3.243]
our $B   = qr/(?:[ \t]|\\\n|#.*)*+/;           # blanks, line continuations, a comment [XCU 2.3 r7, r9; 2.2.1; <blank>: the POSIX locale's]
our $BN  = qr/(?:[ \t\n]|\\\n|#.*)*+/;        # the same, and newlines (linebreak) [XCU 2.10.2 linebreak]
our %STOP = (b => qr/\G(?:(?=[,}])|$END)/, map +($_ => qr/\G$END/), qw(a e r));
our $PIECE = qr/\G(?: '(?<sq>[^']*)' | (?<dq>") | \\(?<bs>.) | (?<ex>[\$`]) | (?<gl>[*?]) | (?<br>\[)
  | (?<cb>\{(?!\})) | (?<ti>~) | (?<ca>\^) | (?<lit>(?:\{\}|[^ \t\n;&|()<>'"\\\$`*?\[{}^~,\x00-\x1f\x7f])+|,) | (?<bad>.) )/sx;   # {} is literal (C2)
  # [XCU 2.2.2 sq, 2.2.3 dq, 2.2.1 bs, 2.3 r5 ex, 2.14.1 gl br, 2.6.1 ti; 2.4: { } reserved only as a command's first word; 2.2:
  # ^ , { } may need quoting: ordinary (cb: brace, ca: nocaret); control characters: refused]
our $ARITH = qr{(?(DEFINE)                    # the expression grammar of $((...))
  (?<w>   [ \t\n]* )
  (?<num> (?: 0[xX][0-9a-fA-F]+ | 0[0-7]* | [1-9][0-9]* ) (?![0-9A-Za-z_]) )
  (?<atom> (?&w) (?: [-+!~] (?&w) )* (?: (?&num) | \$? [A-Za-z_][A-Za-z0-9_]* | \$\{[A-Za-z_][A-Za-z0-9_]*\} | \$[?!] | \$\{[?!]\}
            | \( (?&e) (?&w) \) ) )                     # $NAME, ${NAME}: substituted as text first (C9)
  (?<op>  (?&w) (?: << | >> | <= | >= | == | != | && | \|\| | [-+*/%<>&^|] ) )
  (?<e>   (?&atom) (?: (?&op) (?&atom) )* (?: (?&w) \? (?&e) (?&w) : (?&e) )? ) )}x;   # [XCU 2.6.4: C's operators and
  # decimal, octal, hex constants; ++ --: not required: refused; assignments: the large grammar's; the comma: not required: refused]

our %EX = (q{$} => sub { dollar(@_) }, q{`} => sub { bq(@_) });   # the expansion a $ or ` starts: ($q, $p) -> Part; by name, so Proc::ShellSubset::Large can replace them

sub P  { my $p = shift; $M ? $$M[$p] // $$M[-1] : $p }   # position in the original
sub E  { push @{$OPEN[$ATT // -1]}, { ERROR => 1 } if @OPEN; die [shift, P(shift)] }
sub U  { /\G$B/gc; E(/\G(.)/s ? 'unexpected ' . ($1 eq "\n" ? 'newline' : "'$1'") : 'unexpected end', pos) }
sub parse {
  my $s = shift; local %O = @_; local ($M, @OPEN, $ATT); local $LAST = 0; my @l;
  my $t = eval {
    local $_ = $s;
    E('NUL character', $-[0]) if /\0/;   # [XCU sh INPUT FILES: a text file: refused]
    E(q{starts with - or +: sh would read it as options}, $-[1]) if /\A[ \t\n\r\f\cK]*([-+])/;   # Perl skips leading white space, then runs sh -c STRING (U1)
    if ($O{check} and my $why = $O{check}->($s)) { E($why, 0) }
    shell('', \@l);
    @l or $O{empty} or E('empty command', 0); \@l };   # [XCU 2.10 program: linebreak alone: option empty]
  $t // (ref $@ eq 'ARRAY' ? { error => $@->[0], pos => $@->[1], last => $LAST, tree => \@l } : die $@) }

sub list {   # up to ')' (subshell, $()), a word in $t ('\}', 'then', 'elif|else|fi', ...), or the end ('')
  my ($t, $l) = @_; local $OPEN[@OPEN] = $l; my $top = !$t && !$M;   # fills @$l in place
  my $e = ref $t ? $t : $t eq ')' ? qr/\G(?=\))/ : $t ? qr/\G(?=(?:$t)$END)/ : qr/\G\z/;   # or a ready regex
  while (/\G$BN/gc, !/$e/) {        # (zero-length /gc matches can't repeat at one place: test with plain //)
    push @$l, my $c = []; andor($c);
    if    (/\G$B&(?!&)/gc)          { push @$c, '&' }   # [XCU 2.9.3.1; 2.10 separator_op]
    elsif ($P24 && /\G$B;&/ || !/\G$B(?:;(?!;)|\n)/gc) { /\G$B/gc, /$e/ ? last : U() }   # ;&: a case item's end (P24) [XCU 2.9.3.2;
                                                                                            #   2.10 separator, DSEMI SEMI_AND]
    $LAST = pos if $top;
    if ($top && $CUT && substr($_, pos() - 1, 1) eq "\n" and /\G$BN/gc, !/$e/) {   # P1 (Proc::ShellSubset::Large): an alias
      my $p = opos(pos);                                                      #   definition known only when it runs: the rest
      push @$l, [[{ rest => substr($SRC, $p), lineoff => $LOFF + (substr($SRC, 0, $p) =~ tr/\n//) }]]; last } }   #   of the text, parsed then
      # [XCU 2.3.1: an alias change takes effect no later than the end of the complete_command: from the next line]
  $l }

sub shell {   # a list that runs in a shell of its own: the loops around it don't count, and exec is checked at its end [XCU 2.13; break]
  local $LOOP = 0; my $l = list(@_); xc($l, 1); $l }

sub andor {
  my $ao = shift; local $OPEN[@OPEN] = $ao;
  do { push @$ao, my $p = []; pipeline($p) } while /\G$B(&&|\|\|)$BN/gc && push @$ao, $1 }   # [XCU 2.9.3.3, 2.9.3.4; 2.10 and_or]

sub pipeline {
  my $p = shift; local $OPEN[@OPEN] = $p;
  push @$p, '!' if /\G!(?=[ \t])$B/gc;   # [XCU 2.9.2: '!' then '(': unspec: refused; '!' then a newline: a syntax error]
  E("'! !'", pos) if @$p && /\G!$END/;   # [XCU 2.10 pipeline: one Bang]
  do { command($p) } while /\G$B\|(?![|&])$BN/gc;   # [XCU 2.9.2; 2.10 pipe_sequence; |&: not POSIX: bash, refused]
  my ($q, @c) = (pos, grep ref, @$p);   # each element of a longer pipeline is a subshell: break/continue can't reach the loop
  @c > 1 and ($_->{argv} && $_->{argv}[0] // q{}) =~ /^(?:break|continue)\z/ and E("'$_->{argv}[0]' in a pipeline", $q) for @c }
    # [XCU break: no enclosing loop in a pipeline's subshell: unspec: refused; 2.9.2: each command a subshell: impl-def]

sub kw { /\G$BN/gc; /\G$_[0]$END/gc }   # a reserved word, after blanks and newlines [XCU 2.4; 2.10.2 r1, r4, r6]
sub part {   # a list up to one of the words in $t, into a new array pushed onto @$to; must not be empty
  my ($to, $t, $what, $p) = @_; push @$to, my $l = []; list($t, $l); @$l or E("empty $what", $p); $l }   # [XCU 2.10 compound_list]
sub body {   # a loop's 'do' list up to 'done', one loop deeper for break and continue
  my ($c, $p) = @_; local $LOOP = $LOOP + 1;
  list('done', $c->{do}); @{$c->{do}} or E('empty loop body', $p); kw('done') }
sub vname {   # a variable the string sets: by assignment (C5), for or read
  my ($n, $p) = @_; E("assignment to '$n'", $p) if $n =~ /^(?:HOME|CDPATH|PPID)\z/; name($n, $p) }   # PPID: read-only in bash
  # [subset: refused (HOME, CDPATH: ~ and cd are decided here); XCU 2.5.3 PPID: an assignment: unspec: refused]

sub compound {   # if, while, until, for, case (each with its option); pushes the node onto @$pl
  my ($pl, $p) = @_; my $c;
  if ($O{if} && /\Gif$END/gc) {
    push @$pl, $c = { if => my $arms = [] };
    do { part($arms, 'then', 'condition', $p); kw('then'); part($arms, 'elif|else|fi', "'then' part", $p) } while kw('elif');   # [XCU 2.9.4.4]
    part($arms, 'fi', "'else' part", $p) if kw('else');
    kw('fi') }
  elsif ($O{while} && /\G(while|until)$END/gc) {
    push @$pl, $c = { $1 => my $cond = [], do => [] };
    list('do', $cond); @$cond or E('empty condition', $p); kw('do'); body($c, $p) }   # [XCU 2.9.4.5, 2.9.4.6]
  elsif ($O{for} && /\Gfor$END/gc) {
    /\G$B/gc; my $q = pos; /\G($NM)$END/gc or E("'for' needs a variable name", $q);   # [XCU 2.9.4.2; 2.10 for_clause, r5, r6]
    push @$pl, $c = { for => vname("$1", $q), in => my $in = [], do => [] };
    my $nl = /\G$B\n/; if (kw('in')) { { local $OPEN[@OPEN] = $in; push @$in, word('a') while /\G$B/gc, !/\G(?=[;\n]|\z)/ }
                    /\G$B[;\n]/gc or U() }
    else { $FORALL or E("'for' without 'in' (it would loop over \$@)", pos);   # for NAME: as for NAME in "$@" [XCU 2.9.4.2]
           push @$in, ['', ['"$', '@']]; $nl ? /\G$BN/gc : /\G$B[;\n]/gc }   # for NAME, newline, ';': a syntax error
    kw('do') or U(); body($c, $p) }
  elsif ($O{case} && /\Gcase$END/gc) {
    push @$pl, $c = { case => '', in => my $in = [] }; local $OPEN[@OPEN] = $in;
    /\G$B/gc; $c->{case} = word('a'); kw('in') or U();
    until (kw('esac')) {
      /\G\(/gc; push @$in, my $pat = [];
      { local $OPEN[@OPEN] = $pat; do { /\G$B/gc; push @$pat, word('a') } while /\G$B\|/gc }
      /\G$B\)/gc or U(); push @$in, my $l = []; list($P24 ? qr/\G(?=;[;&]|esac$END)/ : qr/\G(?=;;|esac$END)/, $l);
      push @{$c->{fall}}, @$in / 2 - 1 if $P24 && /\G;&/gc; /\G;;/gc } }   # [XCU 2.9.4.3; 2.10 case_clause, r4; ;&: P24]
  $c }

sub command {   # pushes the command onto the pipeline @{$_[0]}
  my $pl = shift; my $p = pos; my $c;
  E("'((' at the start of a command", $p) if /\G\(\(/;   # [XCU 2.9.4.1: (( may start arithmetic: unspec: refused]
  if (/\G\(/gc) {
    push @$pl, $c = { sub => my $l = [] };
    shell(')', $l); /\G\)/gc; @$l or E('empty subshell', $p) }   # [XCU 2.9.4.1]
  elsif (/\G\{(?=[ \t\n])/gc) {   # [XCU 2.9.4.1; 2.4: '{' a word of its own]
    push @$pl, $c = { group => my $l = [] };
    list('\}', $l); /\G\}/gc; @$l or E('empty group', $p) }   # xc: by the parent
  else { $c = compound($pl, $p) or return simple($pl) }
  my ($r, @r); push @r, $r while /\G$B/gc, $r = redir();   # [XCU 2.10 compound_command redirect_list]
  $c->{redir} = \@r if @r;
  $c }

sub redir {   # [XCU 2.7; 2.10.1 IO_NUMBER]   # a redirection, or nothing (pos unchanged) if none starts here
  my $p = pos;
  E('process substitution (bash)', $p) if /\G[<>]\(/;   # [not POSIX: bash, refused]
  /\G([0-9]*)(<<|>>|<>|>\||<&|>&|<|>)$B/gc or return;
  E('target followed by a redirection operator (dash: a descriptor)', pos) if /\G[0-9]+[<>]/;   # x >&2>f (U4) [XCU 2.10.1 r2:
                                                                                               #   an IO_NUMBER there: a syntax error]
  my ($n, $op) = ($1, $2);
  E('here-document', $p) if $op eq '<<';   # [subset: refused; the large grammar's (XCU 2.7.4)]
  E('multi-digit descriptor', $p) if length $n > 1 && !$O{fdmulti};   # [XCU 2.7: n has one or more digits; the largest: impl-def,
  my $fd = length $n ? 0 + $n : $op =~ /^</ ? 0 : 1;                    #   at least 9: option fdmulti (dash: one digit)]
  return [$fd, $op, /\G([0-9-])$END/gc ? $1 : E("'$op' takes one digit or '-'", pos)] if $op =~ /&/;   # [XCU 2.7.5, 2.7.6: digits
  [$fd, $op, word('r')] }                                                                             #   or '-'; else unspec: refused]

sub simple {
  my $pl = shift; my (@env, @np, @av, @ap, @r, $kw); my $p0 = pos;   # @np: NAME, position, ... of the settings
  push @$pl, my $c = { argv => \@av }; local $OPEN[@OPEN] = \@av;
  while (/\G$B/gc, !/\G(?=[;&|()\n]|\z)/) {
    my $p = pos;
    if (my $r = redir()) { push @r, $r }
    elsif (!@av and /\G($NM)(\+?)=/gc) { E("'$1+='", $p) if $2; push @np, "$1", $p; push @env, "$1", word('e') }   # "$1", not $1: word() matches again
      # [XCU 2.10.2 r7: NAME= before the command name; NAME+=: impl-def: refused]
    else { push @av, word('a'); push @ap, $p; $kw //= substr $_, $p, pos() - $p } }
  if (!@av && @env && !@r && $O{assign}) {                              # only settings (C5) [XCU 2.9.1.2]
    vname(splice @np, 0, 2) while @np;
    return %$c = (set => \@env) }
  name(@$_) for grep $$_[0] ne q{IFS}, pairs @np;                    # bash refuses its own names (UID=5 cmd)
  @av or E(@env || @r ? 'no command name' : 'missing command', $p0);   # [XCU 2.9.1.3: subset: refused; 2.10 simple_command]
  E('command name not literal', $ap[0]) if ref $av[0];                # [XCU 2.9.1.1 2: subset: refused]
  my $n = $av[0];
  if ($n eq 'exec') {
    shift @av; my $xp = shift @ap;
    @av or E("'exec' without a command", $p0);
    E("unsupported 'exec' form", $ap[0]) if ref($av[0]) || $av[0] =~ /^-|^(?:cd|:|exit|read|break|continue|exec)\z/
      || $BI{$av[0]};   # X56: no exec of a builtin (V7): the shells look only for a program there, and find none
      # [XCU 2.15 exec: a non-built-in utility; a builtin's name: refused]
    $c->{exec} = P($xp) }   # its position, until xc() has checked it and made it 1
  else {
    E("keyword '$n'", $ap[0]) if $KW{$n} && $kw eq $n;   # [XCU 2.10.2 r1, r7a]
    if ($n =~ /^(?:break|continue)\z/ && $LOOP) {                     # inside a loop (options while, for)
      E("unsupported '$n' form", $ap[0]) if @env || @r || @av > 2   # [XCU 2.15 break: n a positive decimal integer; more than
        || @av == 2 && $av[1] !~ /^[1-9][0-9]*\z/ }                    #   the loops: the outermost (D7)]
    elsif ($n eq 'read' && $O{read}) {                                  # read [-r] NAME... (option read) [XCU read; -d: the large grammar's]
      my $i = ($av[1] // '') eq '-r' ? 2 : 1;
      $i <= $#av or E("'read' without a variable name", $ap[0]);
      for my $j ($i .. $#av) { $av[$j] =~ /^$NM\z/ or E("unsupported 'read' argument", $ap[$j]); vname($av[$j], $ap[$j]) } }
    elsif ($BI{$n}) { E("builtin '$n'", $ap[0]) }   # [subset: refused]
    if ($n eq 'cd') {   # [XCU cd; CDPATH: subset: refused; HOME unset: impl-def (cd 1): refused]
      @av <= 2 && !@env && !@r && !defined $ENV{CDPATH} && ($av[1] // '') !~ /^-/
        or E('unsupported cd form', $ap[0]);   # C8: the argument may have expansions; cd alone goes home
      E('cd to $HOME without HOME', $ap[0]) if !defined $ENV{HOME}
        && (@av == 1 || ref $av[1] && grep { ref && $$_[0] =~ /^\$/ } @{$av[1]});
      return %$c = (cd => $av[1]) }
    if ($n =~ /^(?::|exit)\z/) {
      E("settings before '$n'", $p0) if @env;   # [XCU 2.9.1.2: before a special builtin they stay: subset: refused]
      E('unsupported exit status', $ap[0]) if $n eq 'exit' && (@av > 2 || @av == 2   # [XCU 2.15 exit: above 255: undefined:
        && ($av[1] !~ /^(?:0|[1-9][0-9]{0,2})\z/ || $av[1] > 255)) } }                 #   refused here, modulo 256 in the large]
  $c->{env} = \@env if @env; $c->{redir} = \@r if @r;
  $c }

sub word {   # $x: a(rgument), e(nv value), r(edirection target), b(race alternative)
  my $x = shift; my $p0 = pos; my (@s, @nul); local $ATT = $ATT // $#OPEN;
  return '[' if $x eq 'a' and /\G\[$END/gc;                   # '[' alone: literal [XCU 2.14.1: no bracket expression]
  my $ta = $x eq 'e' || $x eq 'a' && $O{tilde_args} && /\G($NM=)/gc && push @s, [u => $1];   # ~ also after '=' and ':' [XCU 2.6.1;
    # 2.9.1.1 2: declaration utilities (the large grammar's export, readonly); other arguments: not POSIX: option tilde_args]
  my $te = $ta ? qr{(?=[/:])|$END} : qr{(?=/)|$END};
  my $p;
  my %do = (
    sq  => sub { push @s, [q => shift]; push @nul, $#s if $s[-1][1] eq '' },
    dq  => sub { push @s, [q => '']; my $i = $#s; dq(\@s, $p); push @nul, $i if $i == $#s },   # @nul: empty quoted pieces
    bs  => sub { $_[0] eq "\n" ? E('backslash-newline in a word', $p) : push @s, [q => shift] },   # [XCU 2.2.1: subset: refused;
                                                                                                  #   the large grammar removes them first]
    ex  => sub { $P24 && $_[0] eq '$' && /\G'/gc ? push(@s, [q => dsq($p)]) : push @s, [x => $EX{$_[0]}->('', $p)] },   # also in
                                                                                                    #   redirection targets (Q1)
    gl  => sub { $x eq 'r' and return $RLIT ? push(@s, [q => shift]) : E('pattern in a redirection target', $p);   # [XCU 2.7: no
      # pathname expansion in a non-interactive shell: the large grammar's literal; refused here]
      push @s, [$x eq 'e' ? 'u' : 'g', shift] },
    br  => sub {
      $x eq 'r' and return $RLIT ? push(@s, [q => '[']) : E('pattern in a redirection target', $p);
      push @s, $x eq 'e' ? [u => '['] : /\G(!?\]?[^\] \t\n;&|()<>'"\\\$`{}^\/,]*\])/gc ? [g => "[$1"]
        : $RLIT && /\G\^(\]?[^\] \t\n;&|()<>'"\\\$`{}^\/,]*\])/gc ? [g => "[^$1"]   # Large: [^...] negates (rule E; the executor reads it)
                                                                                         #   [XCU 2.14.1 [^: unspec: negates, as both]
        : $RLIT && bracket(\@s, $p) ? ()                     # Large: quotes, expansions, '/' inside (post4-0.04)
        : /\G(?:\\.|'[^']*'|"(?:[^"\\]|\\.)*"|[^ \t\n;&|()<>\\'"])*?\]/s   # a ] later in the word, past quotes
          ? E('bracket expression with a quote, expansion or slash', $p) : [g => '['] },
    cb  => sub {   # a '{' not followed by '}'
      $O{brace} && $x eq 'a' or E("unquoted '{'", $p);   # [XCU 2.6: brace expansion: impl-def: option brace (bash's)]
      E('brace expansion right after $NAME', $p)   # X3: bash expands braces in the text, so $x{a,b} is $xa $xb there
        if @s && $s[-1][0] eq 'x' && substr($_, 0, $p) =~ /\$$NM\z/;
      if (/\G(-?[0-9]+|[A-Za-z])\.\.(-?[0-9]+|[A-Za-z])\}/gc) {
        my ($f, $t) = ($1, $2);
        E('mixed brace sequence', $p) if $f =~ /[0-9]/ xor $t =~ /[0-9]/;
        return push @s, [x => ['{..', $f, $t]] }
      my @alt; do { push @alt, word('b') } while /\G,/gc;
      /\G\}/gc && @alt > 1 or E('unsupported brace form', $p);
      push @s, [x => ['{', @alt]] },
    ti  => sub {   # ~ at the start of the word, and with $ta after the NAME= of an argument or an unquoted ':'
      return push @s, [u => '~'] if @s && !($ta && $s[-1][0] eq 'u' && ($s[-1][1] =~ /:\z/ || @s == 1 && $x eq 'a'));
      E('~ in a brace alternative', $p) if $x eq 'b';
      /\G((?:[A-Za-z0-9._][A-Za-z0-9._-]*)?)$te/gc or E('unsupported ~ form', $p);   # [XCU 2.6.1: a portable login name; else unspec: refused]
      E('~ without HOME', $p) if $1 eq '' && !defined $ENV{HOME} && !$Proc::ShellSubset::TILDEPW;   # [XCU 2.6.1: HOME unset: unspec:
                                                                                                         #   refused; the large: G16]
      push @s, [x => ['~', $1]] },
    ca  => sub { E("unquoted '^'", $p) if $O{nocaret}; push @s, [u => '^'] },   # ordinary unless nocaret (C3) [XCU 2.2: may need quoting]
    lit => sub { push @s, [u => shift] },
    bad => sub { E({"'" => 'unterminated quote', '\\' => 'final backslash', '}' => "unquoted '}'"}->{$_[0]}   # [XCU 2.2.2; 2.2.1 unspec]
                   // sprintf('control character \\x%02x', ord shift), $p) });
  until (/$STOP{$x}/) { $p = pos; /$PIECE/gc; my ($k, $v) = %+; $do{$k}($v) }
  @s or $x =~ /[eb]/ or E('missing word', $p0);
  return [["'", '']] if $x eq 'b' && @s && !grep $$_[0] ne 'q' || length $$_[1], @s;   # X3: {a,""}: an empty word that stays
  $s[$_] = [x => ["'", '']] for (grep { my $x = $$_[1]; $$_[0] eq 'x' && ref $x && $$x[0] =~ /^"\$\{?\z/ && $$x[1] eq '@' } @s) ? @nul : ();   # an empty
    # quoted piece next to "$@" stays a part of its own: a quoted null, one empty field with no parameters [XCU 2.5.2 @]
  my $k = join '', map $$_[0], @s; my @v;    # kinds: u(nquoted) q(uoted) g(lob char) x(pansion)
  push @v, defined $1 ? ['*', join '', map $$_[1], splice @s, 0, length $1] : (shift @s)->[1]
    while $k =~ /([ug]*g[ug]*)|./g;           # unquoted text next to a pattern character joins it
  dots(@v) and E("pattern that may match '.' or '..'", $p0) unless $RLIT;   # dash: yes, bash 5.2: no (U2); Large: never (rule E)
    # [XCU 2.14.3: dot and dot-dot may be ignored: refused here; the large grammar's: never]
  mkword(@v) }

sub bracket {   # Large, after '[' (post4-0.04): a bracket expression with quoted members, expansions or '/', as both
  my ($s, $p, $xq) = @_; my $p0 = pos; my @b = [g => '['];   # shells: quoted characters are members, not operators;
  push @b, [g => $1] if /\G([!^])/gc;                           # an unquoted expansion's characters are active.  Pushes its
  push @b, [g => ']'] if /\G\]/gc;                        # Parts on @$s and returns 1; or 0 with pos unchanged, if
  until (/\G\]/gc) {                                      # the word ends first (then the '[' is literal)
    my $q = pos;
    if    (/\G(\[:[a-z]+:\])/gc) { push @b, [g => $1] }
    elsif (/\G([^\] \t\n;&|()<>'"\\\$`{}^,\[\x00-\x1f\x7f]+|\[)/gc) { push @b, [g => $1] }
    elsif (/\G'([^']*)'/gc) { push @b, [q => $1] }
    elsif (/\G\\([^\n])/gc) { push @b, [q => $1] }
    elsif (/\G"/gc) { push @b, [q => '']; dq(\@b, $q) }
    elsif (/\G([\$`])/gc) { push @b, [x => $EX{$1}->($xq // '', $q)] }   # $xq: inside "${...}"
    elsif (/\G[{}^,]/) { E('bracket expression with a quote, expansion or slash', $p) }
    else { pos = $p0; return 0 } }
  push @$s, @b, [g => ']']; 1 }

sub dots {   # can a pattern in these Parts match a whole file name component '.' or '..'? (U2)
  my ($re, $g) = ('', 0);   # the component so far as a regex (only the character '.' matters); has it a pattern?
  for my $x (@_, '/') {      # literal text and patterns, split at '/'; an expansion is taken to match no '.'
    for (ref $x ? $$x[0] eq '*' ? map [g => $_], split m{(/)}, $$x[1] : [x => ''] : map [l => $_], split m{(/)}, $x) {
      my ($k, $v) = @$_;
      if ($v eq '/') { return 1 if $g && $re =~ /^\\\./ && grep /^$re\z/, '.', '..'; ($re, $g) = ('', 0) }   # only a written '.' matches a leading one
      elsif ($k eq 'l') { $re .= quotemeta $v }
      elsif ($k eq 'x') { $re .= '(?!)' }
      else { $g ||= $v =~ /[*?[]/; $re .= $v =~ s{\[(!?)(\]?[^\]]*)\]|([*?])|(.)}{   # a bracket expression: can it match '.'?
        defined $2 ? (($1 ? $2 !~ /\./ : $2 =~ /[.\-]|\[:/) ? q{[.]} : q{(?!)}) : defined $3 ? ($3 eq '*' ? '.*' : '.') : quotemeta $4}gesr } } }
  0 }

sub mkword {   # a Word from Parts: adjacent strings joined, a lone string bare, nothing ''
  my @w; !ref && @w && !ref $w[-1] ? $w[-1] .= $_ : push @w, $_ for @_;
  @w == 1 && !ref $w[0] ? $w[0] : @w ? \@w : '' }

sub dq {   # after '"', up to the closing '"' [XCU 2.2.3: \ escapes $ ` " \ newline]
  my ($s, $p) = @_;
  until (/\G"/gc) {
    next if /\G\\\n/gc;
    if    (/\G(?:([^"\\\$`]+)|\\([\$`"\\])|(\\))/gc) { push @$s, [q => $+] }
    elsif (/\G([\$`])/gc) { push @$s, [x => $EX{$1}->('"', pos() - 1)] }
    else  { E('unterminated double quote', $p) } } }

sub dsq {   # P24 (Proc::ShellSubset::Large), after "$'": the text up to the closing quote, its escapes done [XCU 2.2.4]
  my $p = shift; my $t = '';
  my %c = (q{"} => '"', q{'} => "'", '\\' => '\\', a => "\a", b => "\b", e => "\e", f => "\f", n => "\n", r => "\r", t => "\t", v => "\x0b");
  until (/\G'/gc) {
    if    (/\G([^'\\]+)/gc) { $t .= $1 }
    elsif (/\G\\([\\'"abefnrtv])/gc) { $t .= $c{$1} }
    elsif (/\G\\c(\\\\|[A-Za-z\@\[\]^_?])/gc) { $t .= $1 eq '?' ? "\x7f" : chr(ord(uc substr $1, 0, 1) ^ 64) }   # \cX: as stty's ^X
    elsif (/\G\\x([0-9A-Fa-f]{1,2})(?![0-9A-Fa-f])/gc) { $t .= chr hex $1 }   # more than two digits: unspec, refused
    elsif (/\G\\([0-7]{1,3})/gc) { oct $1 < 256 or E("\\$1 in \$'...' does not fit in a byte", pos); $t .= chr oct $1 }
    else  { E(/\G\z/ ? "unterminated \$'" : "unsupported escape in \$'...'", pos) } }   # \ and any other: unspec
  E("NUL in \$'...'", $p) if $t =~ /\0/;   # unspec whether it ends the string
  $t }

sub dollar {   # after '$'; $q is '"' inside double quotes
  my ($q, $p) = @_;
  return '$' unless /\G[A-Za-z_0-9{(@*#?\$!\[-]/ or !$q && /\G['"]/;   # starts nothing: literal (C1) [XCU 2.6: before a blank or
                                                                         #   at the end: literal; before another: unspec: literal, as both]
  return [$q . '$((', arith($p)] if /\G\(\(/gc;   # [XCU 2.6.4; 2.6.3: $(( that is no arithmetic: a $( ( ...: refused]
  if (/\G\(/gc) { my $l = shell(')', []); /\G\)/gc; return [$q . '$(', $l] }   # [XCU 2.6.3]
  return [$q . '$', name("$1", $p)] if /\G(?|\{($NM|[?!])\}|($NM|[?!]))/gc;   # $? and $! (corpus-round C6) [XCU 2.6.2: the longest name; 2.5.2]
  if ($O{param_ops}) {                                                    # (C7) [XCU 2.6.2]
    return [$q . '${#', name("$1", $p)] if /\G\{#($NM)\}/gc;
    if (/\G\{($NM)(:?[-+])/gc) {
      my ($n, $op, @w) = ($1, $2); name($n, $p);
      until (/\G\}/gc) {
        if    (/\G([^"'\\~*?\[{}\$`\n]+)/gc) { push @w, $1 }
        elsif (/\G([\$`])/gc) { my $x = $1;   # \" in `...` inside "${...}": " in bash, \" in dash (U3)
          E('\\" in backquotes inside "${...}"', pos() - 1) if $x eq '`' && $q && /\G((?:[^`\\]|\\.)*)/s && $1 =~ /\\"/;   # [XCU 2.2.3:
                                                                                                                       #   unspec: refused]
          push @w, $EX{$x}->($q, pos() - 1) }
        else  { E(/\G\z/ ? "unterminated '\${'" : "unsupported character in '\${$n$op...}'", pos) } }
      return [$q . '${', $n, $op, mkword(@w)] } }
  E(/\G['"\[]/ ? 'bash-only $ form' : 'unsupported parameter form', $p) }   # [not POSIX: bash ($" $[); $': XCU 2.2.4, the
                                                                             #   large grammar's (P24); other forms: subset: refused]
sub name {
  my ($n, $p) = @_;
  E("shell-set variable '$n'", $p) if $SH{$n} || $n eq 'PWD' && $O{nopwd} || $n =~ /^(?:BASH|COMP|READLINE)_/   # [XCU 2.5.3; refused]
    || $n =~ /^(?:PATH|SHELL|TERM|HOSTNAME)\z/ && !defined $ENV{$n};
  $n }

sub arith {   # after '$((': check the expression by its grammar, return its text
  my $p = shift;
  /\G((?&e))(?&w)\)\)$ARITH/gc && $1 !~ /\+\+|--/ or E('bad arithmetic expression', $p);
  my $t = $1; name("$1", $p) while $t =~ /\b($NM)/g;
  $t }

sub bq {   # after '`': find the closing '`', undo its escapes, parse the result as its own string [XCU 2.6.3; 2.2.3: \" in "..."]
  my ($q, $p) = @_; my $s = pos;
  /\G((?:[^`\\]|\\.)*)`/sgc or E('unterminated backquote', $p);
  my ($raw, $in, @m) = ($1, '');
  while ($raw =~ /\\([\$`\\$q])|(\\\n)|(.)/sg) {   # a backslash escapes $ ` \ and, inside double quotes, "
    E('backslash-newline inside backquotes', $s + $-[0]) if defined $2;   # [subset: refused]
    $in .= $+; push @m, P($s + $-[$#-]) }
  push @m, P(pos() - 1);
  [$q . '$(', do { local $_ = $in; local $M = \@m; shell('', []) }] }

sub xc {   # B3: 'exec' only where nothing can follow it in the shell (or subshell) it replaces [subset: refused; XCU 2.15 exec]
  my ($l, $ok) = @_;                         # $ok: nothing follows this list in its shell
  for my $ch (@$l) { my @p = grep ref, @$ch;
    for my $pl (@p) { my @c = grep ref, @$pl;
      my $last = @c > 1                      # each element of a longer pipeline is a subshell
        || $pl == $p[-1] && $pl->[0] ne '!' && ($ch->[-1] eq '&' || $ok && $ch == $l->[-1]);
      for my $x (@c) {   # a loop's condition and body, and an if's conditions, are followed by more of the loop or if
        xc($x->{group}, $last) if $x->{group};
        if (my $arms = $x->{if}) { xc($arms->[$_], $_ % 2 || @$arms % 2 && $_ == $#$arms ? $last : 0) for 0 .. $#$arms }
        xc($x->{$_}, 0) for grep $x->{$_}, qw(while until do);
        if (exists $x->{case}) { xc($_, $last) for pairvalues @{$x->{in}} }
        if (exists $x->{exec}) { my $xp = $x->{exec}; $x->{exec} = 1;
          $x->{ERROR} = 1, die ["'exec' with something after it", $xp] if !$last } } } } }

1;
__END__

=head1 NAME

Proc::ShellSubset - parse a Bourne-shell subset into a tree (EXPERIMENTAL)

=head1 SYNOPSIS

  use Proc::ShellSubset;
  my $t = Proc::ShellSubset::parse('ls -l | wc -l > out', if => 1, while => 1);
  if (ref $t eq 'ARRAY') { ... }                        # the tree
  else { warn "$t->{error} at $t->{pos}\n" }            # outside the subset

=head1 DESCRIPTION

C<parse> reads a shell command string and returns its parse tree, a
structure of Perl arrays and hashes.  It takes only a part of the shell
language, its I<subset>; for a string outside the subset it returns the
reason instead, so that the caller can give the string to F</bin/sh>.  It
runs nothing and changes nothing.

The module is part of the distribution Proc-Spawner, whose
L<Proc::ShellSpawn> runs the trees: C<Proc::ShellSpawn::run($tree)>, or
C<run($string)>, which calls a parser itself (L<Proc::ShellSpawn/run> says
what it returns).

The subset is meant for the command strings that programs give to
C<system>.  A string that it takes does the same in dash and in bash; three
options, each off by default, take strings for which that does not hold, and
read them as bash does: C<brace>, C<tilde_args> and C<fdmulti>.
L<Proc::ShellSubset::Small> is the same grammar with its options fixed;
L<Proc::ShellSubset::Large> takes much more.  (Both of these have
C<fdmulti> on.)  Nothing is exported.

=head1 FUNCTIONS

=head2 parse

  my $tree_or_error = Proc::ShellSubset::parse($string, %options);

Returns an array reference, the tree (L</THE TREE>), if the string is in the
subset.  The string is taken as Perl has it, character by character; only
ASCII characters have a meaning to the parser.  Otherwise it returns a hash
reference with four keys; it does not die for a string that it refuses.

=over 4

=item C<error>

The reason, in words: C<keyword 'if'>, C<unsupported parameter form>.  The
words are for a person to read; they may change, and are no code for a
program to test.

=item C<pos>

The position in the string (counted in characters, from 0) where parsing
failed.

=item C<last>

The position after the last C<;>, C<&> or newline that is not inside a
compound command: up to there the string was read as whole commands.  It is
0 when the first command already fails.

=item C<tree>

The tree of the part that was parsed.  The hash C<< { ERROR => 1 } >> stands
in the place of the piece (a word, a command) at which the parser stopped.
A command with C<exec> in a place where C<exec> is not
taken keeps its hash, with C<< ERROR => 1 >> added to it.  If parsing failed
before an C<exec> was checked, that command has C<exec> set to the position
of the word instead of to 1.  The position may be 0; so in the tree of a
refused string, test the key C<exec> with C<exists>, not for truth.

=back

The options.  Each is off unless the caller gives it a true value.  An
option of another name is ignored.

=over 4

=item C<if>

Takes C<if>, with C<elif> and C<else>.

=item C<while>

Takes C<while> and C<until>, with C<break> and C<continue> inside them.

=item C<for>

Takes C<for NAME in WORDS>, with C<break> and C<continue> inside it.

=item C<case>

Takes C<case>.

=item C<read>

Takes the command C<read [-r] NAME...>.

=item C<assign>

Takes a command that only sets variables (C<x=1>).

=item C<param_ops>

Takes C<${x:-w}>, C<${x-w}>, C<${x:+w}>, C<${x+w}> and C<${#x}>.

=item C<brace>

Takes bash's brace expansion (C<{a,b}>, C<{1..3}>) and puts it into the tree.

=item C<tilde_args>

Reads a C<~> after C<NAME=> in an argument (C<make PREFIX=~/x>) as the home
directory, as bash does; without the option it is an ordinary character.

=item C<fdmulti>

Takes descriptor numbers of two or more digits (C<< 10>f >>).  dash and bash
read such a word differently, so without the option it is refused.

=item C<empty>

Takes a string that has no command (empty, blank, or only a comment), and
returns an empty tree, C<[]>.  Without the option such a string is refused
(C<empty command>).

=item C<nocaret>

Refuses an unquoted C<^>, which the original Bourne shell reads as C<|>.

=item C<nopwd>

Refuses C<$PWD>.

=item C<< check => CODE >>

C<< CODE->($string) >> is called before parsing; if it returns a true value,
the string is refused with that value, a text, as the reason (C<pos> and
C<last> are then 0, and C<tree> is empty).

=back

=head1 THE SUBSET

In outline; the rules in full are in F<doc/parsers/shell-subset-spec.md>,
sections 2 to 7.

Taken: simple commands with settings in front and with the redirections
C<< < >>, C<< > >>, C<<< >> >>>, C<< <> >>, C<< >| >>, C<< <& >> and C<< >& >>; pipelines,
also negated with C<!>; lists with C<&&>, C<||>, C<;>, C<&> and newlines;
subshells C<( )> and groups C<{ }>; comments; quoting with C<'>, C<"> and
C<\>; C<$NAME>, C<${NAME}>, C<$?> and C<$!>; arithmetic C<$(( ))>; command
substitution; C<~> and C<~user>; the patterns C<*>, C<?> and C<[...]>; C<cd>
with one directory, C<:>, C<exit> with a number, and C<exec PROGRAM> as the
last command, where no command of the string could run after it; and what
the options add.

Arithmetic has parentheses, the operators C<+ - * / % E<lt>E<lt> E<gt>E<gt>
E<lt> E<lt>= E<gt> E<gt>= == != & ^ | && || ! ~ ?:>, numbers in decimal, octal
(C<017>) and hexadecimal (C<0x1f>), and the names of variables; it has no
assignments, no C<++> and no C<-->.

Refused, among others: function definitions; here-documents; the positional
parameters (C<$1>, C<$@>, C<$#>, C<$$>); the other forms of C<${...}>; the
shell's built-in commands other than those above (C<export>, C<set>,
C<eval>, C<trap> and so on); the names of variables that a shell sets itself
(C<IFS>, C<PPID>, C<LINENO>, C<RANDOM>, ...); what only bash has (C<[[ ]]>,
arrays, C<< <( ) >>, C<< &> >>, C<$'...'>); and every construct that dash and bash
run differently.

Whether a string is taken also depends on the environment of the process
(C<%ENV>) at the moment of the call, since the shells' behaviour does.  C<cd> is refused while
C<CDPATH> is set.  C<~>, and C<cd> without a directory, are refused when
C<HOME> is not set.  C<$PATH>, C<$SHELL>, C<$TERM> and C<$HOSTNAME> are
refused when the variable is not in the environment: each shell then gives
it a default of its own.

=head1 THE TREE

The tree is made of array references, hash references and strings.  In the
description below, C<|> separates alternatives, and C<...> means "more of
the same".  The keys C<argv>, C<env> and C<redir> of a hash are present only
when their value is not empty.  The C<'&'> of an AndOr and the C<'!'> of a
Pipeline are present only where the text below says so.

  List     = [ AndOr, ... ]
  AndOr    = [ Pipeline, '&&' | '||', Pipeline, ..., '&' ]
  Pipeline = [ '!', Command, ... ]
  Command  = { argv => [Word, ...], env => [NAME, Word, ...], redir => [Redir, ...], exec => 1 }
           | { sub => List, redir => [...] }
           | { group => List, redir => [...] }
           | { cd => Word }
           | { set => [NAME, Word, NAME, Word, ...] }
           | { if => [Cond, Then, Cond, Then, ..., Else], redir => [...] }
           | { while => Cond, do => List, redir => [...] }
           | { until => Cond, do => List, redir => [...] }
           | { for => NAME, in => [Word, ...], do => List, redir => [...] }
           | { case => Word, in => [[Word, ...], List, [Word, ...], List, ...], redir => [...] }
  Cond, Then, Else = List
  Redir    = [ FD, OP, Word ]
  Word     = 'literal text' | [ Part, ... ]
  Part     = 'literal text'
           | [ '$', NAME ]
           | [ '$((', 'expression' ]
           | [ '$(', List ]
           | [ '${', NAME, OP, Word ] | [ '${#', NAME ]
           | [ '~', 'user' ]
           | [ '*', 'pattern text' ]
           | [ '{', Word, Word, ... ] | [ '{..', FROM, TO ]

=over 4

=item List

The commands of a string, of a subshell or of a part of a compound command:
one and-or chain for each C<;>, C<&> or newline.

=item AndOr

Pipelines joined by C<&&> and C<||>, which stand between them as strings.
The last element is the string C<'&'> if, and only if, the chain runs in the
background.

=item Pipeline

Its commands, in order.  The first element is the string C<'!'> if, and only
if, the pipeline is negated.

=item Command

A simple command has C<argv>, its words; C<< argv->[0] >>, the command's name,
is always a plain string.  C<env> has the settings in front of it, names and
values in turn.  C<< exec => 1 >> marks a command that was written after
C<exec>.

C<sub> is a subshell C<( )>, C<group> is C<{ }>.  C<cd> has the directory;
it is C<undef> for C<cd> alone.  C<set> is a command of assignments only
(option C<assign>).  In C<if>, the conditions and the branches are Lists, and
a last element without a partner is the C<else> branch.  In C<case>, each
list of patterns is followed by the List to run.  C<break>, C<continue> and
C<read> are simple commands.

=item Redir

FD is the descriptor's number, also when the string does not write one: 0
for C<< < >>, C<< <& >> and C<< <> >>, and 1 for the others.  OP is the operator as
written (C<< < >>, C<< > >>, C<<< >> >>>, C<< <> >>, C<< >| >>, C<< <& >>, C<< >& >>).  After
C<< <& >> and C<< >& >> the third element is a digit or C<-> as a string.

=item Word

A word that is only literal text is a string, with its quotes removed.
Otherwise it is a list of Parts, which the executor expands and joins (by
the rules of F<doc/parsers/shell-subset-spec.md>, section 5).

=item Part

C<< ['$', NAME] >> is C<$NAME>; NAME may also be C<?> or C<!>.  C<< ['$((', TEXT] >>
is arithmetic, with the expression as text.  C<< ['$(', List] >> is a command
substitution (backquotes too).  C<< ['${', NAME, OP, Word] >> is
C<${NAME:-word}> and the like, with OP one of C<:->, C<->, C<:+>, C<+>.
C<< ['${#', NAME] >> is C<${#NAME}>.  Each of these five has a twin for use
inside double quotes, with C<"> in front of its first element: C<'"$'>,
C<'"$(('>, C<'"$('>, C<'"${'> and C<'"${#'>.
C<< ['~', USER] >> is a tilde, with the empty string for C<~> alone.
C<< ['*', TEXT] >> is text with unquoted pattern characters.  The last two are
brace expansion (option C<brace>).

=back

For example, C<< ls -l "$HOME" | wc -l > out >> gives

  [ [ [ { argv => ['ls', '-l', ['', ['"$', 'HOME']]] },
        { argv => ['wc', '-l'], redir => [[1, '>', 'out']] } ] ] ]

that is: a List of one AndOr, which has one Pipeline, which has two
Commands.  The third word of C<ls> is a list of two Parts: the literal text
between the opening quote and the expansion, which is empty here, and the
expansion.

L<Proc::ShellSubset::Large> adds to the tree; see its page.

=head1 POSIX CONFORMANCE

The grammar is a subset of the shell language of POSIX.1-2024 (XCU, the
volume Shell & Utilities, chapter 2).  A string outside it is refused, so
that the caller can give it to F</bin/sh>; a refusal is not counted as a
departure from POSIX.  Where POSIX.1-2024 decides how a text is read, the
parser reads it so; where it leaves that open, the author's rulings decide.

The comments in the code cite the standard at each choice: C<[XCU 2.x]>
marks what is done as specified; C<[XCU x unspec: NAME]> and
C<[XCU x impl-def: NAME]> what the standard leaves open, with the project's
name for the ruling that decided it; C<[subset: refused]> what is specified
but outside this grammar; C<[not POSIX: who]> an extension.  What a review of
the parsers against POSIX.1-2024 found and fixed is listed under the number
X100 in F<doc/pspawn-known-issues.md>.

Two options, off by default, bring in bash's ways: C<brace> (brace
expansion, which XCU 2.6 allows as an implementation-defined expansion) and
C<tilde_args>, which departs (XCU 2.6.1 expands C<~> after C<NAME=> only in
assignments).  The whole account:
L<README.md, "POSIX conformance"|https://metacpan.org/dist/Proc-Spawner/view/README.md#my-posix-conformance>.

=head1 SEE ALSO

L<Proc::ShellSubset::Small>, L<Proc::ShellSubset::Large>, L<Proc::ShellSpawn>;
F<doc/parsers/shell-subset-spec.md>, the rules and the tree in full;
F<doc/README.md>, the map of the documents.

=cut
