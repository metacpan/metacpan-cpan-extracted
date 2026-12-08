package Proc::Spawner::Graph;
our $VERSION = '0.16';
# EXPERIMENTAL.  The companion of Proc::Spawner: the spawn graph, which is what gets executed.  It says,
# for the current moment, which of our children and which of our own reads and writes use which open
# file, and carries on each process what to do when it ends.  That reaction may start new processes,
# each with its own reaction, close ends, read and write; so the graph grows and shrinks as it runs.
#
#   end   an open file the parent keeps for its children or for its own reads and writes:
#         { kind => 'r' | 'w' | 'file' | 'parent', fd => N, fh => HANDLE while open, n => HOLDS, what => TEXT,
#           pipe => NAME, peer => the other half (weak)    r and w
#           mode => '<' '>' '>>' '<>' '>|', path => PATH   file; parent: its access
#           forgotten => 1 once the parent has closed it,  g => the graph (weak) }
#         'parent': the parent's own fd N, which it never closes.  The others are close-on-exec, so a
#         child gets only what its fd table gives it.  Whoever needs an end holds it (hold); the last
#         release closes it.
#   proc  a child: { name, pid, argv => TEXT, edges => [[CHILD_FD, OP, END, KEEP], ...], on_exit => HANDLER,
#           st => 'pending' | 'running' | 'exited N' | 'signal N' | 'lost' | 'never', after => [PROC (weak), WORD] }
#         'after': the process whose end led to this start (for the pictures).
#   io    Perl's own reads and writes, $g->{io} = { ID => [END, '<' or '>'] }; drawn as the process 'Perl'.
#
# HANDLER (a code ref, or [NAME, DATA...]) and how each kind is called, and every method with its arguments and results:
# the POD at the end, and only there.  (perl_read_now and perl_write_now: X89, post-0.14; they are no nodes.)
# No strong reference cycles: the graph holds its processes, a process its ends and its HANDLER (with
# its DATA); ends refer back only weakly.  So DATA must not hold the graph: a handler gets it as an argument.
use strict; use warnings; use feature 'current_sub';
use Scalar::Util qw(refaddr weaken);
use Fcntl qw(F_SETFD FD_CLOEXEC F_GETFL F_SETFL O_RDONLY O_WRONLY O_RDWR O_CREAT O_TRUNC O_APPEND O_NONBLOCK S_ISFIFO S_ISREG);
use POSIX ();
use Proc::Spawner;

sub tr_ { &Proc::Spawner::tr_ }
our %OPEN = ('<' => O_RDONLY, '>' => O_WRONLY|O_CREAT|O_TRUNC, '>|' => O_WRONLY|O_CREAT|O_TRUNC,
             '>>' => O_WRONLY|O_CREAT|O_APPEND, '<>' => O_RDWR|O_CREAT);
my %RD = ('<' => 1, '<>' => 1);
my %WR = ('>' => 1, '>>' => 1, '>|' => 1, '<>' => 1);

sub new { my ($class, %o) = @_; bless { procs => [], io => {}, own => {}, pipes => 0, dot => $o{dot}, pics => 0 }, $class }

my %HANDLER;
sub handler {
  my $n = shift;
  $HANDLER{$n} //= do { no strict 'refs';
    unless (defined &$n) { (my $m = $n) =~ s/::[^:]+\z//; $m =~ s{::}{/}g; require "$m.pm" }
    \&$n } }
