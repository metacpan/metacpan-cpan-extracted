=head1 NAME

Vertigan::Logging - Levelled reporting and error handling for the Vertigan
libraries.

=head1 VERSION

Version 0.0.9

=head1 SYNOPSIS

  use Vertigan::Logging qw(:default last_error);

  error("write_file: can't replace $file: $!");   # an operation failed
  warning("file2hash: ignored 3 malformed lines"); # worked, with a caveat
  info("Imported 1,204 records");                  # normal progress
  debug("checkMod: id is primary key");            # tracing, hidden by default
  emit($msg, { level => 'warning' });              # the general form

  log_defaults(to => 'syslog', ident => 'myapp');  # all output to syslog
  emit_threshold('debug');                         # show debug messages too
  log_defaults(error => ['carp', \&alert_ops]);    # carp, then a hook

  my $why = last_error();                          # newest error message

=head1 DESCRIPTION

Here C<error> comes to its final rest: once a law unto itself, now one of four
voices that share their machinery with C<emit>. The programmer decides what is
worth saying, and triages it as C<error>, C<warning>, C<info> or C<debug>; the
application decides, at its pleasure, where each is to be heard: on STDERR or
STDOUT, in the system log, on a web page, through a hook of its own (to send
mail, say), or nowhere at all.

Vertigan::Logging reports messages at four levels, lowest first: C<debug>,
C<info>, C<warning> and C<error>. A message goes to the outputs set for its
level when the level is at or above the threshold; by default errors and
warnings carp, info goes to STDOUT and debug is hidden. Libraries report
with the level functions and never change settings; applications choose the
outputs once with L</log_defaults>.

The convention for library code: a programming mistake croaks, an operation
that fails reports with C<error> and returns false, an operation that works
with a caveat reports with C<warning>, and tracing uses C<debug>. Whether a
failure is fatal is the caller's choice: check the return value, or import a
module's C<:fatal> tag (see L</fatal_import>).

Settings are process-wide. Modules are loaded when they are first needed:
L<Vertigan::String> for a message with a character above U+02FF, L<Sys::Syslog>
for syslog on Unix, and on Windows L<Win32::EventLog> for the Event Log and
L<Win32::Sound> for the C<Beep> option, neither of which comes with Perl. A
program that calls C<chroot> and logs to syslog should say C<use Sys::Syslog;>
itself, as it can't be loaded later.

=head1 EXPORTS

  use Vertigan::Logging;                  # error warning info debug emit
                                          #   emit_threshold log_defaults
  use Vertigan::Logging qw(:mini);        # emit emit_threshold log_defaults
  use Vertigan::Logging qw(:mini error);  # the same, and error
  use Vertigan::Logging qw(:levels);      # error warning info debug
  use Vertigan::Logging qw(:all);         # everything, with last_error
                                          #   and prepend
  use Vertigan::Logging qw(:emoji);       # the defaults, and prepend('emoji')
  use Vertigan::Logging qw(:html);        # the defaults, and prepend('html')
  use Vertigan::Logging qw(:label);       # the defaults, and prepend('label')
  use Vertigan::Logging qw(:mini :emoji); # emit emit_threshold log_defaults,
                                          #   and prepend('emoji')

C<last_error> and C<prepend> are never exported by default; name them to
import them. C<:emoji>, C<:html> and C<:label> (or C<:labels>) import nothing
themselves: each makes the L</prepend> setting it is named after, for the
whole program, and any other tags or names are imported as usual. C<:default>
is the plain default list.

=head1 FUNCTIONS

=cut

package Vertigan::Logging;
use v5.16;
use warnings;
use Carp;
use Exporter ();
use Scalar::Util ();

# Mark this package as part of the error-reporting mechanism, so carp and
# croak report from the caller's point of view, never from a line that
# calls into this module (see %Carp::CarpInternal in Carp's POD).
$Carp::CarpInternal{+__PACKAGE__}++;
# The package of the :fatal wrappers (see _fatal_wrapper). With %Carp::Internal
# Carp never reports a line in it, but does report the line that called it.
$Carp::Internal{'Vertigan::Logging::Fatal'}++;

our $VERSION     = '0.0.9';
my  @LEVELS      = qw(error warning info debug);
our @EXPORT      = (@LEVELS, qw(emit emit_threshold log_defaults));
our @EXPORT_OK   = (@EXPORT, qw(last_error prepend));
our %EXPORT_TAGS = (
  'all'     => [ @EXPORT_OK ],
  'default' => [ @EXPORT ],
  'mini'    => [ qw(emit emit_threshold log_defaults) ],
  'levels'  => [ @LEVELS ],
);

# Rank of each level: a message is output when its rank is at least the
# threshold's.
my %RANK = (debug => 0, info => 1, warning => 2, error => 3);

my %LOGOPTIONS = (
  level    => 'info',      # threshold
  keep     => 0,           # entries kept per level
  error    => 'carp',
  warning  => 'carp',
  info     => 'stdout',
  debug    => 'stderr',
  ident    => undef,
  facility => 'user',
);

my %LOG   = map { $_ => [] } @LEVELS;   # kept entries, oldest first
my %NAMED = (errors => 'error', warnings => 'warning',
             info   => 'info',  debug    => 'debug');
# State, in a hash so it can be localised: 'last' is the newest error-level
# message, whatever 'keep' says; 'seq' counts error-level reports, which :fatal
# wrappers compare; 'quiet' is > 0 while such a wrapper runs (errors are not
# output); 'active' is true while a message goes to its outputs, and 'nested'
# while one reported by an output or hook is printed (see _report).
my %STATE = (last => undef, seq => 0, quiet => 0, active => 0, nested => 0);

