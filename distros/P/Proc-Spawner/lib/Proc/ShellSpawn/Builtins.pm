package Proc::ShellSpawn::Builtins;   # builtins run by the large subset: one function per builtin (B1-B3 of "Shell Corpus Gaps")
our $VERSION = '0.16';
use strict; use warnings; use feature 'current_sub';
use Proc::ShellSpawn;
# JU3 (post-0.12, the user, 2026-11-15): the shell layer's functions are called through the alias ProcSS (Proc::ShellSpawn
# sets it), not imported; lines longer than 132 columns because of it stay unwrapped (the user's word, an exception to JQ1)
# POSIX.1-2024 (D7): [XCU u] as specified; [XCU u unspec|impl-def: RULE] RULE decides; [not POSIX: who]; [≠POSIX XCU u] departs

# A builtin counts as implemented when its entry is here; Proc::ShellSpawn looks command names up in
# @Proc::ShellSpawn::CMDS, where this table comes first.  Each handler: NAME->(CONTEXT, ARGV, ENV, K), calls K once.
# alias unalias jobs fg bg hash type ulimit: [XCU 1.7] intrinsic, found without PATH; times: [XCU 2.15] special
my @B2 = qw(history fc bind help compopt logout);   # B2: interactive only; they do nothing here (unless 'dash')
our %CMD = ((map +($_ => [__PACKAGE__ . "::b_$_"]), qw(alias unalias jobs fg bg hash type times ulimit)),
            (map +($_ => [__PACKAGE__ . '::b_interactive']), @B2));
unshift @Proc::ShellSpawn::CMDS, \%CMD;

