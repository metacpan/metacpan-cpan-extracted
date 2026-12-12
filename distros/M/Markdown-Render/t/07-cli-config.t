use strict;
use warnings;

use Test::More;
use Cwd qw(getcwd);
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use Markdown::Render::CLI;

my $cwd = getcwd;
my $dir = tempdir( CLEANUP => 1 );
make_path("$dir/.git", "$dir/home");
local $ENV{HOME} = "$dir/home";

sub write_config {
  my ( $file, $text ) = @_;

  open my $fh, '>', $file or die "could not open $file: $!";
  print {$fh} $text;
  close $fh;

  return;
}

chdir $dir or die "could not chdir $dir: $!";

write_config( '.git/config', "[user]\nname = Local User\n" );
write_config( "$ENV{HOME}/.gitconfig", "[user]\nname = Global User\nemail = global\@example.com\n" );

is_deeply( [ Markdown::Render::CLI->get_git_user ],
  [ 'Local User', 'global@example.com' ], 'local name and global email' );

write_config( '.git/config', "[core]\nbare = false\n" );
is_deeply( [ Markdown::Render::CLI->get_git_user ],
  [ 'Global User', 'global@example.com' ], 'missing local user section' );

write_config( '.git/config', "[user]\nname = Local User\nemail = local\@example.com\n" );
is_deeply( [ Markdown::Render::CLI->get_git_user ],
  [ 'Local User', 'local@example.com' ], 'local configuration takes precedence' );

{
  local $ENV{HOME};
  is_deeply( [ Markdown::Render::CLI->get_git_user ],
    [ 'Local User', 'local@example.com' ], 'HOME is optional' );
}

chdir $cwd or die "could not chdir $cwd: $!";

done_testing;

1;