# The settings that have a meaning here. log_defaults takes them in any case.
my %SETTING = map { $_ => 1 } (@LEVELS, qw(level to keep warn verbose ident
                               facility title source beep));

# What each level's text messages start with; undef is nothing. Set through
# prepend(), emit's 'prepend' and the :emoji, :html and :label import tags.
my %pp = (error => undef, warning => undef, info => undef, debug => undef);
# prepend => 'emoji': grinning, crying, worried and relieved faces.
my %EMOJI = (info    => "\x{1F600}", error => "\x{1F622}",
             warning => "\x{1F61F}", debug => "\x{1F60C}");

# Output names, and the older names that still work.
my %OUTPUT = map { $_ => 1 } qw(carp stderr stdout syslog croak die silent http);
my %OUTPUT_ALIAS = (warn => 'stderr', say => 'stdout', print => 'stdout',
                    debug => 'stdout');

# HTML escapes for the http output, applied in a single pass (so '&' is
# never escaped twice). Kept inline: Vertigan::String uses this module, so
# it is only loaded at run time, and only for text that needs it (see _text).
my %HTML_ESCAPE = ('&' => '&amp;', '<' => '&lt;', '>' => '&gt;',
                   '"' => '&quot;', "'" => '&#39;');

# Control characters that have a short name in a cleaned message (see _clean).
my %CONTROL = ("\n" => '\n', "\r" => '\r', "\e" => '\e', "\0" => '\0');

# Ident and facility of the Sys::Syslog session this module last opened
# (see _log_unix).
my %SYSLOG_SESSION;

# Syslog whitelists used by _log_unix(). Unknown names fall back to
# 'info' / 'user', preserving the previous Unix::Syslog behaviour.
my %SYSLOG_PRIORITIES = map { $_ => 1 }
  qw(emerg alert crit err warning notice info debug);
my %SYSLOG_FACILITIES = map { $_ => 1 }
  qw(user mail daemon auth syslog lpr news uucp cron authpriv ftp
     local0 local1 local2 local3 local4 local5 local6 local7);
my %SYSLOG_PRI = (error => 'err', warning => 'warning', info => 'info',
                  debug => 'debug');

# Exporter's import, after making the settings that the tags :emoji, :html
# and :label stand for. goto keeps the caller's frame, so Exporter exports to
# the caller. With no other argument left it exports the defaults.
sub import {
  my ($class, @args) = @_;
  my $preset = qr/\A:(emoji|html|labels?)\z/;
  for (@args) { prepend($1) if (defined && /$preset/); }
  @_ = ($class, grep { !(defined && /$preset/) } @args);
  goto &Exporter::import;
}

=head2 error, warning, info, debug

  error("read_file: can't open $file: $!");       # an operation failed
  return error("get_dir: $dir is not readable");  # report, return false
  warning("hash2file: kept the old mode on $file");
  info("Loaded 42 templates");
  debug("lock_file: got the lock after 3 tries");
  error("Upload failed", { title => 'Upload' });  # options for the outputs
  error($part1, $part2);                          # parts joined by spaces
  error(\@parts);                                 # the same, from an array

Each reports a message at its own level; message parts and the options
hashref work as for L</emit>, and a C<level> option is ignored. They return
nothing: an empty list in list context and C<undef> in scalar context, so
C<return error(...)> reports and returns false in one statement in a
function that returns a list. A function that returns a single value should
write C<error(...); return undef;>, so a failure keeps its place in a list
or hash it is used in.

B<NB:> The C<syslog> output and C<Beep> can change C<$!>, so use it in the
message, or copy it first, rather than after the call.

=cut

sub error   { _report('error',   scalar caller, 'error',   @_); return; }
sub warning { _report('warning', scalar caller, 'warning', @_); return; }
sub info    { _report('info',    scalar caller, 'info',    @_); return; }
sub debug   { _report('debug',   scalar caller, 'debug',   @_); return; }

=head2 emit

  emit($message);                           # info level
  emit($message, { level => 'warning' });   # any level; abbreviations work
  emit($message, { as => 'w' });            # short form of level
  emit($part1, $part2, \%options);          # parts joined by spaces
  emit(\@parts, \%options);                 # parts from an array ref
  emit($message, { to => 'syslog' });       # outputs for this call only
  emit($message, { Beep => 2 });            # ring the bell for 2 seconds
  my @kept = emit('errors');                # kept error entries
  my $last = emit('warnings');              # newest kept warning
  emit({ clear => 'error' });               # forget the errors
  my $old = emit({ threshold => 'warn' });  # as emit_threshold('warn')
  emit({ prepend => { error => 'E: ' } });  # as prepend(error => 'E: ')
  emit({ prepend => 'emoji' });             # as prepend('emoji')

Takes message parts and an optional trailing options hashref, reports the
joined message at the level named by C<level> or C<as> (default C<info>),
and returns nothing. A level can be abbreviated and is in any case, so C<e>,
C<warn> and C<DEBUG> all work; anything else croaks. The
message is output when its level is at or above the threshold, and kept
when C<keep> is set (see L</log_defaults>). With no message, or an empty
array ref, it warns and reports an empty message; an undefined part counts as
an empty one. Every per-call option is listed under L</OPTIONS>.

A single argument of exactly C<'errors'>, C<'warnings'>, C<'info'> or
C<'debug'> returns that level's kept entries instead of reporting: all of
them in list context, the newest in scalar context. Each entry reads
C<YYYY-MM-DDTHH:MM:SS message>, in local time. C<clear> empties one level's
kept entries before anything else and, with no message, does nothing more. For
C<error> it also resets L</last_error>. A name that is not a level croaks.

