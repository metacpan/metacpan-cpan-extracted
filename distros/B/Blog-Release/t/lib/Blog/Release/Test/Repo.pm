package
  Blog::Release::Test::Repo;

use strict;
use warnings;
use Cwd;
use File::Path qw(make_path remove_tree);
use File::Temp;
use Blog::Release::Test::Util;

sub new {
  my $class = shift;

  my $default_path = $ENV{AUTHOR_DEFAULT_PATH} // 't/tmp';
  make_path($default_path) unless -d $default_path;

  my $tmpdir = File::Temp->newdir(CLEANUP => 1, DIR => $default_path);
  my $dir    = "$tmpdir";

  my $original_cwd = getcwd();

  chdir $dir or die "Cannot chdir to $dir: $!";

  system('git init -q') == 0 or die "git init failed";
  system('git config user.email "test@example.com"') == 0 or die;
  system('git config user.name "Test User"') == 0         or die;

  system('git commit -q -m "Initial commit" --allow-empty') == 0 or die "git commit failed";
  system('git tag ' . Blog::Release::Test::Util::past_ymd(365)) == 0 or die "git tag failed";

  return bless {
    dir          => $dir,
    original_cwd => $original_cwd,
    tmp_dir      => $tmpdir,
  }, $class;
}

sub dir { $_[0]->{dir} }

sub DESTROY {
  my $self = shift;

  # Go back to original directory first
  chdir $self->{original_cwd} if $self->{original_cwd};
}

use overload '""' => sub { $_[0]->{dir} }, fallback => 1;

1;