sub call { my ($h, @a) = @_; ref $h eq 'CODE' ? $h->(@a) : handler($h->[0])->(@a, @$h[1 .. $#$h]) }

# ------------------------------------------------------------------ ends
sub adopt {   # end $e gets the handle $fh, with one hold
  my ($g, $e, $fh, $what) = @_;
  Proc::Spawner::__set_cloexec(fileno $fh, 1);   # also when Perl gave it an fd <= $^F (Windows: not inherited)
  @$e{qw(fd fh n what)} = (fileno $fh, $fh, 1, $what); delete $e->{forgotten}; weaken($e->{g} = $g); $e }
sub peers { my @e = @_; $e[0]{peer} = $e[1]; $e[1]{peer} = $e[0]; weaken($_->{peer}) for @e; @e }
# Where /proc/self/fd cannot open a pipe end anew (no /proc: FreeBSD; RT #182479), a pipe of ours is a named FIFO,
# opened once more for Perl's own non-blocking writes and then unlinked: so Perl's flag never reaches the children.
our $REOPEN = -d '/proc/self/fd';
my ($FIFODIR, $FIFON);
sub fifo_pipe {   # (read handle, write handle, Perl's own non-blocking write handle), or () with $!
  $FIFODIR //= do { require File::Temp; File::Temp::tempdir('proc-spawner-XXXXXX', TMPDIR => 1, CLEANUP => 1) };
  my $p = "$FIFODIR/" . ++$FIFON; POSIX::mkfifo($p, 0600) or return;
  my ($r, $w, $nb);
  my $ok = sysopen($r, $p, O_RDONLY|O_NONBLOCK) && sysopen($w, $p, O_WRONLY) && sysopen($nb, $p, O_WRONLY|O_NONBLOCK);
  my $err = $!; unlink $p; $! = $err; $ok or return;
  fcntl($r, F_SETFL, fcntl($r, F_GETFL, 0) & ~O_NONBLOCK);   # the read end as pipe(2) gives it: blocking
  fcntl($nb, F_SETFD, FD_CLOEXEC); ($r, $w, $nb) }
sub new_pipe {   # (read end, write end)
  my $g = shift; my ($r, $w, $nb); my $n = ++$g->{pipes};
  if ($REOPEN || $Proc::Spawner::WIN) { pipe $r, $w or return } else { ($r, $w, $nb) = fifo_pipe() or return }   # (Windows:
                                                     # the loop writes without a non-blocking flag, W5;
                                                     # Wine's /proc is Linux's, not Windows')
  my @e = peers(map +{ kind => $_, pipe => $n }, qw(r w));
  adopt($g, $e[0], $r, "pipe $n read end"); adopt($g, $e[1], $w, "pipe $n write end"); $e[1]{nbw} = $nb if $nb;
  tr_("pipe $n: read end fd $e[0]{fd}, write end fd $e[1]{fd}"); @e }
sub file_end {   # the end for a file the caller opened as $fh
  my ($g, $fh, $mode, $path) = @_;
  my $e = adopt($g, { kind => 'file', mode => $mode, path => $path }, $fh, "file '$path' ($mode)");
  tr_("open fd $e->{fd} = '$path' ($mode)"); $e }
sub parent_end {   # the parent's own fd N
  my ($g, $n) = @_;
  $g->{own}{$n} //= { kind => 'parent', fd => $n, n => 0, what => "our fd $n", mode => access($n) } }
sub access {   # '<', '>' or '<>': how fd N was opened (read through a copy, so N stays untouched); Windows: '<>',
  return '<>' if $Proc::Spawner::WIN;   # unknown (no F_GETFL; the mode is used only in traces and pictures)
  my $d = POSIX::dup(shift) // return '<>';
  open my $h, '<&=', $d or return POSIX::close($d), '<>';
  (qw(< > <>))[fcntl($h, F_GETFL, 0) & 3] // '<>' }
sub hold { $_[0]{n}++ if $_[0] }
sub release {
  my $e = shift or return;
  return if !$e->{fh} or --$e->{n} > 0;
  tr_("close fd $e->{fd} ($e->{what})"); close delete $e->{fh}; $e->{forgotten} = 1;
  close delete $e->{nbw} if $e->{nbw};   # Perl's own write handle of a FIFO pipe (fifo_pipe): else no end of file
  $e->{g}->event("close $e->{what}") if $e->{g} }
sub op_of { my $e = shift; { r => '<', w => '>' }->{$e->{kind}} // ($e->{mode} =~ /^(<>|<)\z/ ? "$1" : '>') }

# ------------------------------------------------------------------ processes
# start(PATH, ARGV, ENVP, MAP, %opt): the POD.
sub start {
  my ($g, $path, $argv, $envp, $map, %o) = @_;
  my $node = delete $o{node};
  my %fds = map +($_ => $map->{$_} && $map->{$_}{fd}),   # an fd of ours under its own number: inherited
    grep { my $e = $map->{$_}; !($e && $e->{kind} eq 'parent' && $e->{fd} == $_) } keys %$map;
  my $n = $node // { argv => "@$argv",
    edges => [map [$_, op_of($map->{$_}), $map->{$_}], grep defined $map->{$_}, sort { $a <=> $b } keys %$map] };
  my $pid = Proc::Spawner::start($path, $argv, $envp, \%fds, %o, on_exit => sub { exited($g, $n, shift) }) or return;
  @$n{qw(pid st on_exit)} = ($pid, 'running', $o{on_exit});
  $n->{name} //= "p$pid";
  if (ref(my $c = $Proc::Spawner::CAUSE) eq 'ARRAY') { $n->{after} = [@$c]; weaken($n->{after}[0]) }
  push @{$g->{procs}}, $n unless $node;
  $g->event("start $n->{argv}"); $n }
sub exited {
  my ($g, $n, $w) = @_;
  $n->{wait} = $w;
  $n->{st} = !defined $w ? 'lost' : $w & 127 ? 'signal ' . ($w & 127) : 'exited ' . ($w >> 8);   # (Windows: no WIFSIGNALED)
  $g->event("exit $n->{argv} ($n->{st})"); $g->prune;
  local $Proc::Spawner::CAUSE = [$n, $n->{st}];   # processes started by the reaction are drawn after this one
  call($_, $g, $n, $w) for delete $n->{on_exit} // () }

# Perl's own reads and writes of an end
sub perl_read {   # one read of at most $len bytes
  my ($g, $e, $len, $h) = @_; my $id;
  $id = Proc::Spawner::on_read($e->{fd}, $len, sub { delete $g->{io}{$id}; call($h, $g, @_) });
  $g->{io}{$id} = [$e, '<']; $id }
sub perl_write {   # to a pipe or FIFO through an open file of our own, made non-blocking: the flag on the
  # shared one would reach the children writing to it too (L10).  Linux: /proc/self/fd/N opens anew; a pipe of
  # ours without /proc: the FIFO's handle opened for this (fifo_pipe).  Otherwise (a pipe we were given, without
  # /proc) the shared one stays blocking and takes PIPE_BUF bytes per write, which a writable pipe takes at once.
  my ($g, $e, $bytes, $h) = @_; my ($id, $nb);
  # Windows: the fd as it is (the loop writes a synchronous handle from a helper thread, W5).
  my ($to, $chunk) = $Proc::Spawner::WIN || !S_ISFIFO((POSIX::fstat($e->{fd}))[2] // 0) ? $e->{fd} : $e->{nbw} ? $e->{nbw}
    : sysopen($nb, "/proc/self/fd/$e->{fd}", O_WRONLY|O_NONBLOCK) ? $nb : ($e->{fd}, POSIX::PIPE_BUF());
  $id = Proc::Spawner::on_write($to, $bytes, sub { my $err = shift;
    undef $nb; delete $g->{io}{$id}; local $! = $err // 0; call($h, $g) }, $chunk);
  $g->{io}{$id} = [$e, '>']; $id }
sub perl_read_now {   # X89 (post-0.14): as perl_read's turn of the loop would read end $e, but at once and only if
  # there is something to read now (a regular file: always; another file: when select says it is readable): (BYTES), or
  # (undef) at end of file or on an error; () when there is nothing yet, while a read of ours is queued (so that nothing
  # overtakes it), and on Windows: then perl_read
  my ($g, $e, $len) = @_;
  return if $Proc::Spawner::WIN || grep $_->[1] eq '<', values %{$g->{io}};
  my $fd = $e->{fd}; my $mode = $e->{fh} ? $e->{ftype} //= ftype($fd) : ftype($fd);
  unless (S_ISREG($mode)) { my $r = ''; vec($r, $fd, 1) = 1; (select($r, undef, undef, 0) // 0) > 0 or return }
  my $got = POSIX::read($fd, my $bytes, $len);
  return if !defined $got && ($! == POSIX::EAGAIN() || $! == POSIX::EINTR());
  defined $got && $got + 0 ? $bytes : undef }   # ("0 but true": end of file)
sub perl_file_pos {   # (post-0.14) the position of end $e if it is a regular file, where a reader of ours may read ahead and
  # put the position back for whoever reads next (the builtin read); undef for any other file, and on Windows
  my ($g, $e) = @_; return if $Proc::Spawner::WIN;
  my $fd = $e->{fd}; my $mode = $e->{fh} ? $e->{ftype} //= ftype($fd) : ftype($fd);
  S_ISREG($mode) ? POSIX::lseek($fd, 0, 1) : undef }
sub ftype {   # the file type bits of fd N (stat's mode); for Perl's STDOUT, STDERR or STDIN on N through its handle (a
  my $fd = shift;   # fifth of the time of POSIX::fstat)
  for my $h (\*STDOUT, \*STDERR, \*STDIN) { my $n = fileno $h; return +(stat $h)[2] // 0 if defined $n && $n == $fd }
  (POSIX::fstat($fd))[2] // 0 }
sub perl_write_now {   # X89 (post-0.14): what end $e takes at once of $bytes, written now, as perl_write's turn of the loop
  # would write it (a pipe or FIFO: through a non-blocking file of our own, which an end of ours keeps until its last
  # release; another file: when select says it is writable, a regular file without asking): how many bytes (0: none,
  # perl_write takes the rest), or undef with $! (EPIPE: the reader is gone).  None while a write of ours is still
  # queued, so that nothing overtakes it; none on Windows (the loop writes there from a helper thread, W5).
  my ($g, $e, $bytes) = @_;
  return 0 if $Proc::Spawner::WIN || grep $_->[1] eq '>', values %{$g->{io}};
  my $fd = $e->{fd};   # (the type of an end of ours is kept: its fd stays the same file; the parent's may be another
  my $mode = $e->{fh} ? $e->{ftype} //= ftype($fd) : ftype($fd);   # between calls)
  my $n;
  if (S_ISFIFO($mode)) {
    my $h = $e->{nbw};
    unless ($h) {   # (no /proc: the loop's way, PIPE_BUF bytes a write when select says so; not here)
      $REOPEN && sysopen($h, "/proc/self/fd/$fd", O_WRONLY|O_NONBLOCK) or return 0;
      if ($e->{fh}) { Proc::Spawner::__set_cloexec(fileno $h, 1); $e->{nbw} = $h } }   # (release closes it)
    $n = syswrite $h, $bytes }
  else {
    unless (S_ISREG($mode)) { my $w = ''; vec($w, $fd, 1) = 1; (select(undef, $w, undef, 0) // 0) > 0 or return 0 }
    $n = POSIX::write($fd, $bytes, length $bytes) }
  defined $n ? $n + 0 : $! == POSIX::EAGAIN() || $! == POSIX::EINTR() ? 0 : undef }

# An ended process stays while it shares an end, or a pipe, with a process still to run or with one of
# our own reads and writes; then it is dropped, so a long loop does not grow the graph.
sub ends_of { map +($_->[2], $_->[2]{peer} // ()), @{$_[0]{edges}} }
sub prune {
  my $g = shift; my $live = qr/^(?:pending|running)/;
  my %live = map +(refaddr $_ => 1), (map ends_of($_), grep $_->{st} =~ $live, @{$g->{procs}}),
                                     map +($_->[0], $_->[0]{peer} // ()), values %{$g->{io}};
  @{$g->{procs}} = grep $_->{st} =~ $live || grep($live{refaddr $_}, ends_of($_)), @{$g->{procs}} }

sub event {   # with dot => DIR: the graph now, as DIR/trace-001.dot, ...
  my $g = shift; defined(my $dir = $g->{dot}) or return;
  my %seen; my @io = grep !$seen{refaddr $_->[0]}++, values %{$g->{io}};
  my $what = join ' and ', ('reading') x !!grep($_->[1] eq '<', @io), ('writing') x !!grep($_->[1] eq '>', @io);
  my @p = (@{$g->{procs}}, @io ? { name => 'Perl', argv => $what, edges => [map ['', $_->[1], $_->[0]], @io] } : ());
  my $f = sprintf '%s/trace-%03d.dot', $dir, ++$g->{pics};
  open my $o, '>', $f or return warn "$f: $!\n";
  print $o to_dot({ procs => \@p }, sprintf '%03d: %s', $g->{pics}, "@_") }

# ------------------------------------------------------------------ the notation
# The notation that parse reads: the POD (parse).
sub parse {
  my (%end, @procs, @after); my $ln = 0;
  my $bad = sub { die "$_[0] at line $ln\n" };
  for (split /\n/, shift) {
    $ln++; s/#.*//; s/^\s+|\s+$//g; next unless length;
    if (/^pipe (\w+)(.*)/) {
      my ($n, %st) = ("$1", map /^([rw]):forgotten\z/ ? ("$1", 1) : $bad->("bad pipe state '$_'"), split ' ', "$2");
      @end{"$n.r", "$n.w"} = peers(map +{ kind => $_, pipe => $n }, qw(r w));
      $end{"$n.$_"}{forgotten} = 1 for keys %st }
    elsif (/^file (\w+) (<>|>>|>\||<|>) (\S+)(?: (forgotten))?\z/) {
      $end{$1} = { kind => 'file', mode => "$2", path => "$3", $4 ? (forgotten => 1) : () } }
    elsif (/^(\w+): (.*)/) {
      my ($n, $argv, $edges, @rest) = ("$1", split /\s*\|\s*/, "$2");
      my $p = { name => $n, argv => $argv, edges => [], st => 'pending' };
      for (split ' ', $edges // '') {
        my ($fd, $op, $e, $keep) = /^(\d*)(<>|>>|>\||<|>)([\w.@]+)(\+?)\z/ or $bad->("bad edge '$_'");
        push @{$p->{edges}}, [$fd, $op, $end{$e} //= $e =~ /^@(\d+)\z/ ? { kind => 'parent', fd => "$1" }
                                                                      : $bad->("unknown end '$e'"), $keep] }
      for (@rest) { /^after (\w+)\s*(.*)/ ? push @after, [$p, "$1", "$2"] : ($p->{st} = $_) }
      push @procs, $p }
    else { $bad->("cannot read '$_'") } }
  my %byname = map +($_->{name} => $_), @procs;
  for (@after) { $_->[0]{after} = [$byname{$_->[1]} // die("after: no process $_->[1]\n"), $_->[2] || 'then'];
    weaken($_->[0]{after}[0]) }
  bless { procs => \@procs, ends => \%end, io => {}, own => {}, pipes => 0, pics => 0 } }

# ------------------------------------------------------------------ running a hand-written graph
# run($g, bin => DIR): the POD.  The parent closes its copy of an end when no process still to start uses it.
sub run {
  my ($g, %o) = @_;
  my ($perl) = grep $_->{name} eq 'Perl', @{$g->{procs}};
  @{$g->{procs}} = grep $_->{name} ne 'Perl', @{$g->{procs}};
  my @procs = @{$g->{procs}}; $_->{st} = 'pending' for @procs;   # a state written in the notation is for drawing
  my %ends = map +(refaddr $_->[2] => $_->[2]), map @{$_->{edges}}, @procs, $perl // ();
  for my $e (grep $_->{kind} ne 'parent', values %ends) {
    next if $e->{fh};
    if ($e->{kind} eq 'file') { sysopen my $fh, $e->{path}, $OPEN{$e->{mode}}, 0666 or die "$e->{path}: $!\n";
                                adopt($g, $e, $fh, "file $e->{path}") }
    else { my ($r, $w) = $e->{kind} eq 'r' ? ($e, $e->{peer}) : ($e->{peer}, $e);
           pipe my $rh, my $wh or die "pipe: $!\n"; adopt($g, $r, $rh, "pipe $r->{pipe} read end");
           adopt($g, $w, $wh, "pipe $w->{pipe} write end") } }
  hold($_->[2]) for map @{$_->{edges}}, @procs, $perl // ();   # each user holds its ends; the creator lets go
  my %all = map +(refaddr $_ => $_), map +($_, $_->{peer} // ()), values %ends;
  release($_) for grep $_->{kind} ne 'parent', values %all;
  my %got;
  for my $e (map $_->[2], @{$perl ? $perl->{edges} : []}) { $got{refaddr $e} = '';
    $g->perl_read($e, 65536, [__PACKAGE__ . '::collect', $e, \%got]) }
  launch($g, $_, $o{bin}) for grep !$_->{after}, @procs;
  Proc::Spawner::wait_until(sub { !grep($_->{st} eq 'running', @procs) && !%{$g->{io}} });
  my %res = map +($_->{name} => ($_->{wait} >> 8 || $_->{wait} & 127)), grep defined $_->{wait}, @procs;
  $res{Perl} = { map +($_->[2]{pipe} // $_->[2]{path} => $got{refaddr $_->[2]}), @{$perl->{edges}} } if $perl;
  \%res }
sub launch {
  my ($g, $p, $bin) = @_; my ($name, @args) = split ' ', $p->{argv};
  $g->start("$bin/$name", [$name, @args], undef, { map +($_->[0] => $_->[2]), @{$p->{edges}} },
            node => $p, on_exit => [__PACKAGE__ . '::then', $bin]) or die "spawn $name: $!\n";
  release($_->[2]) for @{$p->{edges}} }
sub then {   # on_exit of a hand-written graph's process: the processes after it
  my ($g, $p, $w, $bin) = @_; my $st = ($w // 0) >> 8 || ($w // 0) & 127;
  for my $q (grep $_->{st} eq 'pending' && $_->{after} && $_->{after}[0] == $p, @{$g->{procs}}) {
    my $word = $q->{after}[1];
    if ($word eq 'fail' ? $st : $word eq 'ok' ? !$st : 1) { launch($g, $q, $bin) }
    else { $q->{st} = 'never'; release($_->[2]) for @{$q->{edges}} } } }
sub collect {   # Perl's read of a hand-written graph's end: all of it
  my ($g, $b, $e, $got) = @_;
  return release($e) unless defined $b;
  $got->{refaddr $e} .= $b; $g->perl_read($e, 65536, [__PACKAGE__ . '::collect', $e, $got]) }

# ------------------------------------------------------------------ drawing
sub q_ { (my $s = "@_") =~ s/([&<>"])/'&#'.ord($1).';'/ge; $s }
sub id { 'e' . refaddr shift }

sub to_dot {   # Graphviz source for $g; $caption under the picture
  my ($g, $caption) = @_;
  my @procs = @{$g->{procs}};
  my %shown = map +(refaddr $_ => 1), @procs;
  my @edges = map { my $p = $_;   # an fd a child inherits unchanged from the parent is not drawn
    [$p, grep !($_->[2]{kind} eq 'parent' && $_->[0] eq $_->[2]{fd}), @{$p->{edges}}] } @procs;
  my (%end, %pipe, %first);
  for my $i (reverse 0 .. $#edges) { my ($p, @e) = @{$edges[$i]};
    for (@e) { $end{refaddr $_->[2]} = $_->[2]; $first{refaddr $_->[2]} = $i if $RD{$_->[1]} } }
  for my $e (values %end) { push @{$pipe{$e->{pipe}}}, $e if defined $e->{pipe} }
  my $dotted = sub { $_[0]{forgotten} ? 'dotted' : 'solid' };
  my @L = ('digraph G {',
    ' rankdir=' . ($ENV{RANKDIR} || 'LR') . '; nodesep=0.25; ranksep=0.45; bgcolor="transparent"; fontname="Helvetica";',
    ' node [fontname="Helvetica", fontsize=11, color="black", fontcolor="black"];',
    ' edge [fontname="Helvetica", fontsize=10, color="black", fontcolor="black", arrowsize=0.7];',
    defined $caption ? (sprintf ' label="%s"; labelloc=b; fontsize=10;', q_($caption)) : ());
  for my $e (sort { refaddr $a <=> refaddr $b } grep !defined $_->{pipe}, values %end) {
    push @L, sprintf ' %s [shape=%s, label="%s", style=%s];', id($e),
      $e->{kind} eq 'parent' ? ('cds', "Perl's fd $e->{fd}") : ('note', q_("$e->{mode} $e->{path}")), $dotted->($e) }
  for my $n (sort keys %pipe) {
    my %h = map +($_->{kind} => $_), map +($_, $_->{peer} // ()), @{$pipe{$n}};
    my ($r, $w) = map $h{$_} // { kind => $_, forgotten => 1 }, qw(r w);   # a half nobody holds any more
    my $cid = $n =~ s/\W/_/gr;
    push @L, " subgraph cluster_$cid {",
      qq(  label="pipe $n"; style="rounded,dashed"; color="#888888"; fontcolor="#888888"; fontsize=10;);
    push @L, sprintf '  %s [shape=circle, width=0.32, fixedsize=true, label="%s", style=%s];', id($_), $_->{kind}, $dotted->($_)
      for $w, $r;
    push @L, sprintf('  %s -> %s [penwidth=2.2, arrowhead=none];', id($w), id($r)), ' }' }
  for my $i (0 .. $#edges) {
    my ($p, @e) = @{$edges[$i]}; my $pn = 'P_' . ($p->{name} =~ s/\W/_/gr); my $st = $p->{st} // 'pending';
    if ($p->{name} eq 'Perl') {
      push @L, sprintf ' %s [shape=box, style="rounded,filled", fillcolor="#88888822", label="Perl: %s"];', $pn, q_($p->{argv}) }
    else {
      my @in = grep $RD{$_->[1]} && !$WR{$_->[1]}, @e; my @o = grep $WR{$_->[1]}, @e;
      my $rows = (@in > @o ? @in : @o) || 1;
      my $cell = sub { my ($side, $x) = @_;
        $x ? qq{<TD PORT="$side$x->[0]" BORDER="1" CELLPADDING="2">$x->[0]</TD>} : '<TD></TD>' };
      my $ended = $st !~ /^(pending|running|never)/;
      my $mid = q_($p->{argv}) . ($st ne 'pending' ? '<BR/><FONT POINT-SIZE="9">' . q_($st) . '</FONT>' : '');
      my $html = '<TABLE BORDER="0" CELLBORDER="0" CELLSPACING="0"' . ($ended ? ' BGCOLOR="#88888833"' : '') . '>';
      $html .= '<TR>' . $cell->(i => $in[$_]) . ($_ ? '' : qq{<TD ROWSPAN="$rows" CELLPADDING="5">$mid</TD>})
        . $cell->(o => $o[$_]) . '</TR>' for 0 .. $rows - 1;
      push @L, sprintf ' %s [shape=box, style=%s, margin=0, label=<%s</TABLE>>];', $pn,
        { pending => 'dashed', never => 'dashed', running => 'bold' }->{$st} // 'solid', $html }
    for (@e) {
      my ($fd, $op, $e, $keep) = @$_;
      my $k = $keep ? ', color="#2b7bb9", penwidth=2.2, label="keep", fontcolor="#2b7bb9"' : '';
      # a write into a pipe read by an earlier process closes a loop: drawn without pulling the layout
      $k .= ', constraint=false' if $e->{kind} eq 'w' && $e->{peer} && ($first{refaddr $e->{peer}} // 1e9) < $i;
      my $id = id($e);
      push @L, $fd eq '' ? ($RD{$op} ? " $id -> $pn [style=bold$k];" : " $pn -> $id [style=bold$k];")
        : !$WR{$op} ? " $id -> $pn:i$fd:w [arrowhead=normal$k];"
        : " $pn:o$fd:e -> $id [" . ($RD{$op} ? 'dir=both' : 'arrowhead=normal') . "$k];" }
    if (my ($q, $word) = @{$p->{after} // []}) {
      push @L, sprintf ' P_%s -> %s [style=dashed, color="#c07000", fontcolor="#c07000", label="%s", constraint=false];',
        $q->{name} =~ s/\W/_/gr, $pn, q_($word) if $q && $shown{refaddr $q} } }
  join '', map "$_\n", @L, '}' }

1;

__END__

=head1 NAME

Proc::Spawner::Graph - child processes and the pipes and files they share, closed when the last user is gone (EXPERIMENTAL)

=head1 SYNOPSIS

  use Proc::Spawner::Graph;                           # loads Proc::Spawner too

  # "echo hello | tr a-z A-Z", the output read by Perl
  my $g = Proc::Spawner::Graph->new;
  my ($r1, $w1) = $g->new_pipe or die "pipe: $!";    # echo's output, tr's input
  my ($r2, $w2) = $g->new_pipe or die "pipe: $!";    # tr's output, read below
  my ($out, $eof, %status) = ('');
  my $note = sub { my ($g, $proc, $status) = @_; $status{ $proc->{argv} } = $status };

  $g->start('/bin/echo', ['echo', 'hello'], undef, { 1 => $w1 }, on_exit => $note) or die "echo: $!";
  $g->start('/usr/bin/tr', ['tr', 'a-z', 'A-Z'], undef, { 0 => $r1, 1 => $w2 }, on_exit => $note)
    or die "tr: $!";
  # The children have their copies.  Give up ours, or tr never sees the end of its input.
  Proc::Spawner::Graph::release($_) for $r1, $w1, $w2;

  use feature 'current_sub';
  $g->perl_read($r2, 65536, sub {
    my ($g, $bytes) = @_;
    return $eof = 1 unless defined $bytes;            # the end of tr's output
    $out .= $bytes;
    $g->perl_read($r2, 65536, __SUB__) });            # read on
  Proc::Spawner::wait_until(sub { $eof && keys %status == 2 });
  Proc::Spawner::Graph::release($r2);
  print $out;                                         # HELLO

  # The same two processes, written in the module's notation, and run.  Here tr's output
  # is not redirected, so it goes to this process's standard output.
  my $h = Proc::Spawner::Graph::parse(<<'END');
    pipe p
    a: echo hello  | 1>p.w
    b: tr a-z A-Z  | 0<p.r
  END
  my $statuses = Proc::Spawner::Graph::run($h, bin => '/usr/bin');   # { a => 0, b => 0 }
  print "$_ ended with $statuses->{$_}\n" for sort keys %$statuses;

=head1 DESCRIPTION

A program that starts several children joined by pipes must close each of
its own copies of a pipe at the right moment: late enough that every child
which needs the pipe has got it, early enough that a reader sees the end of
its input.  This module keeps the books for that.  It is the layer between
L<Proc::Spawner>, which starts one child, and L<Proc::ShellSpawn>, which
runs shell command strings.

The I<spawn graph> has two kinds of nodes:

=over 4

=item *

An I<end> is something that this process can give to a child under a
descriptor number: the reading or the writing half of a pipe, a file that
was opened, or one of this process's own descriptors.  As a Perl value it
is a hash reference, which the methods below return and take.  A caller may
read its fields C<fd>, the number of this process's descriptor, and C<fh>,
the handle, which is there until the end is closed.

=item *

A I<process> is one start of one program: its arguments, and its table of
descriptors, each of which is an end.

=back

Each end counts its I<holds>.  Whoever still needs the end holds it; when
the last hold is released, this process closes its copy.  A process that is
started carries a I<handler> to call when it ends.  That handler may start
further processes, read, write and release ends; so the graph grows and
shrinks while it runs.

The handlers and the reads and writes are run by the event loop of
L<Proc::Spawner>: nothing happens until the function
C<Proc::Spawner::wait_until> or C<Proc::Spawner::poll> is called.  An
exception that a handler throws comes out of that call.

The module is EXPERIMENTAL: its interface may still change.  It exports
nothing.  Some of its functions are methods of the graph, others are plain
functions; the headings below show how each is called.

=head1 HANDLERS

A handler is what is called when something happens.  It is one of:

=over 4

=item *

a code reference;

=item *

an array reference C<[NAME, DATA...]>, where NAME is the full name of a
function (C<'My::Module::done'>).  The function's module is loaded when the
handler is first called, and the DATA are added at the end of its arguments:
C<< on_exit => ['My::Module::done', 7] >> is called as
C<My::Module::done($g, $proc, $status, 7)>.

=back

The second form holds no code, so it is safe to copy and to compare.  In
either form a handler gets the graph as its first argument.  The values that
a handler keeps (a closure's variables, the DATA) must not refer to the
graph: the graph refers to its processes, a process to its handler, and a
reference back would keep them all in memory for ever (nothing else goes
wrong).

A handler is called from the loop's queue: one at a time, never inside
another handler, never inside a signal.  It must not wait: calling
C<wait_until> in a handler dies.

=head1 METHODS AND FUNCTIONS

=head2 new

  my $g = Proc::Spawner::Graph->new;
  my $g = Proc::Spawner::Graph->new(dot => $dir);

A new, empty graph.  With C<dot>, the graph writes a picture of itself into
the directory C<$dir>, which must exist, at each event (a process started, a
process ended, an end closed by its last release): the files
F<trace-001.dot>, F<trace-002.dot> and so on, in the language of Graphviz
(see L</to_dot>).  The numbers start at 001 for each graph; a file that
cannot be written gives a warning.

=head2 new_pipe

  my ($read_end, $write_end) = $g->new_pipe or die "pipe: $!";

Makes a pipe, and returns its two ends, each with one hold, which is the
caller's.  On failure it returns the empty list and sets C<$!>.

=head2 file_end

  open my $fh, '>', $path or die;
  my $end = $g->file_end($fh, '>', $path);

The end for a file that the caller has opened as C<$fh>, with one hold.
The second argument is how it was opened (one of C<< < >>, C<< > >>, C<<< >> >>>,
C<< <> >>, C<< >| >>), and the third is its name; both are used only in the
pictures and in the lines given to C<$Proc::Spawner::TRACE>.  The graph
closes C<$fh> when the last hold is released.

=head2 parent_end

  my $end = $g->parent_end(2);

The end that stands for this process's own descriptor of that number.  The
graph never closes it, and it needs no hold (C<hold> and C<release> do
nothing to it).

=head2 hold, release

  Proc::Spawner::Graph::hold($end);
  Proc::Spawner::Graph::release($end);

Plain functions.  C<hold> adds a hold to an end.  C<release> takes one away;
when none is left, this process's copy of the end is closed, and the end is
I<forgotten>: nothing more can be done with it.  An end must be released
once for each hold, the first one included, which C<new_pipe> or
C<file_end> gave.

Starting a process takes no hold: the child gets its own copy of the
descriptor from the system.  So the usual order is: make the ends, start
every process that uses them, then release them.  For a process that is to
be started later, from a handler, keep a hold on its ends until it has been
started.  The reads and writes of this process (L</perl_read>,
L</perl_write>) take no hold either: keep a hold on an end until its last
read or write has been reported to the handler, as the SYNOPSIS does.

=head2 start

  my $proc = $g->start($path, \@argv, \@env, \%map, %options) or die "$path: $!";

Starts a program and returns its process node, a hash reference.  On
failure it returns C<undef> (the empty list in list context) and sets C<$!>.
C<$path>, C<\@argv> and C<\@env> are as for L<Proc::Spawner/start>: the
program's file, which is not looked up in C<PATH>; its arguments, its own
name first; and its environment as a list of C<"NAME=value"> strings, or
C<undef> for this process's environment.

C<\%map> gives the child's descriptors: each key is a descriptor number of
the child, each value an end, or C<undef> for a descriptor that is closed in
the child.  A descriptor of this process that the map does not name is
inherited by the child unless it has the close-on-exec flag, which Perl sets
on the files it opens above descriptor 2; so in practice the child has 0, 1
and 2 of this process and what the map names.  One kind of entry changes
nothing: C<< N => $g->parent_end(N) >>, this process's descriptor under its own
number, is inherited or not as if the map did not name it.

The options:

=over 4

=item C<< on_exit => HANDLER >>

Called as C<< HANDLER->($g, $proc, $status) >> when the child has ended.
C<$status> is the wait status (as C<$?>), or C<undef> if other code took
it first (a C<wait> or C<waitpid(-1, ...)> elsewhere in the program, or
C<$SIG{CHLD}> set to C<'IGNORE'>).

=item C<< node => $proc >>

For the use of L</run>: a process node that L</parse> made and that has not
been started is started, instead of a new node being made.

=item every option of L<Proc::Spawner/start>

but C<on_exit>, which is the one above: C<chdir>, C<umask>, C<sigdefault>
and the others.

=back

The fields of a process node that a caller may read: C<pid>; C<argv>, the
arguments joined by blanks; C<name> (C<pPID> unless the notation gave one);
C<st>, its state, one of C<pending>, C<running>, C<exited N>, C<signal N>,
C<lost> (other code took its status) and C<never> (which only L</run>
sets); and C<wait>, its wait status once it has ended.  To end a process,
send it a signal: C<< kill 'TERM', $proc->{pid} >>.

A process that has ended stays in the graph while it shares an end, or a
pipe, with a process that runs or is still to start, or with one of this
process's own reads and writes.  Then it is dropped, so that a long loop
does not make the graph grow.

=head2 perl_read

  $g->perl_read($end, $max, HANDLER);

One read by this process itself: when the end has something to read, at
most C<$max> bytes are read and the handler is called, once, as
C<< HANDLER->($g, $bytes) >>; at the end of the file as
C<< HANDLER->($g, undef) >>; on an error as C<< HANDLER->($g, undef, $errno) >>.
To read more, call it again.  A read that was asked for cannot be taken
back.

=head2 perl_write

  $g->perl_write($end, $bytes, HANDLER);

Writes all of C<$bytes> to the end, as fast as the reader takes them, then
calls C<< HANDLER->($g) >> with C<$!> set to C<0>.  If a write fails (the
reader is gone: C<EPIPE>), the rest is dropped, and the handler is called
with C<$!> set to that error.  (So a write's error comes in C<$!>, a read's
as an argument.)  For this the process must ignore or catch SIGPIPE: with
its default action that signal ends the process.  The write does not block
this process; and the pipe that the children share is not made
non-blocking for them.  A write that was asked for cannot be taken back.

=head2 perl_read_now, perl_write_now

  my @got = $g->perl_read_now($end, $max);
  my $n   = $g->perl_write_now($end, $bytes);

The same read and write, done at once, as far as that is possible without
waiting, and without the loop.

C<perl_read_now> returns the bytes; C<undef> at the end of the file and on an
error (the two are not told apart); and the empty list when nothing can be
read now, and when a read of C<perl_read> is still waiting (so that nothing
overtakes it).  On Windows it always returns the empty list.  After the
empty list, use C<perl_read>.

C<perl_write_now> returns how many bytes were written.  C<0> means none,
for the same three reasons; then use C<perl_write> for the rest.  On an
error it returns C<undef> and sets C<$!>.

=head2 perl_file_pos

  my $pos = $g->perl_file_pos($end);

If the end is a regular file: its position.  A reader may then read ahead,
and afterwards set the position back (C<POSIX::lseek> on the end's C<fd>)
for whoever reads the file next, a child for example.  For any other file,
and on Windows, C<undef>.

=head2 parse

  my $g = Proc::Spawner::Graph::parse($text);

A plain function.  It reads a graph that is written in the notation below,
and returns it; none of its processes is started, and no file is opened.  It
dies on a line that it cannot read, with the line's number, and for an
C<after> that names no process.

One node per line; C<#> starts a comment.

  pipe NAME                       a pipe: its ends are NAME.r and NAME.w
  file NAME MODE PATH             a file; MODE is one of < > >> <> >|
  PROC: ARGV | EDGES | after PROC2 WORD | STATE
  Perl: WHAT | <END               this process itself, reading END

In a line of a process the parts are separated by C<|>.  The first is ARGV,
the second the EDGES, which may be empty; the others are told by their first
word, and may be left out.  PROC is the process's name, a word; the name
C<Perl> is kept for the last kind of line, where WHAT is a text for the
picture and one or more ends follow, separated by blanks:
C<< Perl: reading | <p.r <q.r >>.

A file is opened by L</run>, as its MODE says: C<< > >> and C<< >| >> empty it,
C<<< >> >>> appends to it, and all but C<< < >> create it if need be.

=over 4

=item ARGV

The program and its arguments, split at blanks.  There is no quoting.

=item EDGES

The child's descriptors, separated by blanks.  Each is a descriptor number,
then C<< < >> (the child reads), C<< > >> (it writes) or C<< <> >> (both), then
an end: C<NAME.r> or C<NAME.w> for a pipe's half, C<NAME> for a file, C<@N>
for this process's descriptor N.  So C<< 0<p.r >> makes the reading half of
the pipe C<p> the child's standard input.  A C<+> after the end is drawn as
"keep" in the pictures, and has no other effect.

=item C<after PROC2 WORD>

The process is started when the process PROC2 has ended: with the WORD
C<fail> only if PROC2 ended with a status other than 0, with C<ok> only if
it ended with 0, with any other word always.  This part may be left out; the
process is then started at once.

=item STATE

C<running> or C<exited N>.  It is used for drawing only; L</run> starts
every process anew.  It may be left out.

=item C<r:forgotten>, C<w:forgotten> after a pipe's name, C<forgotten> after a file's path

For drawing only: that end is drawn as closed.

=back

=head2 run

  my $result = Proc::Spawner::Graph::run($g, bin => $dir);

A plain function.  It runs a graph that L</parse> returned, and waits until
every process has ended; so it cannot be called from a handler.  The option
C<bin> must be given.  Each process is started as the program C<$dir/NAME>,
where NAME is the first word of its ARGV, with the descriptors of its edges;
its other descriptors are inherited as L</start> says, so that of 0, 1 and
2 those that are not among the edges are this process's.  A process whose
C<after> condition does not hold is never started (its state becomes
C<never>).  C<run> dies if a program cannot be started.

It returns a hash reference: for each process that ran, its name and its
exit code, or, if a signal ended it, the signal's number (the result does
not tell the two apart; each node's field C<wait> has the full status).  A
process that was never started has no entry.  If the graph has a line
C<Perl:>, the entry
C<Perl> is a hash reference with all that this process read from each end,
under the pipe's name or the file's path.

=head2 to_dot

  my $source = Proc::Spawner::Graph::to_dot($g, $caption);

A plain function.  The source of a picture of the graph, for the program
C<dot> of Graphviz; C<$caption>, which may be left out, is written under the
picture.  In the picture a running process is bold, an ended one gray with
its status, a process not yet started dashed, and a forgotten end dotted.
The environment variable C<RANKDIR> gives the direction of the drawing
(default C<LR>, left to right).

=head1 VARIABLES

=over 4

=item C<$Proc::Spawner::Graph::REOPEN>

True where F</proc/self/fd> exists.  For its own writes, which must not
block, this process needs a second, non-blocking opening of a pipe's writing
end; making the shared one non-blocking would change it for the children
too.  Where the variable is true, a pipe is made by C<pipe>, and that
opening is got through F</proc/self/fd>.  Elsewhere (FreeBSD and the like) a
pipe is a named FIFO in a temporary directory, which is opened once more
for these writes and then unlinked.  To be read only.

=back

=head1 LIMITATIONS

The notation has no quoting: an argument cannot contain a blank.

What L<Proc::Spawner/LIMITATIONS> says holds here too; in short, the module
is for a program with one thread, and the action of SIGCHLD belongs to the
loop while it waits.  Only Linux has been tested, and Windows under Wine.

=head1 SEE ALSO

L<Proc::Spawner>, L<Proc::Spawner::Loop>, L<Proc::ShellSpawn>;
F<doc/pspawn-graph.md>, the design note, with the pictures and the checks
that were made; F<t/sgraph/> in the distribution, six graphs in the
notation and the program that checks them.

=cut