C<threshold> sets the threshold as L</emit_threshold> does and, with no
message, returns the one it replaced. C<prepend>, or C<prefix>, sets the text
that messages of each level start with, taking a hashref or a name as
L</prepend> does.

B<NB:> C<threshold> and C<prepend> are process-wide and stay set after the call,
even one that also has a message, so like L</log_defaults> they belong to the
application, not to library code.

A message reported while another is going to its outputs, by a hook or by a
warn, die or signal handler, is printed to STDERR and goes to no other output,
so a handler that logs can't recurse. It is not printed if its level is below the
threshold or C<silent>. An error reported in this way doesn't replace
L</last_error> once the first message is done.

=cut

sub emit {
  # Named retrieval: a single exact log name returns the kept entries and
  # reports nothing.
  if (@_ == 1 && defined $_[0] && !ref $_[0] && $NAMED{$_[0]}) {
    my $log = $LOG{ $NAMED{$_[0]} };
    return wantarray ? @{$log} : $log->[-1];
  }
  # 'threshold' and 'prepend' change settings, then, like 'clear', do nothing
  # more unless there is a message. All are checked before any is acted on.
  if (ref $_[-1] eq 'HASH' && grep { exists $_[-1]{$_} } qw(threshold prepend prefix)) {
    my %call = %{ pop() };
    _clear_level('emit', $call{'clear'}) if defined $call{'clear'};
    if (exists $call{'prefix'}) {    # another name for 'prepend', which wins
      my $p = delete $call{'prefix'};
      $call{'prepend'} = $p unless exists $call{'prepend'};
    }
    my $new  = exists $call{'prepend'}   ? _prepend_map('emit: prepend', delete $call{'prepend'}) : {};
    my @old  = exists $call{'threshold'} ? emit_threshold(delete $call{'threshold'}) : ();
    @pp{ keys %{$new} } = values %{$new};
    my $message = @_ && !(@_ == 1 && ref $_[0] eq 'ARRAY' && !@{ $_[0] });
    push @_, \%call;
    unless ($message) {
      _report(undef, scalar caller, 'emit', \%call) if defined $call{'clear'};
      return @old ? $old[0] : ();
    }
  }
  _report(undef, scalar caller, 'emit', @_);
  return;
}

=head2 emit_threshold

  emit_threshold('debug');               # show every level
  emit_threshold('warn');                # warnings and errors only
  my $old = emit_threshold('error');     # set it, keeping the old one
  emit_threshold($old);                  # put it back
  my $now = emit_threshold();            # read it without changing it

Sets the threshold, the lowest level that is output, as
C<log_defaults(level =E<gt> $level)> does, and returns the threshold it
replaced. With no argument it changes nothing and returns the current one.
The level is C<error>, C<warning>, C<info> or C<debug>, or an abbreviation as for
L</emit>; the default is C<info>. Anything else croaks.

B<NB:> Like L</log_defaults>, this changes a process-wide setting that belongs
to the application, not to library code.

=cut

sub emit_threshold {
  my $old = $LOGOPTIONS{'level'};
  if (@_) {
    my $raw = shift;
    $LOGOPTIONS{'level'} = _level_name($raw)
      // croak "emit_threshold: unknown level '" . ($raw // 'undef') . "'";
  }
  return $old;
}

=head2 prepend

  prepend(error => 'E: ', warning => 'W: '); # by level; others unchanged
  prepend(error => undef);                   # nothing before errors
  prepend(\%text_by_level);                  # hashref form
  prepend('label');                          # 'error: ', 'info: ' and so on
  prepend('emoji');                          # a face for each level
  prepend('html');                           # the same, as HTML entities
  prepend('off');                            # nothing; also silent, none
  my %was = prepend();                       # read the settings
  prepend(%was);                             # put them back

Sets the text that messages of each level start with, on the outputs that
L</OUTPUTS> lists, and returns the text for every level in list context. The
text is used exactly as given, with no space or colon added. C<'label'> (or
C<'labels'>) uses each level's name, a colon and a space. C<'emoji'> uses
U+1F600 (grinning) for info, U+1F622 (crying) for errors, U+1F61F (worried)
for warnings and U+1F60C (relieved) for debug, and C<'html'> the same faces
as entities, such as C<&#x1F600;>. By default nothing is prepended.

Levels are named as for L</emit>. An unknown level or name, text that is a
reference, or an odd-sized list croaks, and nothing is changed. Not exported
by default.

B<NB:> C<'html'> does not escape the message: do that before reporting it if it
can hold text from outside. Like L</log_defaults>, this changes a process-wide
setting that belongs to the application, not to library code.

=cut

sub prepend {
  croak 'prepend: needs level => text pairs, a hash reference or a name'
    if (@_ > 1 && @_ % 2);
  if (@_) {
    my $new = _prepend_map('prepend', @_ == 1 ? $_[0] : { @_ });
    @pp{ keys %{$new} } = values %{$new};
  }
  return wantarray ? %pp : ();
}

=head2 log_defaults

  log_defaults(level => 'warning');            # threshold: warnings, errors
  log_defaults(to => 'syslog');                # one output for every level
  log_defaults(error => 'croak');              # one level's outputs
  log_defaults(warning => ['carp', 'syslog']); # several outputs, in order
  log_defaults(info => sub { my ($level, $msg, $opts) = @_; ... });
  log_defaults(keep => 50);                    # keep 50 entries per level
  log_defaults(ident => 'myapp', facility => 'local3');   # syslog settings
  log_defaults({ level => 'debug' });          # hashref form
  my %current = log_defaults();                # read the settings

