package Proc::ShellSpawn::Large;
our $VERSION = '0.16';
# EXPERIMENTAL, awaiting approval: what Proc::ShellSpawn needs to run Proc::ShellSubset::Large trees
# (doc/large-subset/large-subset-spec.md, sections 4 and 5), as handlers named in Proc::ShellSpawn's tables:
#   x_NAME(CONTEXT, NODE, TAIL, K)         command nodes { func | export | readonly | local | exec => ... }
#   b_NAME(CONTEXT, ARGV, ENV, K, DATA)    builtins, and call() for functions
# Each calls K exactly once, or ends the shell (Proc::ShellSpawn::leave or Proc::ShellSpawn::fail), and never waits.
# POSIX.1-2024 (D7): [XCU s] specified, done; [XCU s unspec|impl-def: RULE] open, RULE decides; [not POSIX: X]; [≠POSIX s] departs
use strict; use warnings; use feature 'current_sub';
use POSIX ();
use Scalar::Util qw(weaken);
use Proc::ShellSpawn;

# JU3 (post-0.12, the user, 2026-11-15): the shell layer's functions are called through the alias ProcSS (Proc::ShellSpawn
# sets it), not imported; lines longer than 132 columns because of it stay unwrapped (the user's word, an exception to JQ1)

our $UNSUPPORTED = 248;   # A4: the status when something outside the subset shows up at run time (250 - 2: sh's syntax error
                          # status, moved out of the common range; doc/large-subset/large-subset-spec.md, section 5) [not POSIX: A4]
sub unsupported {   # A4: something outside the subset, found at run time [not POSIX: A4]
  my ($c, $what) = @_; ProcSS::put($c, 2, "Proc::ShellSubset::Large: $what is not supported\n", sub { ProcSS::leave($c, $UNSUPPORTED) }) }
sub sfail {   # a special builtin's error: the shell ends (ProcSS::fail), unless 'command' ran the builtin (b_command's viacmd:
  # its continuation): then the message and the status, and the shell goes on [XCU 2.8.1 note 1]
  my ($c, $st, $text) = @_; my $k = $c->{viacmd} or return ProcSS::fail($c, $st, $text);
  ProcSS::msg($c, $text, ProcSS::done($k, $st)) }
sub parse_text {   # TEXT read by the run's own parser (@opt: its options): the tree; or, outside the subset, undef after
  my ($c, $text, $what, @opt) = @_;   # ending the shell (A4), $what naming the text in the message
  my $t = $c->{sh}{parse}->($text, @opt);
  ref $t eq 'ARRAY' ? $t : do { unsupported($c, $what); undef } }
