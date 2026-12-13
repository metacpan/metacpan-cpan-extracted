package Blog::Release::Test::Util;
use warnings;
use strict;
use Exporter qw(import);
use File::Temp;
use File::Slurp qw(write_file);
use Blog::Release::Test::Repo;
use File::Path qw(make_path);
use YAML::XS qw(Dump);

our @EXPORT = qw(
  create_test_repo
  create_config
  create_post
  create_bundle
  today_ymd
  yesterday_ymd
  past_ymd
  future_ymd
);

my $tz = $ENV{TZ} // 'America/Aruba';

sub create_test_repo {
  my $repo =  Blog::Release::Test::Repo->new();
  make_path('content/article');
  make_path('public');
  return $repo;
}

sub create_config {
  my %config = @_;

  # Default config structure
  my %defaults = (
    timezone => 'America/Aruba',
    builddir => 'public',
    filemap  => 'filemap',
    database => '.blog-release.db',
    release  => {
      startDate    => today_ymd(),
      interval     => 1,
      holidays     => [],
      maxPublished => 10,
      minPublished => 1,
    },
    publish => [],
    types   => {
      article => {
        path => 'article',
        desc => {
          min => 100,
          max => 180,
        },
      },
    },
  );

  # Merge user config over defaults
  my %merged = (%defaults, %config);

  my $yaml = Dump(\%merged);

  write_file('release.yml', $yaml);
  return 'release.yml';
}

sub create_post {
  my %args = @_;

  my $name        = $args{name} or die "name required";
  my $type        = $args{type}        // 'article';
  my $frontmatter = $args{frontmatter} // {};
  my $content     = $args{content}     // "Test content";

  # Build path
  my $path = "content/$type";
  make_path($path) unless -d $path;

  my $file = "$path/$name.md";

  # Default frontmatter
  my %fm = (
    title       => $frontmatter->{title}       // "Test Post",
    date        => $frontmatter->{date}        // "2026-01-01T12:00:00-04:00",
    description => $frontmatter->{description} // "A" x 100,
    tags        => $frontmatter->{tags}        // ["test", "example"],
    slug        => $frontmatter->{slug}        // "test-post-slug-long",
    draft       => $frontmatter->{draft}       // 'true',
  );

  my $yaml = "---\n";
  foreach my $key (sort keys %fm) {
    my $val = $fm{$key};
    if (ref $val eq 'ARRAY') {
      $yaml .= "$key: [" . join(", ", map { qq{"$_"} } @$val) . "]\n";
    }
    else {
      $yaml .= qq{$key: "$val"\n};
    }
  }
  $yaml .= "---\n$content\n";

  write_file($file, $yaml);
  return $file;
}

sub create_bundle {
  my %args = @_;

  my $name = $args{name} or die "name required";
  my $type = $args{type} // 'article';

  my $bundle_dir = "content/$type/$name";
  make_path($bundle_dir);

  my $file = create_post(%args, name => "$name/index",);

  return $file;
}

sub today_ymd {
  return past_ymd(0);
}

sub yesterday_ymd {
  return past_ymd(1);
}

sub past_ymd {
  my $days = shift // 31;
  return DateTime->now(time_zone => $tz)
    ->subtract(days => $days)
    ->ymd("");
}

sub future_ymd {
  my $days = shift // 31;
  return DateTime->now(time_zone => $tz)
    ->add(days => $days)
    ->ymd("");
}

1;

