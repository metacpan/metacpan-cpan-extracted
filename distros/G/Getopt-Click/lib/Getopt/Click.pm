package Getopt::Click;

use 5.010;

use strict;
use warnings;

use Carp;
use File::Basename;
use Getopt::Long ();

use base qw (Exporter);

our $VERSION = '0.01';
our @EXPORT = qw (click clickHook run);

my %METHOD;    # $METHOD{$package}{$method} = {...}
my %HOOK;      # $HOOK{$package}{before|after} = [sub {...}, ...]
my %FILE2CODE;

my %CHECK =
(
  i => [qr/^[-+]?\d+$/, 'integer number'],
  f => [qr/^[-+]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][-+]?\d+)?$/, 'real number'],
);

sub slurpl
{
  my $file = shift;

  unless ($FILE2CODE{$file})
    {
      open (my $fh, '<', $file)
        or croak ("Cannot read source code of commands from `$file': $!");
      $FILE2CODE{$file} = [<$fh>];
      close ($fh);
    }

  return @{ $FILE2CODE{$file} };
}

sub findRoutine
{
  my ($file, $line) = @_;

# Find the first routine declared after line $line, and the names of its scalar arguments

  my @code = &slurpl ($file);

  my ($name, $pod);

  while ($line <= $#code)
    {
      my $text = $code[$line];

      if ($pod)
        {
          $pod = 0 if ($text =~ m/^=cut\b/);
        }
      elsif ($text =~ m/^=[a-zA-Z]/)
        {
          $pod = 1;
        }
      elsif ($text =~ m/^\s*sub\s+(\w+)/)
        {
          $name = $1;
          last;
        }

      $line++;
    }

  return unless (defined ($name));

  my $text = join ('', @code[$line .. $#code]);

  my @arg;

  $text =~ m/\G\s*sub\s+\w+\s*/gc;

  my $addList = sub
  {
    for my $arg (split (m/\s*,\s*/, shift))
      {
        if ($arg =~ m/^\s*\$(\w+)/)
          {
            push @arg, $1;
          }
        elsif ($arg =~ m/^\s*undef\b/)
          {
            push @arg, undef;
          }
        else                                                     # Array or hash
          {
            last;
          }
      }
  };

  if ($text =~ m/\G\(([^)]*)\)\s*/gc)                            # Prototype or signature
    {
      my $list = $1;
      if ($list =~ m/[\$\@%]\w/)
        {
          $addList->($list);
          return ($name, @arg);
        }
    }

  return ($name) unless ($text =~ m/\G\{/gc);

  while (1)
    {
      next if ($text =~ m/\G\s+/gc);
      next if ($text =~ m/\G#[^\n]*/gc);
      next if ($text =~ m/\G^=[a-zA-Z].*?^=cut\b[^\n]*/gcms);
      next if ($text =~ m/\G(?:use|no)\s[^;]*;/gc);

      if ($text =~ m/\Gmy\s*(?:\(\s*)?\$(\w+)\s*(?:\)\s*)?=\s*shift\b\s*(?:\(\s*(?:\@_)?\s*\)\s*)?(?:(?:\/\/|\|\|)[^;]*)?;/gc)
        {
          push @arg, $1;
          next;
        }

      if ($text =~ m/\Gmy\s*\(([^)]*)\)\s*=\s*\@_\s*;/gc)
        {
          $addList->($1);
        }

      last;
    }

  return ($name, @arg);
}

sub parseOption
{
  my $text = shift;

# Parse a single option : specification -- description -- default

  for ($text)
    {
      s/^\s+//;
      s/\s+$//;
      s/\s+--$//;
    }

  my ($spec, $desc, $default) = split (m/\s+--\s+/, $text, 3);

  $spec =~ m/^(\w[-\w]*(?:\|[\w?][-\w]*)*)(?:=([sif])(?:([\@%])(,)?)?|:([sif])|([+!]))?$/
    or croak ("Invalid option specification `$spec'");

  my ($names, $type, $dest, $compact, $otype, $mark) = ($1, $2, $3 // '', $4, $5, $6 // '');

  my ($name, @alias) = split (m/\|/, $names);

  my $flag = (! $type) && (! $otype) && ($mark ne '+');

  return
  {
    name    => $name,
    alias   => \@alias,
    names   => $names,
    type    => $type // $otype,
    desc    => $desc,
    default => $default,
    list    => $dest eq '@',
    hash    => $dest eq '%',
    compact => $compact,                     # List or hash in a single string, for Getopt::Long this is a string
    flag    => $flag,
    count   => $mark eq '+',
    spec    => $names . ($compact ? '=s' : $type ? "=$type$dest" : $otype ? ":$otype" : $flag ? '!' : '+'),
  };
}

sub splitOptions
{
  return grep { m/\S/ } map { split (m/\n/, $_) } @_;
}

sub click
{
  my @text = @_;

# Last argument may be an array reference : constructor, destructor & options for the constructor

  my @otext = (@text && (ref ($text[-1]) eq 'ARRAY')) ? @{ pop (@text) } : ();

  my %tor = (ctor => 'new');

  for (my $i = $#otext - 1; $i >= 0; $i--)
    {
      next unless (($otext[$i] eq 'ctor') || ($otext[$i] eq 'dtor'));
      my ($kind, $name) = splice (@otext, $i, 2);
      $tor{$kind} = $name;
    }

# Guess who called us and look for the next routine in the source code

  my ($package, $file, $line) = caller (0);

  my ($name, @arg) = &findRoutine ($file, $line);

  defined ($name)
    or croak ("No routine was found after call to click");

  my $code = do { no strict 'refs'; defined (&{"$package\::$name"}) ? \&{"$package\::$name"} : undef };

  $code or croak ("Routine `$name' is not defined in package `$package'");

  my @opt  = map { &parseOption ($_) } &splitOptions (@text);
  my @oopt = map { &parseOption ($_) } &splitOptions (@otext);

  my %opt = map { ($_->{name}, $_) } (&parseOption ('help'), @opt, @oopt);

  $METHOD{$package}{$name} =
  {
    package => $package,                     # Package the method/routine belongs to
    name    => $name,                        # Routine/method name
    code    => $code,                        # Routine/method to be called
    opt     => \%opt,                        # Options, by name
    oopt    => [map { $_->{name} } @oopt],   # Names of options for the constructor
    arg     => \@arg,                        # List of routine scalar arguments, to pass to method/routine
    ctor    => $tor{ctor},                   # Constructor name
    dtor    => $tor{dtor},                   # Destructor name
  };

  return;
}

sub clickHook
{
  my %hook = @_;

  my $package = caller (0);

  for my $kind (sort keys (%hook))
    {
      (($kind eq 'before') || ($kind eq 'after'))
        or croak ("Unknown hook `$kind'; expected `before' or `after'");
      (ref ($hook{$kind}) eq 'CODE')
        or croak ("Hook `$kind' is not a code reference");
      push @{ $HOOK{$package}{$kind} }, $hook{$kind};
    }

  return;
}

sub getMethod
{
  my ($package, $method) = @_;

  defined ($method)
    or die ("No command was given for package `$package'\n");

  exists ($METHOD{$package}{$method})
    or die ("Command `$method' was not found in package `$package'\n");

  return $METHOD{$package}{$method};
}

sub getMethodHelpAsString
{
  my ($class, $package, $method) = @_;

  my $m = &getMethod ($package, $method);

  my $help = "* $method\n";

  for my $name (sort keys (%{ $m->{opt} }))
    {
      next if ($name eq 'help');

      my $opt = $m->{opt}{$name};

      my $kind = $opt->{flag} ? '(FLAG)' : $opt->{list} ? '(LIST)' : $opt->{hash} ? '(HASH)' : '';

      $help .= sprintf
      (
        "  %-30s %6s : %-20s : %s\n",
        join (', ', map { length ($_) > 1 ? "--$_" : "-$_" } ($name, @{ $opt->{alias} })),
        $kind,
        $opt->{flag} ? '' : ($opt->{default} // 'NONE'),
        $opt->{desc} // '?',
      );
    }

  return "$help\n";
}

sub helpAsString
{
  my ($package, @method) = @_;

  @method = __PACKAGE__->getMethodList ($package) unless (@method);

  return join ('', &basename ($0), ":\n\n", map { __PACKAGE__->getMethodHelpAsString ($package, $_) } @method);
}

sub run
{
  my ($package, $method, @argv) = @_;

  if (defined ($method) && (($method eq '--help') || ($method eq '-h')))
    {
      print &helpAsString ($package);
      exit (0);
    }

  defined ($method)
    or die ("No command was given\n\n", &helpAsString ($package));

  my $m = &getMethod ($package, $method);

  my %opts = __PACKAGE__->commandLineToHash (method => $method, package => $package, argv => \@argv);

  if ($opts{help})
    {
      print &helpAsString ($package, $method);
      exit (0);
    }

  my ($obj, $seen_opts, @args);

  for my $i (0 .. $#{ $m->{arg} })
    {
      my $arg = $m->{arg}[$i];

      if (! defined ($arg))
        {
          push @args, undef;
        }
      elsif (($i == 0) && ($arg eq 'class'))                               # class is a reserved argument name = package name
        {
          push @args, $m->{package};
        }
      elsif (($i == 0) && (($arg eq 'self') || ($arg eq 'this')))          # self & this are reserved : the object used to invoke the method
        {
          my ($ctor, @oopt) = ($m->{ctor}, @{ $m->{oopt} });
          $obj = $m->{package}->$ctor (map { ($_, $opts{$_}) } @oopt);
          delete (@opts{@oopt});
          push @args, $obj;
        }
      elsif ($arg eq 'opts')                                               # opts is a reserved argument name = reference to hashed options
        {
          $seen_opts = 1;
          push @args, \%opts;
        }
      else
        {
          push @args, $opts{$arg};
        }
    }

  push @args, %opts unless ($seen_opts);

# Invoke the routine/method with appropriate arguments, in the context of our caller

  my @result = wantarray ? $m->{code}->(@args, @argv) : scalar ($m->{code}->(@args, @argv));

  if ($obj && (my $dtor = $m->{dtor}))
    {
      $obj->$dtor ();
    }

  return wantarray ? @result : $result[0];
}

sub getPackageList
{
  return sort keys (%METHOD);
}

sub getMethodList
{
  my ($class, $package) = @_;
  return sort keys (%{ $METHOD{$package} || {} });
}

sub getOptionList
{
  my ($class, %args) = @_;

  my ($package, $method) = @args{qw (package method)};

  return unless ($package);

  my @method = defined ($method) ? ($method) : $class->getMethodList ($package);

  return {map { ($_->{spec}, $_->{default}) } map { values (%{ &getMethod ($package, $_)->{opt} }) } @method};
}

sub checkValue
{
  my ($opt, $value) = @_;

  my $check = $CHECK{$opt->{type}} or return $value;

  my ($re, $what) = @$check;

  ($value =~ $re)
    or die ("Value \"$value\" invalid for option $opt->{name} ($what expected)\n");

  return $value;
}

sub optionValue
{
  my ($opt, $value) = @_;

# Transform the value seen by Getopt::Long; compact lists and hashes, and defaults, are strings to be split

  return $value if (ref ($value) || (! ($opt->{list} || $opt->{hash})));

  my @value = split (m/,/, $value // $opt->{default} // '');

  return [map { &checkValue ($opt, $_) } @value] if ($opt->{list});

  my %value;

  for (@value)
    {
      my ($k, $v) = split (m/=/, $_, 2);
      $value{$k} = &checkValue ($opt, $v // 1);
    }

  return \%value;
}

sub commandLineToHash
{
  my ($class, %args) = @_;

# Transform command lines arguments to hashed options

  my ($method, $package, $argv) = @args{qw (method package argv)};

  my $m = &getMethod ($package, $method);

  my $hook = $HOOK{$package} || {};

# Hooks do not see what comes after --

  my @head = @$argv;
  my ($end) = grep { $head[$_] eq '--' } (0 .. $#head);
  my @tail = defined ($end) ? splice (@head, $end) : ();

  my %hopts;

  $_->(\%hopts, \@head, $method) for (@{ $hook->{before} || [] });

# Parse; values are created for each call, so that defaults are never modified

  my %value;
  my @spec;

  for my $name (sort keys (%{ $m->{opt} }))
    {
      my $opt = $m->{opt}{$name};

# Getopt::Long creates lists and hashes, unless they are compact; their default is set afterwards, because
# Getopt::Long would add values to it

      $value{$name} = (($opt->{list} || $opt->{hash}) && (! $opt->{compact})) ? undef : $opt->{default};

      push @spec, $opt->{spec}, \$value{$name};
    }

  local @ARGV = (@head, @tail);

  my @error;

  my $ok = do
  {
    local $SIG{__WARN__} = sub { push @error, @_ };
    'Getopt::Long::Parser'->new ()->getoptions (@spec);
  };

  $ok or die (@error, "Try `", &basename ($0), " $method --help'\n");

  my %opts = ((map { ($_, &optionValue ($m->{opt}{$_}, $value{$_})) } keys (%value)), %hopts);

  @$argv = @ARGV;

  $_->(\%opts, $argv, $method) for (@{ $hook->{after} || [] });

  return %opts;
}

sub hashToCommandLine
{
  my ($class, %args) = @_;

# Transform hashed options to command line arguments

  my ($method, $package, $opts) = @args{qw (method package opts)};

  my $m = &getMethod ($package, $method);

  my @argv;

  for my $name (sort keys (%{ $m->{opt} }))
    {
      my $opt = $m->{opt}{$name};

      defined (my $value = $opts->{$name}) or next;

      if ($opt->{flag})
        {
          push @argv, $value ? "--$name" : "--no$name";
        }
      elsif ($opt->{count})
        {
          push @argv, ("--$name") x $value;
        }
      elsif (ref ($value) eq 'ARRAY')
        {
          push @argv, map { ("--$name", $_) } $opt->{compact} ? join (',', @$value) : @$value;
        }
      elsif (ref ($value) eq 'HASH')
        {
          my @value = map { "$_=$value->{$_}" } sort keys (%$value);
          push @argv, map { ("--$name", $_) } $opt->{compact} ? join (',', @value) : @value;
        }
      elsif (ref ($value))
        {
          croak ("Unexpected reference for option `$name'");
        }
      else
        {
          push @argv, "--$name", $value;
        }
    }

  return @argv;
}

1;

__END__

=head1 NAME

Getopt::Click - Attach command line options to Perl routines

=head1 SYNOPSIS

Implement a C<clickable> package:

  package clickable;

  use Getopt::Click;

  &click (<< "EOF");
    verbose|v                 -- This is a boolean option
    count=i                   -- This is an integer option      -- 1
    name=s                    -- This is a string option        -- default
    list=s@                   -- This is a list option          -- value1,value2
    hash=s%                   -- This is a hash option          -- key1=value1,key2=value2
    clist=s@,                 -- This is a compact list option  -- value1,value2
    chash=s%,                 -- This is a compact hash option  -- key1=value1,key2=value2
  EOF
  sub method1
  {
    my ($opts, @args) = @_;

    # $opts = {...} contains parsed options
    # @args contains the remaining arguments
  }

  1;

then a F<clickme.pl> script:

  #!/usr/bin/env perl

  use clickable;

  'clickable'->run (@ARGV);

and run the script:

  $ ./clickme.pl method1 --verbose --count 3 --list a --list b --clist c,d file1 file2
  $ ./clickme.pl --help
  $ ./clickme.pl method1 --help

=head1 DESCRIPTION

This module is similar to the Python I<click> module: it maps commands and options from the
command line to routines and arguments. Each call to C<click> describes the options of the
routine which follows; the name of the command is the name of this routine.

Command lines are parsed by L<Getopt::Long>, with its default configuration.

=head1 DESCRIBING OPTIONS

C<click> takes one or several strings, with an option per line:

  specification -- description -- default

The description and the default are optional. The specification is a name, optionally followed by
aliases (C<verbose|v>), and by a type:

=over 4

=item nothing, or C<!>

Boolean option; C<--name> and C<--noname> are accepted.

=item C<+>

Counter, incremented each time the option is seen.

=item C<=s>, C<=i>, C<=f>

String, integer, real number.

=item C<:s>, C<:i>, C<:f>

Same, but the value may be omitted.

=item C<=s@>, C<=i@>, C<=f@>

List, as in L<Getopt::Long>. The option is repeated: C<--list a --list b>. Values may contain commas.

=item C<=s%>, C<=i%>, C<=f%>

Hash, as in L<Getopt::Long>. The option is repeated: C<--hash a=1 --hash b=2>. The value is
mandatory, and may contain C<=> and commas.

=item C<=s@,>, C<=i@,>, C<=f@,>

Compact list: a single string, with values separated by commas: C<--clist a,b>.

=item C<=s%,>, C<=i%,>, C<=f%,>

Compact hash: a single string, with C<key=value> pairs separated by commas: C<--chash a=1,b=2>.
The value may contain C<=>, and is 1 if omitted.

=back

Compact lists and hashes may be overridden: if the option is repeated, then the last value replaces the previous
ones, and an empty string gives an empty list or hash. Their elements cannot contain commas.

Defaults of lists and hashes are always written in the compact form. Values from the command line
replace the default; they are not added to it.

A C<help> option is added to all commands.

=head1 ARGUMENTS OF ROUTINES

C<Getopt::Click> reads the source code of the routine to find the names of its scalar arguments. It
recognizes C<my (...) = @_;>, C<my $x = shift;> and signatures, at the beginning of the routine. Each
argument receives the value of the option with the same name, except for:

=over 4

=item C<$opts>

A reference to a hash with all options.

=item C<$class> (first argument)

The name of the package.

=item C<$self> or C<$this> (first argument)

An object of the package; see L</OBJECTS>.

=back

If the routine has no C<$opts> argument, then all options are passed as a list of keys and values after
the scalar arguments. The remaining arguments of the command line come last.

=head1 OBJECTS

When the first argument of the routine is C<$self>, an object is created. If the last argument of
C<click> is an array reference, it contains the options to be passed to the constructor, and possibly
the names of the constructor (default is C<new>) and of a method to be called at the end:

  &click (<< "EOF", ['path=s -- Path of the database', ctor => 'open', dtor => 'close']);
    limit=i   -- Maximum number of results  -- 10
  EOF
  sub search
  {
    my ($self, $opts, @args) = @_;
    ...
  }

=head1 HOOKS

=head2 clickHook

  &clickHook (before => sub { my ($opts, $argv, $method) = @_; ... });
  &clickHook (after  => sub { my ($opts, $argv, $method) = @_; ... });

Register hooks for all the commands of the current package. Hooks may be registered several times, and are
called in order.

=over 4

=item before

Called before parsing. C<$argv> is a reference to the arguments of the command, up to C<-->; the hook may
modify it. What the hook stores in C<$opts> is added to the options, and supersedes parsed values.

=item after

Called after parsing. C<$opts> contains all the options, and C<$argv> the remaining arguments; the hook may
modify both, or die if they are not valid.

=back

For instance, to accept the C<-I> and C<-D> options of compilers:

  &clickHook
  (
    before => sub
    {
      my ($opts, $argv) = @_;
      for my $x (qw (I D))
        {
          $opts->{$x} = [grep { m/^-$x/ } @$argv];
          @$argv = grep { ! m/^-$x/ } @$argv;
        }
    },
  );

=head1 RUNNING COMMANDS

=head2 run

  'clickable'->run (@ARGV);

Exported in the clickable package. The first argument is the name of the command. C<run> returns what the
routine returns, in the same context; use C<exit ('clickable'-E<gt>run (@ARGV))> if this is an exit code.

C<run> dies if the command does not exist or if options are not valid; the routine is not called in these
cases. C<--help> prints the options of all commands, or of a single one if it follows the name of a command,
and exits.

=head1 CLASS METHODS

=head2 getPackageList

  my @package = 'Getopt::Click'->getPackageList ();

Names of clickable packages.

=head2 getMethodList

  my @method = 'Getopt::Click'->getMethodList ($package);

Names of the commands of a package.

=head2 getOptionList

  my $hopts = 'Getopt::Click'->getOptionList (package => $package, method => $method);

Reference to a hash; keys are specifications for L<Getopt::Long> (such as C<name=s>, C<list=s@> or
C<verbose|v!>), values are defaults, as they were written. Compact lists and hashes are strings (C<clist=s>). If C<method> is not present, then
options of all commands are returned.

=head2 getMethodHelpAsString

  my $help = 'Getopt::Click'->getMethodHelpAsString ($package, $method);

=head2 commandLineToHash

  my %opts = 'Getopt::Click'->commandLineToHash (package => $package, method => $method, argv => \@argv);

Parse a command line without running the command. Options are removed from C<@argv>.

=head2 hashToCommandLine

  my @argv = 'Getopt::Click'->hashToCommandLine (package => $package, method => $method, opts => \%opts);

Reverse operation; options which do not belong to the command, or whose value is not defined, are skipped.
Lists and hashes which are empty are skipped too, unless they are compact; in this case, the default will apply.

=head1 LIMITS

The source code of the clickable package has to be readable, and the routine has to follow the call to
C<click>; this does not work for code created with C<eval>.

=head1 SOURCE CODE

The source code is available at L<https://github.com/pmarguinaud/Getopt-Click>.

Please report bugs at L<https://github.com/pmarguinaud/Getopt-Click/issues>.

=head1 SEE ALSO

L<Getopt::Long>, L<Getopt::Long::Descriptive>, L<App::Cmd>

=head1 AUTHOR

pmarguinaud@hotmail.com

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2025-2026 Philippe Marguinaud

This library is free software; you can redistribute it and/or modify it under the same terms as Perl itself.

=cut