sub aliases { my $al = $_[0]{sh}{alias}; %$al ? (aliases => { %$al }) : () }   # the parser's option: the aliases defined so far
sub run_text {   # eval, ., trap actions: parse with the large grammar and run in this shell [XCU 2.15 eval, dot; trap: as eval]
  my ($c, $text, $what, $k) = @_; my $sh = $c->{sh};
  # [XCU 2.15 eval, dot unspec: the whole text parsed, then run (A4)]
  my $t = parse_text($c, $text, $what, aliases($c), $what =~ /^the text of '\. / ? () : (nolineno => 1))   # $LINENO in eval
    // return;                                                                                         # or trap text: A4 (G8)
  return $k->(0) unless @$t;   # [XCU 2.15 eval, dot: no command: status 0]
  $c = { %$c, held => 0 }, delete $c->{viacmd} if $c->{viacmd};   # (special builtins in the text: their errors end the shell)
  $sh->{intext}++; ProcSS::x_list($c, $t, undef, sub { $sh->{intext}--; $k->(@_) }) }   # alias in this text: B1, A4
sub b_unsupported { my ($c, $argv) = @_; unsupported($c, "'$argv->[0]'") }   # a builtin left to sh, named at run time
sub x_rest {   # P1 (post2-0.04): the rest of the text after a line with an alias definition known only when it ran: parsed now,
  # with the aliases defined by now, as both shells read a text one complete command at a time; a form outside the subset: A4
  # [XCU 2.3.1: an alias change takes effect by the next complete_command]
  my ($c, $x, $tail, $k) = @_; my $sh = $c->{sh};
  my $t = parse_text($c, $x->{rest}, "a command after an alias definition", aliases($c), lineoff => $x->{lineoff}) // return;
  return $k->($sh->{q}) unless @$t;
  ProcSS::x_list($c, $t, $tail, $k) }
sub b_late {   # 3A (post-0.04): a command whose name the text also defines as a function, which is not defined (yet):
  # parsed again from its expanded words, quoted, so that the builtin's own checks apply as they would have at parse time
  # [XCU 2.9.1.4 c-e: no function (yet): the builtin]
  my ($c, $argv, $env, $k) = @_; my $q = sub { (my $w = shift) =~ s/'/'\\''/g; "'$w'" };
  my $text = join ' ', (map "$_=" . $q->($env->{$_}), sort keys %$env), map $q->($_), @$argv;
  my $t = parse_text($c, $text, "'$argv->[0]' in this form") // return;   # (no aliases: every word is quoted)
  ProcSS::x_list($c, $t, undef, $k) }

# ------------------------------------------------------------------ functions
# [XCU 2.9.5: a definition: status 0; functions apart from variables]
sub x_func { my ($c, $x, $tail, $k) = @_; $c->{sh}{cmd}{$x->{func}} = ['Proc::ShellSpawn::Large::call', $x->{body}]; $k->(0) }
sub call {   # NAME ARGS...: the body in this shell, with its own positional parameters and frame [XCU 2.9.5]
  my ($c, $argv, $env, $k, $body) = @_; my $sh = $c->{sh};
  my ($old, %saved) = $sh->{args};   # settings before the call: for its duration, exported (dash) [XCU 2.9.1.2 unspec: A5]
  # [XCU 2.9.1.2: a readonly name: an assignment error, exits (2.8.1)]
  for (sort keys %$env) { $saved{$_} = [exists $sh->{vars}{$_}, $sh->{vars}{$_}, $sh->{exp}{$_}];
                          ProcSS::setvar($c, $_, $env->{$_}) or return; $sh->{exp}{$_} = 1 }
  $sh->{args} = [@$argv[1 .. $#$argv]];   # [XCU 2.9.5: $1... and $# set; $0 unchanged]
  my $saved = \%saved; my $intext = $sh->{intext};   # (a return from eval or trap text inside: no longer in that text)
  # [XCU 2.9.5: $1... restored; 2.9.1.2 unspec (settings kept?): A5]
  my $ret = sub { my $st = shift; restore($sh, $saved); $sh->{args} = $old; $sh->{intext} = $intext; ProcSS::defer($k, $st) };
  # [XCU 2.15 break unspec (a loop outside the function): A4, parser]
  # A frame: saved (local's, undef in a dot script outside a function), ret (return's continuation), nloops (loops of
  # the context outside it: return releases only those after them), trapq (a trap action's frame: $? before the action)
  ProcSS::x_cmd({ %$c, loops => [], held => 0, frame => { saved => $saved, ret => $ret, nloops => 0 } }, $body, undef, $ret) }
sub restore {   # put back variables a function changed with local, or settings before its call
  my ($sh, $saved) = @_;
  for my $n (keys %$saved) { my ($had, $v, $exp) = @{delete $saved->{$n}};
    if ($had) { $sh->{vars}{$n} = $v } else { delete $sh->{vars}{$n} }
    if ($exp) { $sh->{exp}{$n} = 1 } else { delete $sh->{exp}{$n} } } }
sub b_return {
  my ($c, $argv, $env, $k) = @_; my $fr = $c->{frame};
  my $st = $argv->[1] // ($fr ? $fr->{trapq} : $c->{trapq}) // $c->{sh}{q};   # ending a trap action: $? before it
  # [XCU 2.15 return EXIT STATUS: ending a trap action, $? before the action]
  return sfail($c, 2, "return: Illegal number: $st")   # NV1 (X42): known only at run time, as the shells
    if defined $argv->[1] && !ProcSS::ok_num($st, 0);   # [XCU 2.15 return unspec (not unsigned): NV1]
  $st += 0;   # [XCU 2.15 return unspec (>255): kept, A5]
  # [XCU 2.15 return: ends the function or dot script (b_dot's frame)]
  # [XCU 2.15 return unspec (eval or trap text, no function): A5]
  $fr or return $c->{sh}{intext} ? ProcSS::leave($c, $st)   # outside a function or dot script, in eval or trap text: as exit
    : $c->{cond} ? ProcSS::msg($c, "return: can only `return' from a function or sourced script", ProcSS::done($k, 2))   # X48:
    : sfail($c, 2, "return: can only `return' from a function or sourced script");   # tested (&&, ||, !, if,
    # while): status 2, the shell goes on; else the shell ends, status 2: both as bash --posix (rule E)
    # [XCU 2.15 return unspec (outside a function): returnout]
  my $l = $c->{loops};   # the loops inside the function or dot script end with it
  ProcSS::release_ctx($c); ProcSS::drop_loops(@$l[($fr->{nloops} // 0) .. $#$l]); $fr->{ret}->($st) }   # [XCU 2.9.5]

# ------------------------------------------------------------------ declarations
sub declare {   # export, readonly, local: [NAME, Word or undef, ...]; $each->(NAME) after the value is set
  my ($c, $list, $k, $each, $what) = @_; my @l = @$list; my @pairs; push @pairs, [splice @l, 0, 2] while @l;
  my @log;   # NAME or NAME=VALUE as set, for $Proc::ShellSpawn::ONBUILTIN (measurement)
  ProcSS::each_async(\@pairs, sub { my ($p, $next) = @_; my ($n, $w) = @$p;
    my $set = sub { my $m = shift;   # the name is known: its value, if one is given, then $each
      return push(@log, $m), $each->($m), $next->() unless defined $w;
      # [XCU 2.8.1; export, readonly EXIT STATUS: a readonly name]
      ProcSS::expand_str($c, $w, sub { my $v = shift; push @log, "$m=$v"; ProcSS::setvar($c, $m, $v) or return; $each->($m); $next->() }) };
    return $set->($n) unless ref $n;
    ProcSS::expand_str($c, $n, sub { my $m = shift;   # export $v[=value] (parser item P4): the name known only now
      Proc::ShellSubset::settable($m) or return unsupported($c, "the name '$m' in 'export'");   # post-0.04:
        # the old test let every name pass
        # [XCU 2.15 export, readonly (12.2 G10): '--' known only now: A4]
      $set->($m) }) },
    sub { $Proc::ShellSpawn::ONBUILTIN->("x_$what", [$what, @log], {}) if $what && $Proc::ShellSpawn::ONBUILTIN; $k->(0) }) }
# [XCU 2.15 export: the export attribute; =word sets the value]
sub x_export   { my ($c, $x, $tail, $k) = @_; declare($c, $x->{export}, $k, sub { $c->{sh}{exp}{$_[0]} = 1 }, 'export') }
# [XCU 2.15 readonly: the readonly attribute; =word sets the value]
sub x_readonly { my ($c, $x, $tail, $k) = @_; declare($c, $x->{readonly}, $k, sub { $c->{sh}{ro}{$_[0]} = 1 }, 'readonly') }
sub x_local {   # [XCU 2.9.1.4 b unspec (local): A5]
  my ($c, $x, $tail, $k) = @_; my $saved = $c->{frame} && $c->{frame}{saved};   # (a dot script's: its function's, if any)
  return ProcSS::fail($c, 2, "local: not in a function") unless $saved;   # A5 (reached only dynamically) [not POSIX: dash]
  my $sh = $c->{sh}; my %l = @{$x->{local}};
  $saved->{$_} //= [exists $sh->{vars}{$_}, $sh->{vars}{$_}, $sh->{exp}{$_}] for keys %l;
  declare($c, $x->{local}, $k, sub {}, 'local') }

# ------------------------------------------------------------------ exec with redirections only: for the rest of the shell
sub x_exec {   # [XCU 2.15 exec: no operand: redirections in this shell]
  my ($c, $x, $tail, $k) = @_;
  ProcSS::redirect($c, $x->{redir} // [], sub {
    my ($m, $opened) = @_ or return ProcSS::leave($c, 2);   # a special builtin: a failed redirection ends the shell
    # [XCU 2.8.1; XCU 2.15 exec EXIT STATUS: 1-125]
    ProcSS::keep_map($c, $m, $opened); $k->(0) }) }   # [XCU 2.15 exec: status 0]

# ------------------------------------------------------------------ builtins
sub b_shift {   # [XCU 2.15 shift]
  my ($c, $argv, $env, $k) = @_; my $n = $argv->[1] // 1; my $a = $c->{sh}{args};
  return sfail($c, 2, "shift: Illegal number: $n") unless ProcSS::ok_num($n, 0);   # NV1 (X46): -1, x1 at run time
  # [XCU 2.15 shift: n invalid: the shell may exit; A5: it does]
  $n += 0;
  return sfail($c, 2, "shift: can't shift that many") if $n > @$a;   # [XCU 2.15 shift: n > $#: may exit; A5]
  splice @$a, 0, $n; $k->(0) }   # [XCU 2.15 shift; n = 0: no change]

my %OPT = (errexit => 'e', nounset => 'u', noglob => 'f', noclobber => 'C', allexport => 'a',
  notify => 'b', ignoreeof => 'ignoreeof', nolog => 'nolog');   # the last three, and +m, do nothing here (P6)
  # [XCU 2.15 set: ignoreeof: interactive only; nolog [OB]: may do nothing]
sub b_set {
  my ($c, $argv, $env, $k) = @_; my @a = @$argv[1 .. $#$argv]; my $o = $c->{sh}{opt}; my $ops;
  return unsupported($c, "'set' without arguments (it lists)") unless @a;   # (expansions gave none) [XCU 2.15 set: lists: A4]
  while (@a) {
    my $x = $a[0];
    if ($x eq '--') { shift @a; $ops = 1; last }   # [XCU 2.15 set: '--']
    last unless $x =~ /^([-+])(.+)/; shift @a; my ($sg, $f) = ($1, $2); my $on = $sg eq '-';
    # [XCU 2.15 set unspec ('-' first): an operand]
    return sfail($c, 2, "set: Illegal option -o history")   # B2: as dash, when the caller asked for dash's interactive builtins
      if $f eq 'o' && ($a[0] // '') eq 'history' && $c->{sh}{interactive} eq 'dash';
      # [not POSIX: B2]
    if ($f eq 'o') {   # NV1 (X43): a name known only at run time; none: it lists (A4, as the parser has it) [XCU 2.15 set -o]
      return unsupported($c, "'set -o' without a name (it lists)") unless @a;   # [XCU 2.15 set -o, +o: lists: A4]
      my $n = shift @a;   # [XCU 2.15 set -o vi (UP); emacs, history: not POSIX: bash]
      # POSIX's options this shell does not have: A4, as the parser has them in the text [XCU 2.15 set -o: A4]
      return unsupported($c, "'set ${sg}o $n'") if $n =~ /^(?:monitor|noexec|pipefail|verbose|xtrace)\z/;
      exists $OPT{$n} || $n =~ /^(?:vi|emacs|history)\z/ or return sfail($c, 2, "set: Illegal option -o $n");   # [XCU 2.8.1]
      my $l = $OPT{$n} // ''; $on ? ($o->{$l} = 1) : delete $o->{$l}; next }
    for my $l (split //, $f) {   # [XCU 2.15 set: -b, +m: no job control here]
      if ($l =~ /^[eufCab]\z/ || $l eq 'm' && !$on) { $on ? ($o->{$l} = 1) : delete $o->{$l}; next }
      # POSIX's options this shell does not have, and -o in a group: A4, as the parser has them [XCU 2.15 set: A4]
      return unsupported($c, "'set " . ($l eq 'o' ? $sg . $f : $sg . $l) . "'") if $l =~ /^[hmnvxo]\z/;
      return sfail($c, 2, "set: Illegal option $sg$l") } }   # [XCU 2.8.1]
  $c->{sh}{args} = [@a] if $ops || @a;   # [XCU 2.15 set: operands replace all of $1...]
  $k->(0) }

# [XCU 2.15 eval: the arguments joined with <space>s]
sub b_eval { my ($c, $argv, $env, $k) = @_; run_text($c, join(' ', @$argv[1 .. $#$argv]), "'eval' text", $k) }
sub b_dot {
  my ($c, $argv, $env, $k) = @_; my (undef, @a) = @$argv;
  if (@a && $a[0] =~ /^-(.)/) {   # options (only from expansions: the parser wants one operand): none but '--', as dash
    return sfail($c, 2, ".: Illegal option -$1") unless shift(@a) eq '--' }   # [XCU 2.15 dot (12.2 G10); 2.8.1]
  my $f = $a[0] // '';
  # [XCU 2.15 dot: PATH searched, need not be executable; XBD 8.3: '' is .]
  my ($p) = ProcSS::has_dir($f) ? $f : grep -f ProcSS::path_in($c, $_), map +($_ eq '' ? '.' : $_) . "/$f",
    ProcSS::path_list(ProcSS::var($c, 'PATH'));
  $p = ProcSS::path_in($c, $p) if defined $p;
  open my $fh, '<', $p // '' or return sfail($c, 2, ".: cannot open $f: No such file");
  # [XCU 2.15 dot: no readable file: the shell aborts]
  my $text = -d $fh ? do { $! = POSIX::EISDIR(); undef } : do { local $/; <$fh> };   # (X39: in list context an empty file,
  # or a directory, gave no argument at all; a directory: also where read(2) would give its bytes; an empty file: '')
  defined $text or return sfail($c, 2, ".: cannot read $f: $!");   # [XCU 2.8.1 note 4: a special built-in utility error]
  my ($sh, $fr) = ($c->{sh}, $c->{frame}); my $intext = $sh->{intext};   # its own frame: return ends the text, not the
  my $dot = { saved => $fr && $fr->{saved}, nloops => scalar @{$c->{loops}},   # shell or the function [XCU 2.15 return]
              ret => sub { $sh->{intext} = $intext; ProcSS::defer($k, shift) } };
  run_text({ %$c, held => 0, frame => $dot }, $text, "the text of '. $f'", $k) }   # [XCU 2.15 dot: the status of the last command]

our %SIGNUM; *SIGNUM = \%Proc::Spawner::SIGNUM;   # signal names => numbers: Proc::Spawner's table (JH3, part e)
my %SIGNAME = (%Proc::Spawner::SIGNAME, 0 => 'EXIT');   # numbers => names: its table too, and 0 as the shells have it
# [XCU 2.15 trap: 0 is EXIT; numbers: XSI; any case: an extension]
my %STDSIG = map +($_ => 1), qw(ABRT ALRM BUS CHLD CONT FPE HUP ILL INT KILL PIPE QUIT SEGV STOP SYS TERM TRAP TSTP TTIN TTOU
  URG USR1 USR2 VTALRM WINCH XCPU XFSZ);   # names a condition may have where Perl has no such signal (Windows: USR1, ...)
sub b_trap {   # names in any case, or numbers (P6); KILL and STOP cannot be caught: nothing to do, status 0, as both shells
  # [XCU 2.15 trap: KILL, STOP: undefined: as both shells]
  my ($c, $argv, $env, $k) = @_; my (undef, @sigs) = @$argv; my $sh = $c->{sh};
  if (@sigs && $sigs[0] =~ /^-./) {   # options, only from expansions (the parser refuses them): '--' ends them; -p: A4
    my $o = shift @sigs;   # [XCU 2.15 trap (12.2 G10): '--'; -p: A4]
    return $o =~ /^-p*([^p])/ ? sfail($c, 2, "trap: Illegal option -$1") : unsupported($c, "'trap $o'") if $o ne '--' }
  return unsupported($c, "'trap' without operands (it lists)") unless @sigs;   # [XCU 2.15 trap: no operands: lists: A4]
  my $act = $sigs[0] =~ /^[0-9]+\z/ ? '-' : shift @sigs;   # a number first: every operand a condition, reset
  # [XCU 2.15 trap: an unsigned decimal integer first: all operands are conditions, reset]
  for my $o (@sigs) {
    my $s = $o =~ /^[0-9]+\z/ ? $SIGNAME{$o + 0} // '' : uc $o;
    # an invalid name or number: a warning, status 1, the shell goes on; the conditions after it are left alone, as dash
    # [XCU 2.15 trap: invalid: a warning, status >0, no error; the rest unspec: A5]
    return ProcSS::msg($c, "trap: $o: bad trap", ProcSS::done($k, 1))
      unless $s eq 'EXIT' || $STDSIG{$s} || exists $SIGNUM{$s} && $s ne 'ZERO';
    next if $s eq 'KILL' || $s eq 'STOP';
    next if $Proc::ShellSpawn::IGN0{$s};   # X49: ignored on entry: cannot be trapped or reset (POSIX; both shells)
    # [XCU 2.15 trap: ignored on entry: cannot be trapped or reset]
    if ($act eq '-') { delete $sh->{trap}{$s} } else { $sh->{trap}{$s} = $act }   # [XCU 2.15 trap: '-' default, '' ignore]
    next if $s eq 'EXIT';   # [XCU 2.15 trap: EXIT at exit]
    next if $sh->{main};   # X51: a subshell runs in this process; a signal sent to it ($$, the group) is the main shell's,
                           #   as in dash, where the subshell is another process (its trap: recorded, for 'trap' and its programs)
    my $w = $sh; weaken $w;   # (the shell, weakly: the context of 'trap' may be gone, as one in a loop is after it)
    my $h = $sh->{tsub}{$s} = sub { return unless $w; push @{$w->{pend}}, $s; $w->{intr}->($s) if $w->{intr} };   # X51: run
                           #   by the list, before its next command (X19): after the foreground command, as POSIX and both
                           #   shells; a wait in progress returns at once (b_wait's intr) [XCU 2.12]
    next unless exists $SIGNUM{$s};   # a signal Perl does not have here (Windows: USR1, ...): only kill ... $$ sends it
    $Proc::ShellSpawn::TRAPSAVE{$s} //= $SIG{$s} // 'DEFAULT';
    $SIG{$s} = $act eq '-' ? $Proc::ShellSpawn::TRAPSAVE{$s} : $act eq '' ? 'IGNORE' : $h }   # queued: the action runs before the
  # main shell's next command (X19: as dash, before what follows the command; X51: not while the command still runs) [XCU 2.12]
  $k->(0) }   # [XCU 2.15 trap EXIT STATUS]
sub run_pending {   # the actions of the signals caught since the last time, in order; then $k (and every other waiter)
  # [XCU 2.12 unspec (order of several pending traps): as caught]
  my ($c, $k) = @_; my $sh = $c->{sh};
  push @{$sh->{twait}}, $k if $k; return if $sh->{tbusy}; $sh->{tbusy} = 1;
  my $abandon = sub { $sh->{tbusy} = 0; $sh->{twait} = [] };   # a return in an action: what waited for it is abandoned
  sub { my $p = $sh->{pend};                                   # (the rest of the function or dot script); the actions
    return run_trap($c, shift @$p, __SUB__, $abandon) if $p && @$p;   # still pending run before the next command
    $sh->{tbusy} = 0; my @w = @{$sh->{twait} // []}; $sh->{twait} = []; $_->() for @w }->() }
sub run_trap {   # a trap's action; $? is kept [XCU 2.15 trap: $? kept; as eval]; $abandon->() before a return in it ends
  # the function or dot script the action interrupted (run_pending's: what waited for the action is dropped)
  my ($c, $s, $k, $abandon) = @_; my $sh = $c->{sh}; my $a = $sh->{trap}{$s}; my $q = $sh->{q};
  return $k && $k->(0) unless defined $a && $a ne '';
  my $tc = { %$c, loops => [], held => 0, intrap => 1, trapq => $q };
  if (my $fr = $c->{frame}) {   # return in the action ends it and the function or dot script it interrupted, with that
    my $l = $c->{loops};        # one's loops [XCU 2.15 return; 2.9.5]
    $tc->{frame} = { saved => $fr->{saved}, nloops => 0, trapq => $q, ret => sub {
      $abandon->() if $abandon; ProcSS::drop_loops(@$l[($fr->{nloops} // 0) .. $#$l]); $fr->{ret}->(@_) } } }
  run_text($tc, $a, "the action of 'trap'", sub { $sh->{q} = $q; $k->(0) if $k }) }

sub b_wait {   # [XCU wait]
  my ($c, $argv, $env, $k) = @_; my (undef, @pid) = @$argv; my $sh = $c->{sh}; my $jl = $sh->{jobl};
  # the jobs of the operands, all of them (undef: not known, as if it ended with 127); none: every known job [XCU wait]
  my @j = @pid ? map { my $p = $_; (grep +($_->{first} // '') eq $p, @$jl)[0] } @pid : @$jl;
  my $over = 0;
  my $end = sub {   # all have ended: no longer known (nor listed by jobs); the status of the last operand's [XCU wait]
    $over = 1; delete $sh->{intr}; my %w = map +($_ => 1), grep defined, @j; @$jl = grep !$w{$_}, @$jl;
    ProcSS::defer($k, !@pid ? 0 : $j[-1] ? $j[-1]{st} : 127) };   # [XCU wait EXIT STATUS: unknown: 127]
  my @left = grep defined && !defined $_->{st}, @j; my $n = @left;
  return $end->() unless $n;
  $sh->{intr} = sub {   # a signal with a trap (b_trap's handler): wait returns at once, status 128 + its number; then
    return if $over; $over = 1; delete $sh->{intr};   # its action runs (x_list, before the next command); the jobs stay
    ProcSS::defer($k, 128 + ($SIGNUM{$_[0]} // 15)) } unless $sh->{main};   # known [XCU 2.12]
  push @{$_->{waiters}}, sub { $end->() unless $over || --$n } for @left }

sub umask_sym {   # the mask that the symbolic mode $m (chmod's grammar: [ugoa]*, then +, - or = with r w x X s t, or one
  # of u g o to copy) makes of mask $u, or undef if $m is none; each clause and action in turn, on the permissions the mask
  # leaves; no who: a, as both shells; s, t: no permission bits, nothing (as dash) [XCU umask: chmod's symbolic_mode]
  my ($m, $u) = @_; my $p = ~$u & 0777; my $x0 = $p & 0111;   # X: x where some x was there before (chmod)
  for my $cl (split /,/, $m, -1) {
    my ($who, $acts) = $cl =~ /^([ugoa]*)((?:[-+=](?:[ugo]|[rwxXst]*))+)\z/ or return undef;
    my $w = 0; $w |= { u => 0700, g => 070, o => 07, a => 0777 }->{$_} for split //, $who || 'a';
    while ($acts =~ /([-+=])([ugo]|[rwxXst]*)/g) {
      my ($op, $perm) = ($1, $2); my $b = 0;
      if ($perm =~ /^[ugo]\z/) { $b = (($p >> { u => 6, g => 3, o => 0 }->{$perm}) & 7) * 0111 }   # g=u: u's bits now
      else { $b |= { r => 0444, w => 0222, x => 0111, X => $x0 ? 0111 : 0, s => 0, t => 0 }->{$_} for split //, $perm }
      $b &= $w;
      $p = $op eq '+' ? $p | $b : $op eq '-' ? $p & ~$b : ($p & ~$w) | $b } }   # [XCU umask: + clears mask bits, - sets them]
  ~$p & 0777 }
sub b_umask {
  my ($c, $argv, $env, $k) = @_; my (undef, @a) = @$argv; my $S;
  while (@a && $a[0] =~ /^-./) {   # -S and '--' read first: '-w' needs '--' before it [XCU umask (12.2 G10); -S]
    my $o = shift @a; last if $o eq '--';
    return ProcSS::msg($c, "umask: Illegal option -$1", ProcSS::done($k, 2)) if $o =~ /^-S*([^S])/;   # as dash [XCU umask: >0]
    $S = 1 }
  my ($u, $m) = ($c->{sh}{umask}, $a[0]);
  unless (defined $m) {   # no mask: the mask, reusable [XCU umask STDOUT]
    return ProcSS::put($c, 1, sprintf("%04o\n", $u), ProcSS::done($k, 0)) unless $S;   # [XCU umask: format unspec: %04o, as both]
    my @w = map { my $b = 7 & ~($u >> $_); join '', grep $b & {r => 4, w => 2, x => 1}->{$_}, qw(r w x) } 6, 3, 0;
    return ProcSS::put($c, 1, "u=$w[0],g=$w[1],o=$w[2]\n", ProcSS::done($k, 0)) }   # umask -S (parser item P4) [XCU umask -S]
  # a mask: no output, even with -S; an invalid one: dash's message, status 2, the mask unchanged [XCU umask STDOUT, EXIT STATUS]
  # (operands after the first: as both shells, ignored; bits above 0777: as dash, dropped) [XCU umask unspec: A5]
  my $new = $m =~ /^[0-9]/ ? ($m =~ /^[0-7]+\z/ ? oct(substr $m, -3) & 0777 : undef) : umask_sym($m, $u);
  defined $new or return ProcSS::msg($c, "umask: Illegal " . ($m =~ /^[0-9]/ ? 'number' : 'mode') . ": $m", ProcSS::done($k, 2));
  $c->{sh}{umask} = $new; $k->(0) }   # [XCU umask: octal: those bits]

our $DEFPATH = '/usr/bin:/bin';   # command -p: bash's (glibc confstr _CS_PATH, in its order); dash adds /usr/sbin:/sbin
# [XCU command -p impl-def: glibc's _CS_PATH, as bash]
my %ASPROG = map +($_ => 1), qw(echo printf test [ true false pwd);   # run here also without PATH (IP1, P5): command -v
# writes the path that PATH gives, else the name (as for a builtin found without PATH) [XCU command -v] [≠POSIX XCU 2.9.1.4 1.e: IP1, A28]
my %INTRINSIC = map +($_ => 1),   # [XCU 1.7]
  qw(alias bg cd command fc fg getopts hash jobs kill read type ulimit umask unalias wait);
my %RESERVED = map +($_ => 1), qw(! { } case do done elif else esac fi for if in then until while);   # [XCU 2.4]
sub b_pwd {   # X23 (the user's choice C, post2-0.03): the program, as '/bin/pwd -L', with PWD set to the shell's own
  # directory, so that it prints what both shells print (the directory as reached, also through symbolic links);
  # operands are dropped, as both shells ignore them (the program would warn); options as given, the last counts
  # [XCU pwd: -L default, the last option counts; operands unspec: both]
  # [≠POSIX XCU 2.9.1.4 e: run without a PATH search]
  my ($c, $argv, $env, $k) = @_; my (undef, @a) = @$argv; my @o;
  while (@a && $a[0] =~ /^-/) { my $o = shift @a; last if $o eq '--'; push @o, $o }
  ProcSS::spawn($c, $c->{map}, ['pwd', '-L', @o], { %$env, PWD => $c->{sh}{cwd} }, $k) }   # [XCU pwd -L]
sub b_test {   # rule F (post3-0.04): 's1 < s2', 's1 > s2' (also after '!'), which the program refuses, compared here by the
  # collation of the command's locale (LC_ALL, LC_COLLATE, LANG of its environment, as the in-process test of Programs.pm
  # sees them), with the same function, so that both agree (D7; until then by bytes, as both shells; the same in the C
  # locale); every other form: the program, as before (P5) [XCU test: "s1 collates before s2 in the current locale"]
  my ($c, $argv, $env, $k) = @_; my ($n, @a) = @$argv;
  if ($n eq '[') { return ProcSS::spawn($c, $c->{map}, $argv, $env, $k) unless @a && $a[-1] eq ']'; pop @a }
  my $not = @a == 4 && $a[0] eq '!' and shift @a;   # [XCU test: 4 arguments]
  return ProcSS::spawn($c, $c->{map}, $argv, $env, $k) unless @a == 3 && $a[1] =~ /^[<>]\z/;   # [XCU test: 3 arguments]
  require Proc::ShellSpawn::Programs; tie my %v, 'Proc::ShellSpawn::CmdEnv', $c, $env;   # (as spawn gives it to inproc)
  my $r = Proc::ShellSpawn::Programs::collate($a[0], $a[2], \%v) * ($a[1] eq '<' ? -1 : 1) > 0; $r = !$r if $not;
  $k->($r ? 0 : 1) }   # [XCU test EXIT STATUS]
sub b_command {   # [XCU command]
  my ($c, $argv, $env, $k) = @_; my (undef, @a) = @$argv;
  if (($a[0] // '') eq '-v') {   # [XCU command -v]
    return unsupported($c, "'command -v' with " . (@a - 1) . " names") if @a != 2;   # X53: as the parser (one name)
    my $n = $a[1] // ''; my $sh = $c->{sh};
    return ProcSS::put($c, 1, "$n\n", ProcSS::done($k, 0)) if $RESERVED{$n};   # [XCU command -v: reserved words: names]
    return ProcSS::put($c, 1, "alias $n=" . Proc::ShellSpawn::Builtins::sq($sh->{alias}{$n}) . "\n", ProcSS::done($k, 0))
      if exists $sh->{alias}{$n};   # quoted as the alias builtin lists it [XCU command -v: an alias as its definition]
    return ProcSS::put($c, 1, "$n\n", ProcSS::done($k, 0))   # [XCU command -v: functions, builtins: names]
      if $sh->{cmd}{$n} || $Proc::ShellSpawn::SPECIAL{$n} || $INTRINSIC{$n} || $Proc::ShellSubset::BI{$n}
        || !$ASPROG{$n} && (ProcSS::cmd_of($n) // ['unsupported'])->[0] !~ /unsupported/;
    my ($p) = ProcSS::find_cmd($c, $n, ProcSS::var($c, 'PATH'));   # a name with a '/': only a file that would run
    undef $p if defined $p && ProcSS::has_dir($n) && !(-f ProcSS::path_in($c, $p) && -x _);
    if (defined $p) { $p = ProcSS::path_in($c, $p); 1 while $p =~ s{/\.(?=/|\z)}{} }   # absolute, without its '.' components
    $p //= $n if $ASPROG{$n} || $Proc::ShellSpawn::INPROC{$n};   # run inside this process, no file: its name, as a builtin
    return $k->(127) unless defined $p;   # [XCU command -v: not found: no output, >0; 127: cmdv (A5)]
    return ProcSS::put($c, 1, "$p\n", ProcSS::done($k, 0)) }   # [XCU command -v: absolute pathnames]
  return $k->(0) unless @a;   # [XCU command unspec (no name): as both shells]
  # X53: the forms the parser refuses (another option, -v with more than one name, -p with an option after it), when
  # only expansions make them: outside the subset at run time (A4), not a program named -n [XCU command (12.2 G10) '--': A4]
  return unsupported($c, "'command " . ($a[0] eq '-p' ? "-p $a[1]" : $a[0]) . "'")
    if $a[0] =~ /^-/ && $a[0] ne '-p' || $a[0] eq '-p' && ($a[1] // '') =~ /^-/;
  if ($a[0] eq '-p') {   # command -p PROGRAM ... (parser item P4): looked up in a default PATH, run with the PATH it has
    # [XCU command -p]
    shift @a; return (ProcSS::cmd_of($a[0]) // [''])->[0] !~ /b_test\z|^\z/ || $c->{sh}{cmd}{$a[0]}
      ? unsupported($c, "'command -p $a[0]'")
      : ProcSS::spawn($c, $c->{map}, \@a, $env, $k, $DEFPATH) }
  return b_late($c, \@a, $env, $k) if $Proc::ShellSubset::REGBI{$a[0]};   # a builtin, not a function: its checks, then it (3A)
  # [XCU command: no function lookup]
  if (my $e = ProcSS::cmd_of($a[0])) {   # a builtin, not a function; a special builtin's error (sfail) does not end the
    $c->{viacmd} = $k if $Proc::ShellSpawn::SPECIAL{$a[0]};   # shell [XCU 2.8.1 note 1]
    return ProcSS::handler($e->[0])->($c, \@a, $env, $k, $e->[1]) }
  ProcSS::spawn($c, $c->{map}, \@a, $env, $k) }   # [XCU command]

sub b_getopts {   # OPTSTRING NAME [ARGS]: as dash, also OPTIND inside grouped options (A5) [XCU getopts]
  my ($c, $argv, $env, $k) = @_; my (undef, $os, $name, @a) = @$argv; my $sh = $c->{sh};
  @a = @{$sh->{args}} unless @$argv > 3;   # [XCU getopts: "$@" unless params]
  my $silent = $os =~ s/^://;   # [XCU getopts: leading ':': silent]
  my $ind = ProcSS::var($c, 'OPTIND'); $ind = 1 if $ind !~ /^[1-9][0-9]*\z/;   # [XCU getopts unspec (OPTIND changed): A5]
  my $off = ($sh->{optlast} // 0) eq $ind ? $sh->{optoff} // 0 : 0;   # [XCU getopts: OPTIND unspec here: A5]
  $ind = 1, $off = 0 if $ind > @a + 1;   # past the end of these arguments: dash starts over (L7) [XCU getopts unspec: A5]
  my $set = sub { my ($v, $st, @arg) = @_;   # @arg undef: OPTARG unset (rule E: POSIX, as bash; dash keeps it, L8) [XCU getopts]
    # a name that cannot be set (not a name; readonly: it, OPTIND, or OPTARG when it changes): an error of getopts, not of
    # the shell: dash's message, status 2, nothing set, the shell goes on [XCU getopts: an error setting them: >1]
    my ($ro) = grep $sh->{ro}{$_}, $name, 'OPTIND', @arg ? 'OPTARG' : ();
    return ProcSS::msg($c, "getopts: $name: bad variable name", ProcSS::done($k, 2)) if $name !~ /^[A-Za-z_][A-Za-z0-9_]*\z/;
    return ProcSS::msg($c, "getopts: $ro: is read only", ProcSS::done($k, 2)) if defined $ro;
    ProcSS::setvar($c, $name, $v) && ProcSS::setvar($c, OPTIND => $ind) or return;
    !@arg ? () : defined $arg[0] ? ProcSS::setvar($c, OPTARG => $arg[0]) || return : delete $sh->{vars}{OPTARG};
    @$sh{qw(optlast optoff)} = ($ind, $off); $k->($st) };
  my $warn = sub { ProcSS::put($c, 2, ProcSS::var($c, '0') . ": $_[0]\n", $_[1]) };   # dash's texts, after $0 (sh by default)
  my $cur;
  if ($off) { $cur = $a[$ind - 2] }
  else {
    $cur = $a[$ind - 1];
    return $set->('?', 1, undef) if !defined $cur || $cur !~ /^-./;   # [XCU getopts: end: '?', status 1]
    $ind++; return $set->('?', 1, undef) if $cur eq '--';   # [XCU getopts: '--']
    $off = 1 }
  my $ch = substr $cur, $off++, 1; my $last = $off >= length $cur; $off = 0 if $last;
  my $i = index $os, $ch;
  if ($ch eq ':' or $i < 0) {   # [XCU getopts: ':' is no option]
    return $silent ? $set->('?', 0, $ch) : $warn->("Illegal option -$ch", sub { $set->('?', 0, undef) }) }
  # [XCU getopts STDERR: $0 named]
  return $set->($ch, 0, undef) unless substr($os, $i + 1, 1) eq ':';   # POSIX: OPTARG unset (rule E; dash: empty) [XCU getopts]
  unless ($last) { my $arg = substr $cur, $off; $off = 0; return $set->($ch, 0, $arg) }   # [XCU getopts: the rest is the argument]
  return $set->($ch, 0, $a[$ind++ - 1]) if defined $a[$ind - 1];
  # [XCU getopts: a missing argument: ':' or '?', status 0]
  $silent ? $set->(':', 0, $ch) : $warn->("No arg for -$ch option", sub { $set->('?', 0, undef) }) }

sub b_unset {   # [XCU 2.15 unset]
  my ($c, $argv, $env, $k) = @_; my (undef, @n) = @$argv; my $sh = $c->{sh};
  my $f = 'v';   # options, as dash reads them (from expansions; the parser takes only -f or -v): -f, -v, grouped or not, the
  while (@n && $n[0] =~ /^-./) {   # last counts; '--' ends them [XCU 2.15 unset (12.2 G5, G10); -f with -v: A5]
    my $o = shift @n; last if $o eq '--';
    return sfail($c, 2, "unset: Illegal option -$1") if $o =~ /^-[fv]*([^fv])/;   # [XCU 2.8.1]
    $f = substr $o, -1 }
  for (@n) {
    if ($f eq 'f') { delete $sh->{cmd}{$_}; next }   # [XCU 2.15 unset -f]
    # X35 (the user, 2026-11-08: as dash): a word that is not a name, from an expansion (a literal one the parser
    # rejects), stops the shell with status 2, as any error of a special builtin; the names before it are already unset [XCU 2.8.1]
    return sfail($c, 2, "unset: $_: bad variable name") unless /^[A-Za-z_][A-Za-z0-9_]*\z/;
    return sfail($c, 2, "unset: $_: is read only") if $sh->{ro}{$_};   # [XCU 2.15 unset: readonly; 2.8.1]
    delete $sh->{vars}{$_}; delete $sh->{exp}{$_} }   # [XCU 2.15 unset; no option: unspec, A5]
  $k->(0) }

sub b_kill {   # kill ... $$: the shell takes the signal itself (F9); every other form goes to the program kill [XCU kill]
  my ($c, $argv, $env, $k) = @_; my (undef, @a) = @$argv; my $sh = $c->{sh};
  # JH4, part c (the user, 2026-11-14: way A, provisionally; X63): the options are read once: -s NAME, or one word of a
  # dash with letters and digits that does not start with -l; then a '--'.  $s: the signal; @ids: the process IDs
  # [XCU kill: -s NAME, -N, -NAME (XSI), '--'; a negative first: a signal]
  my ($s, @ids) = ('TERM', @a);
  if (@ids && $ids[0] eq '-s') { shift @ids; $s = shift @ids }
  elsif (@ids && $ids[0] =~ /^-([0-9A-Za-z]+)\z/ && $ids[0] !~ /^-l/) { $s = $1; shift @ids }
  my $dd = @ids && $ids[0] eq '--' ? shift @ids : undef;
  # K0 (the user, 2026-11-05): a signal (-N, -NAME, -s NAME), maybe '--', and no process ID: as both shells, status 2,
  # with dash's text (the program kill: status 1, a long usage text).  'kill -s' alone: the program [XCU kill: >0]
  return ProcSS::msg($c, "kill: Usage: kill [-s sigspec | -signum | -sigspec] [pid | job]... or\nkill -l [exitstatus]", ProcSS::done($k, 2))
    if !@ids && "@a" ne '-s';
  if (defined $s) { $s = $SIGNAME{$s} // $s if $s =~ /^[0-9]+\z/; $s =~ s/^SIG// }   # [XCU kill -s 0]
  # The shell takes the signal itself only when the signal is one that exists (0 is EXIT here), every word left is a
  # number (a process ID, or a group's with '-') and $$ is among them.  Every other form goes to the program kill as
  # written: it refuses what is no signal or no process ID, and the shell goes on
  # kill is intrinsic: the program is looked up in command -p's PATH, not the shell's (where that has none, as on Windows
  # without @BIN: the shell's, as before) [XCU 1.7: no PATH search; kill (job IDs "if supported"): R-program]
  my $look = (ProcSS::find_cmd($c, 'kill', $DEFPATH))[0] ? $DEFPATH : undef;
  return ProcSS::spawn($c, $c->{map}, $argv, $env, $k, $look)
    unless defined $s && ($s eq 'EXIT' || $SIGNUM{$s}) && !grep(!/^-?[0-9]+\z/, @ids) && grep $_ eq $sh->{pid}, @ids;
  my $harmless = $s =~ /^(?:CHLD|CLD|URG|WINCH|CONT)\z/;   # post4-0.04: by default these do nothing to the shell (0 is EXIT here)
  # [XBD <signal.h> default actions: not in these texts]
  my @other = grep $_ ne $sh->{pid}, @ids;
  my $m = $sh->{main} // $sh;   # $$ is the main shell, also in a subshell: its trap counts (L6) [XCU 2.5.2]
  my $self = sub {
    my $t = $m->{trap}{$s};
    return ProcSS::defer($k, 0) if $s eq 'EXIT' || $harmless && !defined $t;   # kill -0 $$ only tests; as both shells, status 0
    return ProcSS::defer($k, 0) if defined $t && $t eq '';            # ignored [XCU 2.15 trap]
    return ProcSS::defer($k, 0) if $Proc::ShellSpawn::IGN0{$s};       # X49: ignored on entry, so no trap: nothing, as both shells
    return do { $sh->{q} = 0; run_trap($c, $s, sub { ProcSS::defer($k, 0) }) }   # the action as after kill, status 0, as both
      if defined $t && $m == $sh;   # shells [XCU 2.15 trap; 2.12: after the foreground command]
    if (defined $t) { my $h = $m->{tsub}{$s}; $h->($s) if $h; return ProcSS::defer($k, 0) }   # as a real signal:
                                                                                      # the trap runs in the main shell
    $m->{trap}{EXIT} = '' if exists $m->{trap}{EXIT};         # a death by the signal runs no EXIT trap [XCU 2.15 trap unspec: A5]
    $Proc::ShellSpawn::SIGNALLED = $s;                                 # the caller may die by it too (try.pl does)
    $sh->{die}->(128 + ($SIGNUM{$s} // 15)) };                 # the whole string ends, as sh -c would [XCU 2.8.2 impl-def: both]
  return $self->() unless @other;
  ProcSS::spawn($c, $c->{map}, ['kill', "-$s", (defined $dd ? '--' : ()), @other], $env, sub { $self->() }, $look) }

1;

__END__

=head1 NAME

Proc::ShellSpawn::Large - the part of Proc::ShellSpawn that runs what only the parser Proc::ShellSubset::Large takes (EXPERIMENTAL)

=head1 SYNOPSIS

  use Proc::ShellSubset::Large;
  use Proc::ShellSpawn;            # loads this module when it is needed
  my ($status) = Proc::ShellSpawn::run('f() { echo "$#"; }; f a b');

=head1 DESCRIPTION

This module is not for direct use.  L<Proc::ShellSpawn>, which runs shell
command strings, loads it when a string needs it, and calls its functions by
name, through its tables of commands (C<@Proc::ShellSpawn::CMDS>).  Three
parsers can read the strings: L<Proc::ShellSubset::Small>,
L<Proc::ShellSubset> and L<Proc::ShellSubset::Large>; L<Proc::ShellSpawn>
uses the largest that the program has loaded.  This module has the code for
what the parse trees of the largest hold beyond those of the two smaller
ones:

=over 4

=item *

function definitions and calls;

=item *

C<export>, C<readonly> and C<local>;

=item *

C<exec> with redirections and no command (C<< exec >log >>): the redirections
then hold for the rest of the string;

=item *

the built-in commands C<.>, C<command>, C<eval>, C<getopts>, C<return>,
C<set>, C<shift>, C<trap>, C<umask>, C<unset> and C<wait>;

=item *

a part of three commands that are otherwise programs.  A C<kill> whose
target is C<$$>, the shell itself, is done here; every other C<kill> runs
the program.  Of C<test> and C<[>, the comparisons C<< s1 < s2 >> and
C<< s1 > s2 >>, which the programs of coreutils do not know, are done here, by
the order of the command's locale (C<LC_COLLATE>), as the functions of
L<Proc::ShellSpawn::Programs> do them.  Every other form goes on to those
functions or to the program.  For C<pwd> the variable C<PWD> is given the
shell's own directory here, and the rest goes on likewise.

=back

The other built-in commands are in L<Proc::ShellSpawn::Builtins>.  What each
does: F<doc/large-subset/large-subset-spec.md>, sections 3 and 5.

=head1 VARIABLES

=over 4

=item C<$Proc::ShellSpawn::Large::UNSUPPORTED>

248: the exit status with which the shell stops when something outside the
subset shows up only while the string runs (the text of C<eval> that the
parser refuses, say).  The message on the standard error is
C<Proc::ShellSubset::Large: ... is not supported>, and it is what
C<Proc::ShellSpawn::run> then returns.  (sh gives the status 2 for a syntax
error; since 2 is common among commands, 248 was chosen, a number that
commands rarely use.)  A program may change the variable.

=item C<$Proc::ShellSpawn::Large::DEFPATH>

F</usr/bin:/bin>: the directories that C<command -p> searches; it has no
other use.  A program may change it.

=back

=head1 SEE ALSO

L<Proc::ShellSpawn>, L<Proc::ShellSpawn::Builtins>, L<Proc::ShellSubset::Large>.

=cut
