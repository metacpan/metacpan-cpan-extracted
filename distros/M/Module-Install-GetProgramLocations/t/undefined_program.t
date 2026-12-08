# Regression test for https://rt.cpan.org/Ticket/Display.html?id=127386:
# can_run() must never be called without a command.

use strict;
use warnings;

use Test::More tests => 12;

use Module::Install::GetProgramLocations;

{
  package Test::FakeInstaller;

  our @ISA = qw( Module::Install::GetProgramLocations );

  our @loaded;

  sub new { return bless {}, shift }
  sub include_deps { }
  sub load { shift; push @loaded, @_ }
  our %answers;

  # Use the answer for the program named in the question, or the default
  sub prompt
  {
    my ($self, $question, $default) = @_;

    foreach my $program (keys %answers)
    {
      return $answers{$program} if $question =~ /"\Q$program\E"/;
    }

    return $default;
  }

  # Like ExtUtils::MM_Cygwin::maybe_command, die on an undefined command
  sub can_run
  {
    my ($self, $cmd) = @_;

    die "can_run called without a command\n" unless defined $cmd;

    return $^X if $cmd eq 'fake-perl';
    return $cmd if $cmd eq $^X;
    return undef;
  }
}

my %info = (
  'fake-perl' => { default => 'fake-perl', argname => 'FAKE_PERL' },
  'no-default' => { argname => 'NO_DEFAULT' },
  'missing' => { default => 'no-such-program-xyz', argname => 'MISSING' },
);

my @warnings;
local $SIG{__WARN__} = sub { push @warnings, @_ };

# Interactive mode
{
  local @ARGV = ();

  # Keep the prompt text out of the test output
  open my $stdout, '>&', \*STDOUT or die $!;
  close STDOUT;
  open STDOUT, '>', File::Spec->devnull() or die $!;

  my %locations =
    eval { Test::FakeInstaller->new->get_program_locations(\%info) };
  my $error = $@;

  open STDOUT, '>&', $stdout or die $!;

  is($error, '', 'interactive mode does not call can_run without a command');
  is_deeply(\@Test::FakeInstaller::loaded, ['can_run'],
    'Can.pm is loaded up front');
  is($locations{'fake-perl'}{'path'}, $^X, 'found program has its path');
  is($locations{'no-default'}{'path'}, undef, 'no default gives no path');
}

# Noninteractive mode
{
  local @ARGV = ('FAKE_PERL=', 'MISSING=fake-perl', 'OTHER=1');
  @warnings = ();

  my %locations =
    eval { Test::FakeInstaller->new->get_program_locations(\%info) };

  is($@, '', 'noninteractive mode does not call can_run without a command');
  is($locations{'fake-perl'}{'path'}, undef, 'PROGRAM= gives no path');
  is($locations{'no-default'}{'path'}, undef, 'no default gives no path');
  ok(defined $locations{'missing'}{'path'}, 'specified program has a path');
  is_deeply(\@ARGV, ['OTHER=1'], 'other arguments are left in @ARGV');
}

# Interactive mode, entering a program that can't be run twice
{
  local @ARGV = ();
  local %Test::FakeInstaller::answers =
    ('missing' => '/no/such/dir/not-runnable');
  @warnings = ();

  open my $stdout, '>&', \*STDOUT or die $!;
  close STDOUT;
  open STDOUT, '>', File::Spec->devnull() or die $!;

  my %locations =
    eval { Test::FakeInstaller->new->get_program_locations(\%info) };
  my $error = $@;

  open STDOUT, '>&', $stdout or die $!;

  is($error, '', 'interactive mode with an unrunnable program');
  is($locations{'missing'}{'path'}, '/no/such/dir/not-runnable',
    'unrunnable program is used anyway');
  ok((grep { /Using anyway/ } @warnings), 'user is warned');
}