sub sq { my $v = shift; my $o = '';   # as dash quotes values in listings: 'a'"'"'b'; a leading quote gives ''"'"...
  while (1) { $v =~ /\G([^']*)/gc; $o .= "'$1'"; last unless $v =~ /\G('+)/gc; $o .= qq("$1"); last if pos $v == length $v }
  $o }

# ------------------------------------------------------------------ B1: alias, unalias
# The parser expands aliases in the lines after their definition; here the table is kept for eval and '.' texts.
sub b_alias {
  my ($c, $argv, $env, $k) = @_; my $al = $c->{sh}{alias}; my @a = @$argv[1 .. $#$argv];
  return Proc::ShellSpawn::Large::unsupported($c, "'alias' in the text of eval or '.'") if $c->{sh}{intext};
  shift @a if @a && $a[0] eq '--';   # [XCU 1.4] a first "--" discarded (OPTIONS None); then nothing: the listing
  # [XCU alias STDOUT] "%s=%s\n", quoted for reinput; the order: unspec, B1 sorts
  return ProcSS::put($c, 1, join('', map "$_=" . sq($al->{$_}) . "\n", sort keys %$al), ProcSS::done($k, 0)) unless @a;   # dash: hash order
  my ($out, $err) = ('', '');
  for (@a) { if (/^([^=]+)=(.*)\z/s) { $al->{$1} = $2 } elsif (exists $al->{$_}) { $out .= "$_=" . sq($al->{$_}) . "\n" }
             else { $err .= "alias: $_ not found\n" } }   # [XCU alias] >0
  ProcSS::put($c, 1, $out, sub { ProcSS::put($c, 2, $err, ProcSS::done($k, $err ne '' ? 1 : 0)) }) }
sub b_unalias {
  my ($c, $argv, $env, $k) = @_; my $al = $c->{sh}{alias}; my @a = @$argv[1 .. $#$argv];
  return Proc::ShellSpawn::Large::unsupported($c, "'unalias' in the text of eval or '.'") if $c->{sh}{intext};
  if (@a && $a[0] eq '-a') { %$al = (); return $k->(0) }   # [XCU unalias -a] (the operands after it: ignored, as dash)
  shift @a if @a && $a[0] eq '--';   # [XBD 12.2 G10] "--" ends the options (the parser refuses it);
                                     #   no operand left: [XCU unalias unspec: A5] status 0, as dash
  my $err = ''; for (@a) { exists $al->{$_} ? delete $al->{$_} : ($err .= "unalias: $_ not found\n") }   # [XCU unalias] >0
  ProcSS::put($c, 2, $err, ProcSS::done($k, $err ne '' ? 1 : 0)) }

# ------------------------------------------------------------------ B2: interactive-only builtins
sub b_interactive {   # nothing (the default), or as dash, which has none of them: a program by that name, or not found
  # history bind help logout: [XCU 2.9.1.4 unspec: B2]; compopt: [XCU 1.7 impl-def: B2]
  # fc: [XCU fc unspec (no history in sh -c): B2]; 'dash': [XCU 1.7] fc intrinsic, never looked up in PATH: not found
  # (dash has no fc; fc is optional, [XCU fc] UP), as type says
  my ($c, $argv, $env, $k) = @_;
  return $k->(0) unless $c->{sh}{interactive} eq 'dash';
  return ProcSS::msg($c, "$argv->[0]: not found", ProcSS::done($k, 127)) if $argv->[0] eq 'fc';   # [XCU 2.9.1.4 1.d, e]
  ProcSS::spawn($c, $c->{map}, $argv, $env, $k) }

# ------------------------------------------------------------------ B3: as dash
sub b_jobs {   # dash's format in sh -c: "[N] + Running", padded to column 33, without the command's text; -l adds the
  # process ID, -p prints it alone.  In a pipeline element or $( ) the shell's jobs are listed too, as bash does (rule E)
  # Operands %N, %%, %+, %- (post-0.04) list those jobs, in that order; one that does not exist: dash's message, status 2.
  # A job that has ended and was not reported yet: "Done", or "Done(N)" for status N, or, when a signal ended its last
  # command's process, the system's description of the signal ("Terminated", as both shells; D7), once; then it leaves this shell's
  # list (in a pipeline element or $( ), only that shell's copy), and wait no longer knows its process ID, as dash.  -p
  # prints its process ID and keeps it (dash: no status reported).  A job's number: the lowest one free when the shell's
  # jobs are first listed after it started (dash's slots: a number freed by a report is used again), then kept.
  # [XCU jobs STDOUT] "[%d] %c %s %s\n"; [≠POSIX XCU jobs] <command> left out (B3: dash in sh -c)
  my ($c, $argv, $env, $k) = @_; my $sh = $c->{sh}; my @a = @$argv[1 .. $#$argv]; my $f = '';
  $f .= $1 while @a && $a[0] =~ /^-([lp]+)\z/ && shift @a;   # [XCU jobs] -l -p, grouped (XBD 12.2 G5)
  shift @a if @a && $a[0] eq '--';   # [XBD 12.2 G10] "--" ends the options (the parser refuses it)
  my @j = (@{$sh->{ljobs} // []}, @{$sh->{jobl}}); my ($st, %gone) = 0;
  my %used = map +($_->{num} => 1), grep defined $_->{num}, @j;   # [XCU jobs] <job-number> unspec: A5 (dash's slots)
  for (grep !defined $_->{num}, @j) { my $n = 1; $n++ while $used{$n}; $used{$_->{num} = $n} = 1 }
  my $line = sub { my $i = shift; my $j = $j[$i]; my $pid = $j->{first} // $j->{pids}[0] // 0; return "$pid\n" if $f =~ /p/;
    $gone{$j} = 1 if defined $j->{st};   # [XCU jobs] its termination status reported: the job and its process ID removed
    my $h = sprintf "[%d] %s %s", $j->{num}, $i == $#j ? '+' : $i == $#j - 1 ? '-' : ' ', $f =~ /l/ ? "$pid " : '';
    # [XCU jobs] <current> + -; <state> Running, Done, Done(code); terminated by a signal: "visibly distinct" and naming
    # the signal, the format unspecified: strsignal's text, as both shells (A5); where there is no strsignal (Windows),
    # "Signal N"
    my $state = !defined $j->{st} ? 'Running' : !$j->{sig} ? ($j->{st} ? "Done($j->{st})" : 'Done')
      : (Proc::Spawner::__strsignal($j->{sig}))[0] // "Signal $j->{sig}";
    sprintf "%s%-*s\n", $h, 33 - length $h, $state };
  my @out = @a ? () : map +[1, $line->($_)], 0 .. $#j;   # [XCU jobs] the running ones, and those ended, not yet reported
  for (@a) { my ($n) = /^%([0-9]+)\z/;   # [XCU jobs] job_id (XBD 3.182): %N %% %+ %-
    my ($i) = defined $n ? grep($j[$_]{num} == $n, 0 .. $#j) : $_ eq '%-' ? $#j - 1 : /^%[%+]\z/ ? $#j : undef;
    if (defined $i && $i >= 0 && !$gone{$j[$i]}) { push @out, [1, $line->($i)] }
    else { push @out, [2, "jobs: No such job: $_"]; $st = 2 } }   # [XCU jobs] >0 (B3: 2)
  for my $l (grep defined, $sh->{ljobs}, $sh->{jobl}) { @$l = grep !$gone{$_}, @$l }
  ProcSS::loop_async(sub { my $next = shift; my $o = shift @out or return $k->($st);
    $o->[0] == 1 ? ProcSS::put($c, 1, $o->[1], $next) : ProcSS::msg($c, $o->[1], $next) }) }
sub b_bg { my ($c, $argv, $env, $k) = @_; my @a = @$argv[1 .. $#$argv];   # [XCU bg fg] no job control: error
  shift @a if @a && $a[0] eq '--'; my $j = $a[0];   # [XCU 1.4] a first "--" discarded (OPTIONS None)
  ProcSS::msg($c, defined $j ? "$argv->[0]: job $j not created under job control" : "$argv->[0]: No current job", ProcSS::done($k, 2)) }
*b_fg = \&b_bg;

my %DASHBI = map +($_ => 1), qw(. : [ alias bg break cd chdir command continue echo eval exec exit export false fg getopts hash
  jobs kill local printf pwd read readonly return set shift test times trap true type ulimit umask unalias unset wait);
my %DASHKW = map +($_ => 1), qw(! { } case do done elif else esac fi for if in then until while);
my %B2 = map +($_ => 1), @B2;
sub b_hash {   # [XCU hash]
  my ($c, $argv, $env, $k) = @_; my $h = $c->{sh}{hash}; my @a = @$argv[1 .. $#$argv];
  if (@a && $a[0] eq '-r') { %$h = (); return $k->(0) }   # [XCU hash -r] (the operands after it: ignored, as dash)
  shift @a if @a && $a[0] eq '--';   # [XBD 12.2 G10] "--" ends the options (the parser refuses it); none left: the listing
  # [XCU hash STDOUT] format unspec: B3; [XCU hash] the list emptied when PATH changes (Proc::ShellSpawn's path_hash);
  # [XCU hash] built-ins never reported, also one that ran as a program and was remembered (pwd, test outside %INPROC)
  my $dash = $c->{sh}{interactive} eq 'dash'; my $bi = sub { $DASHBI{$_[0]} || $B2{$_[0]} && !$dash };   # as type names them
  return ProcSS::put($c, 1, join('', map $bi->($_) ? () : "$h->{$_}\n", sort keys %$h), ProcSS::done($k, 0)) unless @a;
  my @bad;
  # [XCU hash] built-ins (B2's names too, unless 'dash': as type says) and functions neither recorded nor reported; a name
  # with '/': [XCU hash unspec: A5]; 'dash': fc not found, never looked up in PATH ([XCU 1.7] intrinsic, as type and b_interactive)
  for (@a) { next if $bi->($_) || $c->{sh}{cmd}{$_}; push(@bad, "$_: not found"), next if $_ eq 'fc' && $dash;
    my ($p, undef, undef, $e) = ProcSS::find_cmd($c, $_, ProcSS::var($c, 'PATH'));
    if (defined $p) { $h->{$_} = $p unless ProcSS::has_dir($_) } else { push @bad, "$_: " . ProcSS::not_found($e) } }   # (X72)
  my $st = @bad ? 1 : 0;   # one message per name not found, each after the one before; [XCU hash unspec: A5] an error
  ProcSS::loop_async(sub { my $next = shift; @bad ? ProcSS::msg($c, "hash: " . shift(@bad), $next) : $k->($st) }) }
sub b_type {   # [XCU type]; the lines in the operands' order, a name not found as a message on fd 2 between them
  my ($c, $argv, $env, $k) = @_; my $sh = $c->{sh}; my @a = @$argv[1 .. $#$argv]; my ($st, @out) = 0;
  shift @a if @a && $a[0] eq '--';   # [XCU 1.4] a first "--" discarded (OPTIONS None; the parser refuses it)
  my $dash = $sh->{interactive} eq 'dash';
  my $out = sub { @out && $out[-1][0] == 1 ? ($out[-1][1] .= $_[0]) : push @out, [1, $_[0]] };
  my $nf = sub { push @out, [2, "$_[0]: not found"]; $st = 127 };   # [XCU 1.4] a diagnostic, on stderr; [XCU type] >0 (A5: 127)
  for my $n (@a) {
    if ($DASHKW{$n}) { $out->("$n is a shell keyword\n") }   # [XCU type STDOUT] format unspec: B3
    elsif (exists $sh->{alias}{$n}) { $out->("$n is an alias for $sh->{alias}{$n}\n") }
    elsif ($sh->{cmd}{$n}) { $out->("$n is a shell function\n") }
    elsif ($Proc::ShellSpawn::SPECIAL{$n}) { $out->("$n is a special shell builtin\n") }
    elsif ($DASHBI{$n} || $B2{$n} && !$dash) { $out->("$n is a shell builtin\n") }   # [XCU type] B2's names: built-ins, as they run
    elsif ($n eq 'fc' && $dash) { $nf->($n) }   # 'dash': [XCU 1.7] fc intrinsic: no PATH search; dash has none (b_interactive)
    # [XCU type; hash] a remembered path: the list is emptied when PATH changes (Proc::ShellSpawn's path_hash)
    elsif (!ProcSS::has_dir($n) && $sh->{hash}{$n}) { $out->("$n is a tracked alias for $sh->{hash}{$n}\n") }
    else { my ($p) = ProcSS::has_dir($n) ? (-x ProcSS::path_in($c, $n) && !-d _ ? $n : undef)
        : ProcSS::find_cmd($c, $n, ProcSS::var($c, 'PATH'));
      defined $p ? $out->("$n is $p\n") : $nf->($n) } }
  ProcSS::loop_async(sub { my $next = shift; my $o = shift @out or return $k->($st);
    $o->[0] == 1 ? ProcSS::put($c, 1, $o->[1], $next) : ProcSS::msg($c, $o->[1], $next) }) }
sub b_times {   # the shell's own and its children's user and system time; [XCU times]
  my ($c, $argv, $env, $k) = @_; my @t = times;
  my $f = sub { my $s = shift; sprintf '%dm%.6fs', int($s / 60), $s - 60 * int($s / 60) };   # [XCU times] "%dm%fs"
  ProcSS::put($c, 1, join(' ', map $f->($_), @t[0, 1]) . "\n" . join(' ', map $f->($_), @t[2, 3]) . "\n", ProcSS::done($k, 0)) }

# ulimit, reading only: dash's letters and units; the limits of this Perl process, from getrlimit (Proc::Spawner's
# XSUB; post-0.08: before, /proc/self/limits or a shell's ulimit).  POSIX units: blocks of 512 bytes for -f and -c,
# KiB for -s -d -m -l -v.
# [XCU ulimit] -f, -S by default; units; "%1d\n", "unlimited\n"; -m -l: [not POSIX: dash]; -t: XSI
my %UL = (t => ['CPU', 1], f => ['FSIZE', 512], d => ['DATA', 1024], s => ['STACK', 1024], c => ['CORE', 512],
          m => ['RSS', 1024], l => ['MEMLOCK', 1024], n => ['NOFILE', 1], v => ['AS', 1024]);
sub b_ulimit {
  my ($c, $argv, $env, $k) = @_; my ($hard, $r) = (0, 'f'); my @a = @$argv[1 .. $#$argv];
  require Proc::ShellSpawn::Large;   # (unsupported lives there; this module may run without it)
  # -H and -S both: [XCU ulimit unspec: A5] the last one counts, as dash; the resource: the last letter, as dash;
  # -a, other letters, setting (an operand): the parser refuses them (B3), so here too
  while (@a && $a[0] =~ /^-(.+)\z/s) { my $o = $1; shift @a; last if $o eq '-';   # [XBD 12.2 G10] "--" ends the options
    for (split //, $o) { if (/^[HS]\z/) { $hard = $_ eq 'H' } elsif ($UL{$_}) { $r = $_ }
                         else { return Proc::ShellSpawn::Large::unsupported($c, "'ulimit -$_'") } } }
  return Proc::ShellSpawn::Large::unsupported($c, "'ulimit' setting a limit") if @a;
  my ($name, $div) = @{$UL{$r}};
  my %res = defined &Proc::Spawner::__rlimits ? Proc::Spawner::__rlimits() : ();   # (none on Windows)
  my @v = defined $res{$name} ? Proc::Spawner::__getrlimit($res{$name}) : ();
  return Proc::ShellSpawn::Large::unsupported($c, "'ulimit -$r'") unless @v;
  my $v = $v[$hard ? 1 : 0];
  ProcSS::put($c, 1, ($v eq 'unlimited' ? $v : int($v / $div)) . "\n", ProcSS::done($k, 0)) }   # [XCU ulimit STDOUT]

1;
__END__

=head1 NAME

Proc::ShellSpawn::Builtins - built-in commands of Proc::ShellSpawn: alias, the job commands, and those of an interactive shell (EXPERIMENTAL)

=head1 SYNOPSIS

  use Proc::ShellSubset::Large;
  use Proc::ShellSpawn;            # loads this module
  # type and jobs write to the standard output of the Perl process
  my ($status) = Proc::ShellSpawn::run('type ls; sleep 1 & jobs');

=head1 DESCRIPTION

This module is not for direct use: L<Proc::ShellSpawn>, which runs shell
command strings (its function C<run>), loads it.  Each of its built-in
commands is one function.  A command counts as built in when the module's
table C<%Proc::ShellSpawn::Builtins::CMD> has an entry for its name: the
name, and as its value an array reference that holds the full name of the
function (C<< mycmd => ['My::Module::mycmd'] >>).  The module puts that table
first in C<@Proc::ShellSpawn::CMDS>, the list of tables in which
L<Proc::ShellSpawn> looks command names up.  Another module can add its own
table the same way:

  unshift @Proc::ShellSpawn::CMDS, \%mine;

The first table that has a name wins, so such a table can add commands and
replace these.  How a command's function is called is described in
F<doc/pspawn-extensions.md>.

The commands need the parser L<Proc::ShellSubset::Large>; C<run> uses the
largest parser that the program has loaded.  The two smaller parsers,
L<Proc::ShellSubset> and L<Proc::ShellSubset::Small>, refuse a string that
names one of these commands: C<run> then runs nothing, and returns the list
C<(undef, $error)>.

=over 4

=item C<alias>, C<unalias>

An alias holds from the line after its definition on, as in dash and bash
(a shell reads a whole line before it runs it).  The parser
L<Proc::ShellSubset::Large> itself puts the alias's value in place of its
name there.  What is left to these two commands is to keep the table of
aliases, for the text of C<eval> and of C<.>, which is parsed later, and to
print it.  The listing is sorted by name (dash lists in the order of its
hash table, bash sorted).  Defining or removing an alias inside the text of
C<eval> or of C<.> stops the shell, and C<run> returns 248, the status for
what is outside the subset (L<Proc::ShellSpawn/THE LANGUAGE>): the lines
after it were already parsed, without the change.

=item C<jobs>, C<bg>, C<fg>, C<hash>, C<type>, C<times>, C<ulimit>

They do what dash 0.5.12 does in C<sh -c>, the messages and statuses
included, except where POSIX.1-2024 specifies otherwise:

=over 4

=item *

a first argument C<--> is discarded (C<alias>, C<type>, C<bg>, C<fg>) or
ends the options (C<unalias>, C<hash>, C<jobs>, C<ulimit>);

=item *

C<type> writes "not found" to the standard error, with status 127.

=back

A job is a command list that the string started with C<&>.  Its programs
are ordinary processes, which run while the string goes on.  There is no
job control, as there is none in C<sh -c>: C<bg> and C<fg> only give dash's
message for that case, and status 2.

C<jobs> reports a job that has ended once, as C<Done> (it ended with status
0) or C<Done(N)> (with status N), in a line such as C<[1] - Done(3)>; the job
then leaves the list, and C<wait> no longer knows its process ID.  A new job
gets the lowest number that is free.  In both it does as dash.

C<ulimit> only reports a limit.  A string that sets one is refused by the
parser, since that would change the limits of the Perl process.  Of C<-H>
and C<-S> the last one given counts, as in dash.

=item C<history>, C<fc>, C<bind>, C<help>, C<compopt>, C<logout>

They have a meaning only in an interactive shell.  By default (the option
C<interactive> of L<Proc::ShellSpawn/run> is C<nop>) all six do nothing and
return 0, as bash mostly does, and C<type> calls them built in.  With
C<< interactive => 'dash' >> they
do what dash does, which has none of them: a program of that name is run if
C<PATH> has one, and otherwise the result is "not found", status 127.  With
that option C<fc> is the exception: POSIX never looks it up in C<PATH>, so it
is always "not found", 127.  The parser, L<Proc::ShellSubset::Large/parse>,
takes the same option; with its value C<reject> it refuses the six.

=back

=head1 POSIX CONFORMANCE

Where POSIX.1-2024 specifies what these commands do, they do that; where it
leaves the choice open, they mostly do as dash.  The comments in the code
cite the sections.

One departure is left, in C<jobs> (XCU jobs): it leaves out a job's command,
as dash does in C<sh -c>.  (A job that a signal ended is shown by the
system's description of the signal, C<Terminated> for SIGTERM, as dash and
bash show it; where the system has none, on Windows, by C<Signal N>.)

That the commands of an interactive shell do nothing is within what POSIX
allows.  It leaves C<history>, C<bind>, C<help> and C<logout> unspecified
(XCU 2.9.1.4, step 1.b).  C<fc> acts on the commands entered to an
interactive shell.  C<compopt>, which POSIX does not name, is run here
without a search of C<PATH>; XCU 1.7 leaves such further commands to the
implementation.

The whole account:
L<README.md, "POSIX conformance"|https://metacpan.org/dist/Proc-Spawner/view/README.md#my-posix-conformance>.

=head1 SEE ALSO

L<Proc::ShellSpawn>, L<Proc::ShellSpawn::Large>;
F<doc/large-subset/large-subset-spec.md>, the table "Builtins": which forms
of each command are taken.

=cut