Merges settings into the process-wide settings and returns them all in list
context. C<level> sets the threshold; C<to> sets the outputs of every level;
C<error>, C<warning> (or C<warn>), C<info> and C<debug> set one level's
outputs: a name from L</OUTPUTS>, a code ref, or an array ref of them.
C<keep> is how many entries each level keeps, the oldest dropped first.
C<ident>, C<facility>, C<title>, C<source> and C<Beep> set those L</OPTIONS> for
every message. These names can be in any case. Any other key is stored as it is
and passed to hooks, so a misspelt one has no effect. The defaults are C<level>
C<info>, C<keep> 0, C<carp> for errors and warnings, C<stdout> for info and
C<stderr> for debug.

An unknown level or output, a reference that is not a code ref, a C<keep> that
is not a whole number, a C<Beep> that is not a number, or an odd-sized list
croaks, and nothing is changed. C<verbose> is accepted for compatibility and
sets the threshold: 0 is C<error>, 1 is C<info> and 2 is C<debug>; anything else
croaks.

B<NB:> The settings are shared by every module in the process. Library code must
not change them; they belong to the application.

=cut

sub log_defaults {
  croak 'log_defaults: needs name => value pairs or a hash reference'
    if (@_ % 2 && ref $_[0] ne 'HASH');
  my %in = (ref $_[0] eq 'HASH') ? %{ $_[0] } : @_;
  my %u;    # with the known names in lower case; one given so already wins
  for my $key (sort keys %in) {
    my $name = $SETTING{ lc $key } ? lc $key : $key;
    $u{$name} = $in{$key} unless ($name ne $key && exists $in{$name});
  }

  if (exists $u{'warn'}) {
    my $w = delete $u{'warn'};
    $u{'warning'} = $w unless exists $u{'warning'};
  }
  if (exists $u{'verbose'}) {
    my $v = delete $u{'verbose'};
    $u{'level'} = _verbose_level($v, 'log_defaults') unless exists $u{'level'};
  }
  # Check everything before changing anything.
  my %set;
  if (exists $u{'to'}) {
    my $to = _actions('log_defaults: to', delete $u{'to'});
    $set{$_} = $to for @LEVELS;
  }
  for my $lv (@LEVELS) {
    $set{$lv} = _actions("log_defaults: $lv", delete $u{$lv}) if exists $u{$lv};
  }
  if (exists $u{'level'}) {
    my $raw = delete $u{'level'};
    $set{'level'} = _level_name($raw)
      // croak "log_defaults: unknown level '" . ($raw // 'undef') . "'";
  }
  if (exists $u{'keep'}) {
    my $k = delete $u{'keep'};
    croak "log_defaults: keep must be a whole number, not '"
      . ($k // 'undef') . "'" unless (defined $k && $k =~ /\A\d+\z/);
    $set{'keep'} = $k + 0;
  }
  _beep_secs('log_defaults', $u{'beep'});
  @LOGOPTIONS{ keys %u }   = values %u;
  @LOGOPTIONS{ keys %set } = values %set;
  if (exists $set{'keep'}) {
    for my $log (values %LOG) {
      splice(@{$log}, 0, @{$log} - $set{'keep'}) if (@{$log} > $set{'keep'});
    }
  }
  return wantarray ? _settings() : ();
}

=head2 last_error

  my $why = last_error();                         # newest error, or undef
  write_file($f, @lines) or die last_error(), "\n";

Returns the message of the newest error-level report, without a timestamp,
whatever C<keep> is set to; C<undef> before the first error. The message is as
reported, control characters included. Not exported by default.

B<NB:> The error stays until the next one. In a process that serves many
requests, call C<< emit({ clear => 'error' }) >> at the start of each, so that
one can't see an error from the one before.

=cut

sub last_error { return $STATE{'last'}; }

=head1 OUTPUTS

  carp     # warn "message at FILE line N." from the caller's view
  stderr   # "message" to STDERR; older name warn
  stdout   # "message" to STDOUT, as say does; older names say, print, debug
  syslog   # syslog on Unix, the Event Log on Windows
  croak    # croak "message" (fatal)
  die      # die "message" without file and line (fatal)
  http     # a Content-type header and minimal HTML page to STDOUT
  silent   # no output
  \&hook   # called as $hook->($level, $message, \%opts)

A level's setting is one of these or an array ref of them, run in order; a
fatal output ends the list, and so does a hook that dies, which reaches the
caller. C<carp>, C<stderr>, C<stdout>, C<croak> and
C<die> send the message in Unicode Normalization Form C, as
C<encode('nf', ...)> from L<Vertigan::String> gives it, or as it is if that
can't be loaded, after whatever L</prepend> has set for its level. They and
C<syslog> send it as one line: a line ending at the end is removed, and
control characters, except tabs, are shown as C<\n>, C<\e>, C<\x07> and so on, so
text from outside can't add a line to a log. C<http> and hooks get the message as
reported. Only the text outputs put anything before it.

C<carp> and C<croak> report where a library function was
called from, not a line inside the library, and never add a backtrace. C<syslog>
records the level as the priority. It uses C<ident>
(default: the basename of C<$0>) and C<facility> (default C<user>; also
C<mail>, C<daemon>, C<auth>, C<syslog>, C<lpr>, C<news>, C<uucp>, C<cron>,
C<authpriv>, C<ftp> and C<local0>-C<local7>, anything else being logged as
C<user>), at priority C<err>, C<warning>, C<info> or C<debug>. C<http> heads
the page with C<title> (default C<Error>) and HTML-escapes title and
message. A hook's options hashref holds every setting and option, with
C<level> set to the message's level and C<source> to the reporting package,
so one hook can route by module.

B<NB:> On Unix, C<syslog> shares the process's single L<Sys::Syslog> session with
the script, reopening it only when the ident or facility changes; a script
that calls C<openlog> itself also sets them for this module's later
messages, and a different ident or facility here replaces the script's. If a
message can't be sent to syslog or the Event Log, it is printed to STDERR with
the reason, and the program carries on.

=head1 OPTIONS

  level     => 'warning'     # message level (emit only); abbreviations work
  as        => 'w'           # short form of level
  to        => 'stderr'      # outputs for this call: name, code ref or list
  error     => 'croak'       # outputs for this call, for that level only
  clear     => 'error'       # forget one level's entries first
  threshold => 'debug'       # emit only: set the threshold, from now on
  prepend   => 'labels'      # emit only: set what messages start with
  ident     => 'myapp'       # syslog identity
  facility  => 'local3'      # syslog facility
  title     => 'Upload'      # http page heading
  Beep      => 2             # ring the bell for 2 seconds
  source    => 'My::Module'  # reporting package passed to hooks

Per-call options are merged over the settings from L</log_defaults> for one
call. C<Beep> (any case) rings after the outputs, or before a fatal one, and
blocks until done. Zero means no bell; any other value is made positive and
truncated to whole seconds, with a minimum of one, and anything but a number
croaks. On Unix one C<\a> a
second goes to F</dev/tty>, or to STDOUT without one; on Windows a 1000 Hz
tone plays.

=head1 FOR MODULE AUTHORS

=head2 fatal_import

  package Vertigan::File;
  use Vertigan::Logging ();
  our @EXPORT = qw(read_file write_file);
  *import = Vertigan::Logging::fatal_import(qw(read_file write_file));

  # in a caller:
  use Vertigan::File qw(:fatal);              # the defaults, made fatal
  use Vertigan::File qw(write_file :fatal);   # just write_file
  write_file($conf, @lines);                  # croaks with the reason

Takes the names of the functions a C<:fatal> import covers and returns an
C<import> sub for the module. The sub exports through L<Exporter> as usual,
reading the module's C<@EXPORT>, C<@EXPORT_OK> and C<%EXPORT_TAGS>. With
C<:fatal>, each covered function the caller imports is replaced in the
caller's package by a wrapper: a call that reports an error croaks at the
caller's line with L</last_error>, as one line (see L</OUTPUTS>), and that error
is not also sent to the outputs. The wrapper has the function's prototype.

B<NB:> Cover only functions that report an error whenever they fail; a predicate
whose false result is an answer does not belong on the list. Any error reported
during the call counts, one from a callback that the caller passed in included,
and only the last is seen. Calls by full name, such as
C<Vertigan::File::write_file(...)>, are not covered. The package that calls
C<fatal_import> is noted in C<%Vertigan::Logging::FATAL_IMPORT>, so
L<Vertigan>'s C<:Fatals> knows which modules take C<:fatal>.

=cut

our %FATAL_IMPORT;   # the packages whose import fatal_import made: they take :fatal

sub fatal_import {
  my @covered = @_;
  $FATAL_IMPORT{ scalar caller } = 1;
  require Exporter;
  return sub {
    my ($class, @args) = @_;
    my $fatal = grep { defined && $_ eq ':fatal' } @args;
    @args = grep { !(defined && $_ eq ':fatal') } @args;
    my $callpkg = caller;
    Exporter::export($class, $callpkg, @args);
    return unless $fatal;
    no strict 'refs';
    no warnings 'redefine';
    for my $name (@covered) {
      croak "fatal_import: $class has no function $name"
        unless defined &{"${class}::$name"};
      my $orig = \&{"${class}::$name"};
      next unless (defined &{"${callpkg}::$name"}
                   && \&{"${callpkg}::$name"} == $orig);
      *{"${callpkg}::$name"} = _fatal_wrapper($orig);
    }
  };
}

# A wrapper that runs $orig with error output suppressed, then dies with the
# newest error, at the caller's line, if the call reported one. It is compiled in
# a package of its own: in this one, Carp would skip the caller's line as well, and
# so give the wrong one for a croak or a warning in $orig. It has $orig's
# prototype, so that calls are parsed in the same way.
sub _fatal_wrapper {
  my ($orig) = @_;
  my $wrapper = do { package Vertigan::Logging::Fatal; sub {
    my (undef, $file, $line) = caller;
    my $seq = $STATE{'seq'};
    my $wa  = wantarray;
    my (@r, $r);
    {
      local $STATE{'quiet'} = $STATE{'quiet'} + 1;
      if    ($wa)         { @r = &{$orig}; }
      elsif (defined $wa) { $r = &{$orig}; }
      else                { &{$orig}; }
    }
    die Vertigan::Logging::_clean($STATE{'last'} // '') . " at $file line $line.\n"
      if ($STATE{'seq'} != $seq);
    return $wa ? @r : $r;
  } };
  # Called with &, as set_prototype has a prototype of its own
  &Scalar::Util::set_prototype($wrapper, prototype $orig) if defined prototype $orig;
  return $wrapper;
}

# -----------------------------------------------------------------------
# Private helpers
# -----------------------------------------------------------------------

# The level that a name or an abbreviation of one stands for, in any case;
# undef if none.
sub _level_name {
  my ($raw) = @_;
  return undef unless (defined $raw && length $raw);
  my ($level) = grep { index($_, lc $raw) == 0 } @LEVELS;
  return $level;
}

# The level whose kept entries 'clear' names; croaks if there is none.
sub _clear_level {
  my ($who, $which) = @_;
  return _level_name($which) // croak "$who: cannot clear unknown log '$which'";
}

# How many seconds a 'beep' setting rings for; 0 is not at all.
sub _beep_secs {
  my ($who, $value) = @_;
  return 0 unless (defined $value && length $value);
  croak "$who: Beep must be a number of seconds, not '$value'"
    unless (Scalar::Util::looks_like_number($value) && abs($value) < 9**9**9);
  return $value == 0 ? 0 : abs(int $value) || 1;
}

# All the settings, with copies of the lists of outputs, so that changing what
# a caller or a hook is given doesn't change the settings.
sub _settings {
  my %copy = %LOGOPTIONS;
  for (@copy{@LEVELS}) { $_ = [ @{$_} ] if (ref $_ eq 'ARRAY'); }
  return %copy;
}

# The threshold for log_defaults()'s older 'verbose' number.
sub _verbose_level {
  my ($v, $who) = @_;
  croak "$who: verbose must be 0, 1 or 2, not '" . ($v // 'undef') . "'"
    unless (defined $v && $v =~ /\A[012]\z/);
  return $v == 0 ? 'error' : $v == 1 ? 'info' : 'debug';
}

# Checks an output setting (a name, code ref, or array ref of them) and
# returns it, copying an array ref so later changes by the caller don't
# leak in. Croaks on anything invalid.
sub _actions {
  my ($who, $value) = @_;
  my @list = (ref $value eq 'ARRAY') ? @{$value} : ($value);
  for (@list) {
    croak "$who: an output can't be undef" unless defined;
    next if (ref $_ eq 'CODE');
    croak "$who: an action must be a name or a code ref, not "
      . (ref $_) . " reference" if ref;
    my $name = lc $_;
    $name = $OUTPUT_ALIAS{$name} // $name;
    croak "$who: unknown output '$_'" unless $OUTPUT{$name};
  }
  return (ref $value eq 'ARRAY') ? [@list] : $value;
}

# The settings that a prepend value stands for, by level: a hashref's own,
# the labels, the emoji (as characters or HTML entities), or undef for every
# level. Croaks on anything else.
sub _prepend_map {
  my ($who, $value) = @_;
  if (ref $value eq 'HASH') {
    my %new;
    for my $key (keys %{$value}) {
      my $lv = _level_name($key) // croak "$who: unknown level '$key'";
      croak "$who: the text for $lv must be a string" if ref $value->{$key};
      $new{$lv} = $value->{$key};
    }
    return \%new;
  }
  my $name = lc($value // '');
  return { %EMOJI } if ($name eq 'emoji');
  return { map { $_ => sprintf('&#x%X;', ord $EMOJI{$_}) } @LEVELS } if ($name eq 'html');
  return { map { $_ => "$_: " } @LEVELS } if ($name =~ /\Alabels?\z/);
  return { map { $_ => undef } @LEVELS } if ($name =~ /\A(?:off|silent|none)\z/);
  croak "$who: unknown name '" . ($value // 'undef')
    . "'; use label, emoji, html, off, silent or none, or give text by level";
}

# A message as one line that can't pass for another: without the line ending it
# may have, and with control characters, except tabs, shown as \n, \e, \x07 and
# so on. In a string of bytes 0x80 to 0x9F are mostly parts of UTF-8 characters,
# so there only the UTF-8 for a control character (0xC2 and one of them) counts.
sub _clean {
  my ($text) = @_;
  $text =~ s/[\r\n]+\z//;
  my $bad = utf8::is_utf8($text) ? qr/[\x00-\x08\x0A-\x1F\x7F-\x9F]/
                                 : qr/[\x00-\x08\x0A-\x1F\x7F]|\xC2[\x80-\x9F]/;
  $text =~ s/($bad)/$CONTROL{$1} \/\/ sprintf('\\x%02X', ord substr($1, -1))/ge;
  return $text;
}

# True if $fh has a UTF-8 layer, and so takes characters.
sub _takes_text {
  my ($fh) = @_;
  return scalar grep { $_ eq 'utf8' } PerlIO::get_layers($fh, output => 1);
}

# A message as a text output sends it: cleaned, and in Normalization Form C,
# after what its level has in %pp. Text with no character above U+02FF is in that
# form already. For other text Vertigan::String's encode('nf') is used, loaded at
# run time because String uses this module; if it can't be loaded (no file
# handles left, or after a chroot) the text goes as it is. $fh is where it will
# go. If that has no UTF-8 layer, what is text goes as its UTF-8, so an emoji and
# a message that is already UTF-8 bytes can share a line. With nothing to
# prepend, only text that would make Perl warn of a wide character is encoded,
# and only if $print says that it is going straight to $fh.
sub _text {
  my ($fh, $level, $msg, $print) = @_;
  my $text = _clean($msg);
  if ($text =~ /[^\x00-\x{2FF}]/) {
    local ($@, $!, $SIG{__DIE__});
    my $nf = eval { require Vertigan::String; Vertigan::String::encode('nf', $text) };
    $text = $nf if defined $nf;
  }
  my $pre = $pp{$level};
  if (defined $pre) {
    if (tied(*{$fh}) || !_takes_text($fh)) {
      utf8::encode($pre)  if utf8::is_utf8($pre);
      utf8::encode($text) if utf8::is_utf8($msg);
    }
    return $pre . $text;
  }
  # Judged by the message, as Form C can turn one with a character above 0xFF
  # (e and U+0301) into one without (U+00E9), which is still text
  utf8::encode($text) if ($print && _needs_bytes($fh, $msg));
  return $text;
}

# True if $fh doesn't take text and the string can only be text, as it has a
# character above 0xFF. Perl would print its UTF-8, but with a warning.
sub _needs_bytes {
  my ($fh, $string) = @_;
  return $string =~ /[^\x00-\xFF]/ && !tied(*{$fh}) && !_takes_text($fh);
}

# Prints a string to a handle, whatever $\ and $, are.
sub _put {
  my ($fh, $string) = @_;
  local ($\, $,);
  print {$fh} $string;
  return;
}

# " at FILE line N." and a newline, for where Carp says the caller is. Carp adds
# a backtrace, with the arguments of every call in it, when all the callers are
# in one package; only its first line is used, as those may hold secrets.
sub _where {
  local $Carp::Verbose = 0;    # or that line is one in the library
  my $at = Carp::shortmess('');
  $at =~ s/\n.*//s;
  return "$at\n";
}

# The common path for every report. $fixed is a level function's level, or
# undef for emit; $source is the calling package; $fname names the public
# function in messages.
sub _report {
  my ($fixed, $source, $fname) = splice @_, 0, 3;
  my $call  = (ref $_[-1] eq 'HASH') ? pop : {};
  my @parts = (@_ == 1 && ref $_[0] eq 'ARRAY') ? @{ $_[0] } : @_;

  # 'clear' empties one level's kept entries. It is read from the call
  # only, so a value stored through log_defaults() has no effect.
  if (defined $call->{'clear'}) {
    my $lv = _clear_level($fname, $call->{'clear'});
    @{ $LOG{$lv} } = ();
    $STATE{'last'} = undef if ($lv eq 'error');
    return unless @parts;
  }

  my $level = $fixed // do {
    my $raw = $call->{'level'} // $call->{'as'};
    defined $raw
      ? (_level_name($raw) // croak "$fname: unknown level '$raw'")
      : 'info';
  };
  my $threshold = $LOGOPTIONS{'level'};

  # Outputs for this call: a per-call 'to' or level key wins over the
  # settings, and is checked like a setting.
  my $setting;
  if    (exists $call->{'to'})   { $setting = _actions("$fname: to", $call->{'to'}); }
  elsif (exists $call->{$level}) { $setting = _actions("$fname: $level", $call->{$level}); }
  elsif ($level eq 'warning' && exists $call->{'warn'}) {
    $setting = _actions("$fname: warn", $call->{'warn'});
  }
  else { $setting = $LOGOPTIONS{$level}; }

  # 'beep' is taken in any case, from the call or else from the settings.
  my ($key) = grep { lc($_) eq 'beep' } keys %{$call};
  my $beep_secs = _beep_secs($fname, defined $key ? $call->{$key} : $LOGOPTIONS{'beep'});

  warn "$fname called with no message", _where() unless @parts;
  my $msg = do { no warnings 'uninitialized'; join ' ', @parts };    # undef is ''

  # Keep the entry, then note an error for last_error and :fatal.
  if (my $keep = $LOGOPTIONS{'keep'}) {
    my @t  = localtime;
    my $ts = sprintf '%04d-%02d-%02dT%02d:%02d:%02d',
                     $t[5] + 1900, $t[4] + 1, @t[3, 2, 1, 0];
    my $log = $LOG{$level};
    push @{$log}, "$ts $msg";
    splice(@{$log}, 0, @{$log} - $keep) if (@{$log} > $keep);
  }
  if ($level eq 'error') {
    $STATE{'last'} = $msg;
    $STATE{'seq'}++;
    return if $STATE{'quiet'};    # inside a :fatal wrapper, which will croak
  }
  return if ($RANK{$level} < $RANK{$threshold});
  my @outputs = (ref $setting eq 'ARRAY') ? @{$setting} : ($setting);

  # Re-entry: a hook, or a warn, die or signal handler, has reported something
  # while a message is going to its outputs. Sending it to the same outputs could
  # recurse until the stack runs out, so it goes straight to STDERR. One that
  # printing it there leads to in turn (a tied STDERR that logs) is dropped.
  if ($STATE{'active'}) {
    return if ($STATE{'nested'} || !grep { ref || lc ne 'silent' } @outputs);
    local $STATE{'nested'} = 1;
    _put(\*STDERR, _text(\*STDERR, $level, $msg, 1) . "\n");
    return;
  }
  # local puts all of this back however the call ends, so an error that a hook
  # reports is not taken for the one that it was told of.
  local @STATE{qw(active quiet last seq)} = (1, 0, @STATE{qw(last seq)});

  my %opts = (_settings(), %{$call});
  $opts{'level'}  = $level;
  $opts{'source'} = $call->{'source'} // $source;

  # Ring the bell when the 'beep' option (any case) is set: one bell a
  # second on Unix (to /dev/tty, else STDOUT), a 1000 Hz tone on Windows.
  # At most once a call: before a fatal output, else after the outputs.
  my $beeped;
  my $beep = sub {
    return if ($beeped++ || !$beep_secs);
    if ($^O eq 'MSWin32') {
      require Win32::Sound;
      Win32::Sound::Beep(1000, $beep_secs * 1000);   # freq Hz, duration ms
    } else {
      require IO::Handle;
      my $beep_fh;
      my $dest = open($beep_fh, '>', '/dev/tty') ? $beep_fh : \*STDOUT;
      for my $n (1 .. $beep_secs) {
        _put($dest, "\a");
        $dest->flush;
        sleep 1 if ($n < $beep_secs);
      }
      close $beep_fh if $beep_fh;
    }
  };

  for my $out (@outputs) {
    if (ref $out eq 'CODE') { $out->($level, $msg, \%opts); next; }
    my $name = lc $out;
    $name = $OUTPUT_ALIAS{$name} // $name;
    if ($name eq 'carp') {
      # A handler for warnings is given text as text
      warn _text(\*STDERR, $level, $msg, !$SIG{__WARN__}), _where();
    }
    elsif ($name eq 'stderr') { _put(\*STDERR, _text(\*STDERR, $level, $msg, 1) . "\n"); }
    elsif ($name eq 'stdout') { _put(\*STDOUT, _text(\*STDOUT, $level, $msg, 1) . "\n"); }
    elsif ($name eq 'croak')  { $beep->(); die _text(\*STDERR, $level, $msg), _where(); }
    elsif ($name eq 'die')    { $beep->(); die _text(\*STDERR, $level, $msg), "\n"; }
    elsif ($name eq 'syslog') {
      my $id  = $opts{'ident'}    // do { (my $n = $0) =~ s{.*[/\\]}{}; $n };
      my $fac = $opts{'facility'} // 'user';
      my @to  = (_clean($msg), $SYSLOG_PRI{$level}, $id, $fac);
      my $why;
      {
        local ($@, $SIG{__DIE__});
        eval { $^O eq 'MSWin32' ? _log_windows(@to) : _log_unix(@to); 1 }
          or $why = $@;
      }
      # The message must not be lost, nor the caller die, if it can't be sent
      if (defined $why) {
        %SYSLOG_SESSION = ();    # open it again next time
        $why =~ s/\n.*//s;
        _put(\*STDERR, _text(\*STDERR, $level, $msg, 1) . " (syslog output failed: $why)\n");
      }
    }
    elsif ($name eq 'http') {
      my $title = $opts{'title'} // 'Error';
      my $body  = $msg;
      for ($title, $body) { s/([&<>"'])/$HTML_ESCAPE{$1}/g; }
      my $page = "Content-type: text/html\n\n<h1>$title</h1><strong>$body</strong>\n";
      utf8::encode($page) if _needs_bytes(\*STDOUT, $page);
      _put(\*STDOUT, $page);
    }
    # silent: no output
  }
  $beep->();
  return;
}

sub _log_unix {
    my ($message, $priority, $ident, $facility) = @_;
    require Sys::Syslog;

    # Unknown priorities and facilities fall back to 'info' / 'user'
    # (see %SYSLOG_PRIORITIES and %SYSLOG_FACILITIES above).
    my $pri = lc($priority // 'info');
    $pri = 'info' unless $SYSLOG_PRIORITIES{$pri};

    my $fac = lc($facility // 'user');
    $fac = 'user' unless $SYSLOG_FACILITIES{$fac};

    # Sys::Syslog keeps one session per process, shared with the script.
    # Reopen it only when the ident or facility changes, and never close it:
    # each record is sent immediately and the connection closes when the
    # process exits. (The facility cannot be sent per message instead, as
    # "level|facility": Sys::Syslog 0.29, shipped with Perl 5.16, computes
    # the wrong priority for that form.)
    $ident //= '';
    my $session = "$ident\0$fac";
    if (!defined $SYSLOG_SESSION{'current'} || $SYSLOG_SESSION{'current'} ne $session) {
        Sys::Syslog::openlog($ident, 'pid,ndelay', $fac);
        $SYSLOG_SESSION{'current'} = $session;
    }
    # A character above 0xFF can't be written to a socket, so such text is sent as
    # its UTF-8.
    utf8::encode($message) if ($message =~ /[^\x00-\xFF]/);
    Sys::Syslog::syslog($pri, '%s', $message);
}

sub _log_windows {
    my ($message, $priority, $ident) = @_;
    require Win32::EventLog;
    my %type_map = (
        emerg   => Win32::EventLog::EVENTLOG_ERROR_TYPE(),
        alert   => Win32::EventLog::EVENTLOG_ERROR_TYPE(),
        crit    => Win32::EventLog::EVENTLOG_ERROR_TYPE(),
        err     => Win32::EventLog::EVENTLOG_ERROR_TYPE(),
        warning => Win32::EventLog::EVENTLOG_WARNING_TYPE(),
        notice  => Win32::EventLog::EVENTLOG_INFORMATION_TYPE(),
        info    => Win32::EventLog::EVENTLOG_INFORMATION_TYPE(),
        debug   => Win32::EventLog::EVENTLOG_INFORMATION_TYPE(),
    );
    my $type = $type_map{ lc $priority } // Win32::EventLog::EVENTLOG_INFORMATION_TYPE();
    # Whatever dies here, _report catches, and prints with the message.
    my $log = Win32::EventLog->new($ident, $ENV{COMPUTERNAME});
    die "cannot open Event Log: $^E\n" unless ($log);
    $log->Report({
        EventType => $type,
        Category  => 0,
        EventID   => 0,
        Data      => '',
        Strings   => $message,
    }) or die "cannot write to Event Log: $^E\n";
    $log->Close();
}

=head1 AUTHOR

Steven Vertigan, E<lt>steve@vertigan.auE<gt>

=head1 ACKNOWLEDGEMENTS

=over 4

=item *

Although originally coded by hand most parts of this module have been reviewed
for security and improved by Claude Opus & Sonnet 4.8 to 5.6.

=back

=head1 LICENSE

This library is free software. You may distribute it under the same terms
as Perl itself.

=cut

1;		# Return valid for require and use statements
# vim: ts=2 sts=2 sw=2 noet:
