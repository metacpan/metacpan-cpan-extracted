#!/usr/bin/env perl

use strict;
use warnings;

# You don't need a configuration file.

use CPAN::Maker::Bootstrapper::Role::Init;
use Cwd qw(getcwd);
use English qw(-no_match_vars);
use File::Temp qw(tempdir);
use Test::More;

{
  no warnings qw(redefine once);
  *CPAN::Maker::Bootstrapper::Role::Init::dist_dir = sub { return 'share'; };
}

{
  package Local::Command;

  use Role::Tiny::With;

  with 'CPAN::Maker::Bootstrapper::Role::Init';

  foreach my $name (qw(basedir color config dist_dir email github_user import max_diff_files reader resources username)) {
    no strict 'refs';
    *{"get_$name"} = sub { return $_[0]->{$name}; };
    *{"set_$name"} = sub { return $_[0]->{$name} = $_[1]; };
  }

  sub options { return {}; }
}

my $cwd = getcwd;
my $dir = tempdir( CLEANUP => 1 );

delete local $ENV{CPAN_MAKER_CONFIG};
local $ENV{HOME} = $dir;

########################################################################
sub init {
########################################################################
  my (%options) = @_;

  my $warnings = q{};
  local $SIG{__WARN__} = sub { $warnings .= join q{}, @_; };

  my $command = bless {%options}, 'Local::Command';

  my $ok = eval { $command->init; 1; };

  return ( $command, $ok ? $warnings : "died: $EVAL_ERROR" );
}

########################################################################
sub write_file {
########################################################################
  my ( $file, $content ) = @_;

  open my $fh, '>', $file
    or die "$file: $OS_ERROR";

  print {$fh} $content;

  return close $fh;
}

chdir $dir
  or die $OS_ERROR;

########################################################################
subtest 'no configuration file' => sub {
########################################################################
  my ( $command, $messages ) = init();

  is( $messages,              q{}, 'is not a problem' );
  is( $command->get_username, q{}, 'no name' );
  is( $command->get_email,    q{}, 'no email address' );

  ($command) = init( username => 'Me' );
  is( $command->get_username, 'Me', '--username' );

  done_testing;
};

########################################################################
subtest 'a configuration file that is not there' => sub {
########################################################################
  my ( $command, $messages ) = init( config => "$dir/missing" );

  like( $messages, qr{\AWARNING:.*does\snot\sexist:\s\Q$dir\E/missing}xsm, 'we warn you' );

  local $ENV{CPAN_MAKER_CONFIG} = "$dir/missing";
  ( $command, $messages ) = init();

  like( $messages, qr{\AWARNING:.*does\snot\sexist:\s\Q$dir\E/missing}xsm, 'CPAN_MAKER_CONFIG' );

  done_testing;
};

########################################################################
subtest '.gitconfig' => sub {
########################################################################
  write_file( "$dir/.gitconfig", "[user]\nname = Someone\nemail = someone\@example.org\n" );

  my ( $command, $messages ) = init();

  is( $messages,              q{},                   'found' );
  is( $command->get_username, 'Someone',             'name' );
  is( $command->get_email,    'someone@example.org', 'email address' );

  done_testing;
};

chdir $cwd;

done_testing;

1;
