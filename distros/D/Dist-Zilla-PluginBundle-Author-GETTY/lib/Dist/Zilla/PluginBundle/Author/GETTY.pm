package Dist::Zilla::PluginBundle::Author::GETTY;
# ABSTRACT: BeLike::GETTY when you build your dists
our $VERSION = '0.331';
use Moose;
use Dist::Zilla;
use File::Spec;
with 'Dist::Zilla::Role::PluginBundle::Easy';

# Defaults published for any [@Author::GETTY::Docker / ...] subsections that
# appear after [@Author::GETTY] in dist.ini. The subsection bundle reads from
# here when no explicit value is set on the subsection itself.
our %DOCKER_DEFAULTS;

# The same for [@Author::GETTY::Binary / ...] subsections, from the binary_*
# keys. has_release says whether the GitHub release plugin is active.
our %BINARY_DEFAULTS;

sub bundle_config {
  my ($class, $section) = @_;

  my $self = $class->new($section);

  %DOCKER_DEFAULTS = (
    image => $self->payload->{docker_image},
    tags  => $self->payload->{docker_tags},
    local => $self->payload->{docker_local},
  );

  %BINARY_DEFAULTS = $self->_binary_defaults;

  $self->configure;

  return @{ $self->plugins };
}


use Dist::Zilla::PluginBundle::Basic;
use Dist::Zilla::PluginBundle::Git;
use Dist::Zilla::PluginBundle::Git::VersionManager;

has manual_version => (
  is      => 'ro',
  isa     => 'Bool',
  lazy    => 1,
  default => sub { $_[0]->payload->{manual_version} },
);

has major_version => (
  is      => 'ro',
  isa     => 'Int',
  lazy    => 1,
  default => sub { $_[0]->payload->{version} || 0 },
);

has author => (
  is      => 'ro',
  isa     => 'Str',
  lazy    => 1,
  default => sub { $_[0]->payload->{author} || 'GETTY' },
);

has authority => (
  is      => 'ro',
  isa     => 'Str',
  lazy    => 1,
  default => sub {
    my $self = shift;
    my $id = $self->payload->{authority} || $self->author;
    $id =~ s/\Acpan://i;
    return 'cpan:'.$id;
  },
);

has installrelease_command => (
  is      => 'ro',
  isa     => 'Str',
  lazy    => 1,
  default => sub { $_[0]->payload->{installrelease_command} || 'cpanm .' },
);

has no_installrelease => (
  is      => 'ro',
  isa     => 'Bool',
  lazy    => 1,
  default => sub { $_[0]->payload->{no_installrelease} },
);

has release_branch => (
  is      => 'ro',
  isa     => 'Str',
  lazy    => 1,
  default => sub { $_[0]->payload->{release_branch} || 'main' },
);

has tag_format => (
  is      => 'ro',
  isa     => 'Str',
  lazy    => 1,
  default => sub { $_[0]->payload->{tag_format} || '%v' },
);

# Git::NextVersion version_regexp matching the tags tag_format produces: the
# literal parts quoted, the single %v as the capture. Git::NextVersion's own
# default ^v(.+)$ misses bare %v tags, so a dist without $VERSION in its
# source would restart at first_version (0.001). Undef (keep that default) when
# tag_format has any other %-code or not exactly one %v.
has _version_regexp => (
  is      => 'ro',
  isa     => 'Maybe[Str]',
  lazy    => 1,
  default => sub {
    my @literals = split /%v/, $_[0]->tag_format, -1;
    return undef unless @literals == 2 && !grep { /%/ } @literals;
    return '^'.quotemeta($literals[0]).'(\d[\d._]*)'.quotemeta($literals[1]).'$';
  },
);

has deprecated => (
  is      => 'ro',
  isa     => 'Bool',
  lazy    => 1,
  default => sub { $_[0]->payload->{deprecated} },
);

has no_github => (
  is      => 'ro',
  isa     => 'Bool',
  lazy    => 1,
  default => sub {
    my $self = shift;
    return $self->payload->{no_github} if defined $self->payload->{no_github};
    return $self->_has_github_remote ? 0 : 1;
  },
);

has no_github_release => (
  is      => 'ro',
  isa     => 'Bool',
  lazy    => 1,
  default => sub {
    my $self = shift;
    return $self->payload->{no_github_release} if defined $self->payload->{no_github_release};
    return $self->_has_github_remote ? 0 : 1;
  },
);

# Remote URLs of the repository around the cwd (which dzil sets to the dist
# root), origin first, as a list of [ name, url ]. Asks git instead of reading
# .git/config, so linked worktrees and submodules (where .git is a file) work.
# Empty when there is no repository, no git, or no remote.
sub _remote_urls {
  my @remotes;
  my $out = _git_output('config', '--get-regexp', '^remote\..*\.url$');
  return () unless defined $out;
  for my $line (split /\n/, $out) {
    my ($key, $url) = $line =~ m{^remote\.(.+)\.url\s+(\S+)} or next;
    push @remotes, [ $key, $url ];
  }
  return ( (grep { $_->[0] eq 'origin' } @remotes), (grep { $_->[0] ne 'origin' } @remotes) );
}

# Output of `git ARGS` in the cwd; undef when git cannot be started or exits
# non-zero. git runs without a shell: cmd.exe, the shell of backticks on
# Windows, knows neither ' quoting nor 2>/dev/null. Its STDERR goes to the null
# device. Author::GETTY::GiteaMeta has the same helper.
sub _git_output {
  my (@args) = @_;
  open my $stderr, '>&', \*STDERR or die "cannot dup STDERR: $!\n";
  my $fh;
  my $started = open(STDERR, '>', File::Spec->devnull) && open($fh, '-|', 'git', @args);
  open STDERR, '>&', $stderr or die "cannot restore STDERR: $!\n";
  return undef unless $started;
  my $out = do { local $/; <$fh> };
  return close($fh) ? $out : undef;
}

# True if any remote URL points at github.com. Used to auto-disable the
# GitHub-specific plugins when the dist lives somewhere else (GitLab,
# Codeberg, a private Gitea, no remote at all, ...).
has _has_github_remote => (
  is      => 'ro',
  isa     => 'Bool',
  lazy    => 1,
  default => sub {
    return (grep { $_->[1] =~ m{\bgithub\.com\b}i } _remote_urls()) ? 1 : 0;
  },
);

# True if the repository has any remote at all. Without one there is no URL
# for [Repository] to report: it would only fall back to `git svn info`.
has _has_remote => (
  is      => 'ro',
  isa     => 'Bool',
  lazy    => 1,
  default => sub {
    my @remotes = _remote_urls();
    return @remotes ? 1 : 0;
  },
);

has gitea => (
  is      => 'ro',
  isa     => 'Bool',
  lazy    => 1,
  default => sub { $_[0]->payload->{gitea} },
);

# Known Gitea/Forgejo forge hosts for this author — these get GiteaMeta without
# any per-dist flag: Codeberg (Forgejo) and the author's own instance.
my @KNOWN_GITEA_HOSTS = qw( codeberg.org src.ci );

# Host of the dist's origin remote, or of the first remote if there is no
# origin (GiteaMeta is pointed at the same remote and wants the hosts to
# match). Undef when there is no remote.
has _remote_host => (
  is      => 'ro',
  isa     => 'Maybe[Str]',
  lazy    => 1,
  default => sub {
    my ($remote) = _remote_urls() or return undef;
    my ($host) = $remote->[1] =~ m{(?: ^\w+:// (?:[^/\@]+\@)? | ^[^/\@]+\@ ) ([^/:]+)}x;
    return $host;
  },
);

# Name of the same remote: origin, or the first remote if there is no origin.
# Undef when there is no remote.
has _remote_name => (
  is      => 'ro',
  isa     => 'Maybe[Str]',
  lazy    => 1,
  default => sub {
    my ($remote) = _remote_urls() or return undef;
    return $remote->[0];
  },
);

# True when the dist should get Gitea/Forgejo metadata (Author::GETTY::GiteaMeta)
# instead of the generic [Repository]: a known Gitea host, or an explicit
# gitea = 1 flag. Requires a usable remote host and no GitHub remote (GitHub
# always wins). Additive — GitHub dists are unaffected.
has _is_gitea_remote => (
  is      => 'ro',
  isa     => 'Bool',
  lazy    => 1,
  default => sub {
    my $self = shift;
    return 0 unless $self->no_github;
    my $host = $self->_remote_host or return 0;
    return 1 if $self->gitea;
    return ( grep { lc($host) eq $_ } @KNOWN_GITEA_HOSTS ) ? 1 : 0;
  },
);

has no_cpan => (
  is      => 'ro',
  isa     => 'Bool',
  lazy    => 1,
  default => sub { $_[0]->payload->{no_cpan} },
);

has no_changes => (
  is      => 'ro',
  isa     => 'Bool',
  lazy    => 1,
  default => sub { $_[0]->payload->{no_changes} },
);

has commit_files_after_release => (
  is      => 'ro',
  isa     => 'ArrayRef[Str]',
  lazy    => 1,
  default => sub { defined $_[0]->payload->{commit_files_after_release} ? $_[0]->payload->{commit_files_after_release} : [] },
);

has no_install => (
  is      => 'ro',
  isa     => 'Bool',
  lazy    => 1,
  default => sub { $_[0]->payload->{no_install} },
);

has no_makemaker => (
  is      => 'ro',
  isa     => 'Bool',
  lazy    => 1,
  default => sub { ($_[0]->payload->{no_makemaker} || $_[0]->is_alien || $_[0]->xs || $_[0]->xs_alien) ? 1 : 0 },
);

has alien_build => (
  is      => 'ro',
  isa     => 'Bool',
  lazy    => 1,
  default => sub { $_[0]->payload->{alien_build} },
);

has no_podweaver => (
  is      => 'ro',
  isa     => 'Bool',
  lazy    => 1,
  default => sub { $_[0]->payload->{no_podweaver} },
);

has include_readme => (
  is      => 'ro',
  isa     => 'Bool',
  lazy    => 1,
  default => sub { $_[0]->payload->{include_readme} },
);

has generate_license => (
  is      => 'ro',
  isa     => 'Bool',
  lazy    => 1,
  default => sub { $_[0]->payload->{generate_license} },
);

has no_license => (
  is      => 'ro',
  isa     => 'Bool',
  lazy    => 1,
  default => sub {
    my $self = shift;
    return $self->payload->{no_license} if defined $self->payload->{no_license};
    return ($self->no_cpan && !$self->generate_license) ? 1 : 0;
  },
);

has xs => (
  is      => 'ro',
  isa     => 'Bool',
  lazy    => 1,
  default => sub { $_[0]->payload->{xs} },
);

has is_task => (
  is      => 'ro',
  isa     => 'Bool',
  lazy    => 1,
  default => sub { $_[0]->payload->{task} },
);

has is_alien => (
  is      => 'ro',
  isa     => 'Bool',
  lazy    => 1,
  default => sub { $_[0]->alien_repo ? 1 : 0 },
);

has weaver_config => (
  is      => 'ro',
  isa     => 'Str',
  lazy    => 1,
  default => sub { $_[0]->payload->{weaver_config} || '@Author::GETTY' },
);

has irc => (
  is      => 'ro',
  isa     => 'Str',
  lazy    => 1,
  default => sub { $_[0]->payload->{irc} || '' },
);

has irc_server => (
  is      => 'ro',
  isa     => 'Str',
  lazy    => 1,
  default => sub { $_[0]->payload->{irc_server} || 'irc.perl.org' },
);

has irc_user => (
  is      => 'ro',
  isa     => 'Str',
  lazy    => 1,
  default => sub {
    my $self = shift;
    return $self->payload->{irc_user} if $self->payload->{irc_user};
    return 'Getty' if $self->author eq 'GETTY';
    return '';
  },
);

has adoptme => (
  is      => 'ro',
  isa     => 'Bool',
  lazy    => 1,
  default => sub { $_[0]->payload->{adoptme} },
);

has xs_alien => (
  is      => 'ro',
  isa     => 'Str',
  lazy    => 1,
  default => sub { $_[0]->payload->{xs_alien} || '' },
);

has xs_object => (
  is      => 'ro',
  isa     => 'Str',
  lazy    => 1,
  default => sub { $_[0]->payload->{xs_object} || '' },
);

has version_finder => (
  is      => 'ro',
  isa     => 'ArrayRef[Str]',
  lazy    => 1,
  default => sub {
    my ( $self ) = @_;
    return $self->payload->{version_finder}
      if defined $self->payload->{version_finder};
    # A dist that never reaches CPAN has no per-package indexing to satisfy,
    # so one $VERSION in the main module is all it needs. CPAN dists version
    # installed modules and Perl executables, but never parse other executables
    # (for example Bash scripts) with the PPI-based version plugins.
    return $self->no_cpan
      ? [':MainModule']
      : [':InstallModules', ':PerlExecFiles'];
  },
);


my @gather_array_options = qw( exclude_filename exclude_match );
my @gather_array_attributes = map { 'gather_'.$_ } @gather_array_options;

for my $attr (@gather_array_attributes) {
  has $attr => (
    is      => 'ro',
    isa     => 'ArrayRef[Str]',
    lazy    => 1,
    default => sub { defined $_[0]->payload->{$attr} ? $_[0]->payload->{$attr} : [] },
  );
}

has gather_include_dotfiles => (
  is      => 'ro',
  isa     => 'Bool',
  lazy    => 1,
  default => sub { exists $_[0]->payload->{gather_include_dotfiles} ? $_[0]->payload->{gather_include_dotfiles} : 1 },
);

has gather_include_untracked  => (
  is      => 'ro',
  isa     => 'Bool',
  lazy    => 1,
  default => sub { $_[0]->payload->{gather_include_untracked} },
);

my @run_options = qw( after_build before_build before_release release after_release test );
my @run_ways = qw( run run_if_trial run_no_trial run_if_release run_no_release );

my @run_attributes = map { my $o = $_; map { join('_',$_,$o) } @run_ways } @run_options;

for my $attr (@run_attributes) {
  has $attr => (
    is      => 'ro',
    isa     => 'ArrayRef[Str]',
    lazy    => 1,
    default => sub { defined $_[0]->payload->{$attr} ? $_[0]->payload->{$attr} : [] },
  );
}

my @alien_options = qw( msys repo name bins pattern_prefix pattern_suffix pattern_version pattern autoconf_with_pic isolate_dynamic version_check );
my @alien_array_options = qw( build_command install_command test_command );

my @alien_attributes = map { 'alien_'.$_ } @alien_options;
my @alien_array_attributes = map { 'alien_'.$_ } @alien_array_options;

for my $attr (@alien_attributes) {
  has $attr => (
    is      => 'ro',
    isa     => 'Str',
    lazy    => 1,
    default => sub { defined $_[0]->payload->{$attr} ? $_[0]->payload->{$attr} : "" },
  );
}

for my $attr (@alien_array_attributes) {
  has $attr => (
    is      => 'ro',
    isa     => 'ArrayRef[Str]',
    lazy    => 1,
    default => sub { defined $_[0]->payload->{$attr} ? $_[0]->payload->{$attr} : [] },
  );
}

has alien_bin_requires => (
  is      => 'ro',
  isa     => 'ArrayRef[Str]',
  lazy    => 1,
  default => sub { defined $_[0]->payload->{alien_bin_requires} ? $_[0]->payload->{alien_bin_requires} : [] },
);

sub mvp_multivalue_args { @run_attributes, @gather_array_attributes, 'alien_bin_requires', @alien_array_attributes, 'commit_files_after_release', 'version_finder', qw(binary binary_modules binary_require binary_platforms) }

sub effective_gather_exclude_filename {
  my ($self) = @_;

  my @exclude = @{ $self->gather_exclude_filename };
  push @exclude, 'README.md' unless $self->include_readme;
  push @exclude, '.karr' unless $self->no_cpan;
  push @exclude, qw(.ack.md .worktreeinclude);

  my %seen;
  return [ grep { !$seen{$_}++ } @exclude ];
}

sub effective_gather_exclude_match {
  my ($self) = @_;

  my @match = @{ $self->gather_exclude_match };
  push @match, q{^docs/superpowers/};

  my %seen;
  return [ grep { !$seen{$_}++ } @match ];
}

# True when docker_image makes the bundle add the default Docker subsection.
sub _docker_default {
  my ($self) = @_;
  return defined $self->payload->{docker_image}
    && length $self->payload->{docker_image}
    && ($self->payload->{docker_default} // 1);
}

# The binary_* keys, as the defaults of the Binary subsections (their own
# names, without the prefix). Only those that are set.
sub _binary_defaults {
  my ($self) = @_;
  my $p = $self->payload;
  my %d;
  for my $k (qw( modules require platforms pp_args verify smoke prepare )) {
    $d{$k} = $p->{"binary_$k"} if defined $p->{"binary_$k"};
  }
  $d{has_release} = ($self->no_github || $self->no_github_release) ? 0 : 1;
  return %d;
}

# The run_*_<phase> keys of one phase, as the options of its Run::<Phase>
# plugin (their own names, without the phase suffix). Only those that are set.
sub _run_config {
  my ($self, $phase) = @_;
  my %run;
  for my $way (@run_ways) {
    my $attr = $way.'_'.$phase;
    $run{$way} = $self->$attr if @{ $self->$attr };
  }
  return \%run;
}

# The binary names declared with binary = ..., whitespace split.
sub _binaries {
  my ($self) = @_;
  my $b = $self->payload->{binary};
  return () unless defined $b;
  return map { split /\s+/ } grep { defined && length } ref $b eq 'ARRAY' ? @$b : ($b);
}

sub configure {
  my ($self) = @_;

  die "[\@Author::GETTY] you must not specify both weaver_config and is_task\n"
    if $self->is_task and $self->weaver_config ne '@Author::GETTY';

  die "[\@Author::GETTY] you must not specify both author and no_cpan\n"
    if $self->no_cpan and $self->author ne 'GETTY';

  die "[\@Author::GETTY] no_install can't be used together with no_makemaker\n"
    if $self->no_install and $self->no_makemaker;

  die "[\@Author::GETTY] you must not specify both no_license and generate_license\n"
    if $self->no_license and $self->generate_license;

  $self->add_plugins([ 'Git::GatherDir' => {
    include_dotfiles => $self->gather_include_dotfiles,
    include_untracked => $self->gather_include_untracked,
    scalar @{ $self->effective_gather_exclude_filename } > 0 ? ( exclude_filename => $self->effective_gather_exclude_filename ) : (),
    scalar @{$self->effective_gather_exclude_match} > 0 ? ( exclude_match => $self->effective_gather_exclude_match ) : (),
  }]);

  # Snapshot the agent context (.claude/.codex/CLAUDE.md/...) into the build
  # under misc/agent-context/ for build provenance (not installed). Reads from
  # disk, so it also captures skilletor-installed (git-ignored) skills.
  $self->add_plugins('GatherAgentContext');

  my @removes = ('GatherDir','PruneCruft');
  # ConfirmRelease is always added again further down (behind InstallCheck, or
  # on its own), so the Filter drops the one @Basic carries.
  my $install_check = !($self->no_installrelease || $self->is_alien);
  push @removes, 'ConfirmRelease';
  if ($self->no_cpan || $self->no_makemaker) {
    push @removes, 'UploadToCPAN' if $self->no_cpan;
    push @removes, 'MakeMaker' if $self->no_makemaker;
  }
  # LICENSE is a committed repository file, gathered from git like any other
  # source file, so that the hosting platform detects the licence. @Basic's
  # License plugin would generate a second one and abort the build. With
  # no_license nothing generates a LICENSE and nothing demands one.
  push @removes, 'License' unless $self->generate_license;
  $self->add_bundle('Filter' => {
    -bundle => '@Basic',
    -remove => [@removes],
  });

  # Test-install the tarball before the upload: after TestRelease, before the
  # question whether to release. ConfirmRelease keeps its place either way.
  $self->add_plugins('Author::GETTY::InstallCheck') if $install_check;
  $self->add_plugins('ConfirmRelease');

  $self->add_plugins('LicenseFile') unless $self->generate_license || $self->no_license;

  if ($self->no_install) {
    $self->add_plugins('MakeMaker::SkipInstall');
  }

  if ($self->xs) {
    $self->add_plugins(qw(
      ModuleBuildTiny
    ));
  }

  if ($self->alien_build) {
    $self->add_plugins('AlienBuild');
  }

  if ($self->xs_alien) {
    my $alien = $self->xs_alien;
    # Get the XS object name from xs_object or derive from alien name
    my $xs_object = $self->xs_object;
    unless ($xs_object) {
      # Derive from Alien module name (e.g., Alien::TinyCDB -> TinyCDB)
      $xs_object = $alien;
      $xs_object =~ s/.*:://;
    }
    $self->add_plugins([
      'MakeMaker::Awesome' => {
        header => "use $alien;",
        WriteMakefile_arg => [
          "LIBS => [ $alien->libs ]",
          "INC => $alien->cflags",
          "OBJECT => '${xs_object}\$(OBJ_EXT)'",
        ],
      }
    ]);
  }

  if ($self->deprecated) {
    $self->add_plugins(qw(
      Deprecated
    ));
  }

  unless ($self->manual_version) {
    if ($self->is_task) {
      my $v_format = (exists $self->payload->{version} ? q<{{ $major }}.> : q<>)
                   . q<{{cldr('yyyyMMdd')}}>
                   . sprintf('.%03u', ($ENV{N} || 0));

      $self->add_plugins([
        AutoVersion => {
          major     => $self->major_version,
          format    => $v_format,
        }
      ]);
    }
    # Git::VersionManager handles versioning for non-task distributions
  }

  for (@run_options) {
    my $net = $_;
    my $run = $self->_run_config($_);
    if (%$run) {
      my $plugin = join('',map { ucfirst($_) } split(/_/,$_));
      $self->add_plugins([
        'Run::'.$plugin => $run,
      ]);
    }
  }

  # PkgVersion only when NOT using @Git::VersionManager (which uses RewriteVersion)
  if ($self->is_task || $self->manual_version) {
    $self->add_plugins(
      @{ $self->version_finder }
        ? [ 'PkgVersion' => { finder => $self->version_finder } ]
        : 'PkgVersion'
    );
  }

  $self->add_plugins(qw(
    MetaConfig
    MetaJSON
    PodSyntaxTests
  ));

  # The generated test looks for a heading of the version being released in
  # Changes. NextRelease writes it (for a task too, see below), but not with
  # no_changes (blank format), so the test could only fail there.
  $self->add_plugins('Test::ChangesHasContent')
    unless $self->no_changes;

  $self->add_plugins([
    'MetaProvides::Package' => {
      inherit_version => 1,
      inherit_missing => 1,
      meta_noindex    => 1,
    }
  ]);

  # Repository metadata. Three-way, additive: GitHub dists keep GithubMeta
  # exactly as before; Gitea/Forgejo dists (a known host, or gitea = 1) get
  # proper forge URLs via Author::GETTY::GiteaMeta built for the actual remote
  # host; anything else with a remote falls back to the generic Repository.
  # Without any remote there is no URL to report, and Repository would only
  # run `git svn info` ("git: 'svn' is not a git command"), so none is added.
  # Each of the three reads a single remote, origin by default, so a
  # repository with no origin points them at its first remote (the one
  # _remote_host comes from). With origin nothing is passed.
  my $remote = $self->_remote_name;
  undef $remote if defined $remote && $remote eq 'origin';
  if (!$self->no_github) {
    $self->add_plugins([ 'GithubMeta' => {
      issues => 1,
      (defined $remote ? (remote => $remote) : ()),
    } ]);
  }
  elsif ($self->_is_gitea_remote) {
    $self->add_plugins([ 'Author::GETTY::GiteaMeta' => {
      issues => 1,
      host   => $self->_remote_host,
      (defined $remote ? (remote => $remote) : ()),
    } ]);
  }
  elsif ($self->_has_remote) {
    $self->add_plugins(defined $remote
      ? [ 'Repository' => { git_remote => $remote } ]
      : 'Repository');
  }

  # Add IRC metadata if configured
  if ($self->irc) {
    my $channel = $self->irc;
    $channel = '#' . $channel unless $channel =~ /^#/;
    my $irc_url = 'irc://' . $self->irc_server . '/' . $channel;
    my %irc_resources = ( 'x_IRC' => $irc_url );
    $irc_resources{'x_IRC_user'} = $self->irc_user if $self->irc_user;
    $self->add_plugins([
      'MetaResources' => \%irc_resources
    ]);
  }

  # Add adoptme metadata if configured
  if ($self->adoptme) {
    $self->add_plugins([
      'MetaResources' => 'adoptme' => { 'x_adoptme' => 1 }
    ]);
  }

  if ($self->is_alien) {
    my %alien_values;
    for (@alien_options) {
      my $func = 'alien_'.$_;
      $alien_values{$_} = $self->$func if defined $self->$func && $self->$func ne '';
    }
    for (@alien_array_options) {
      my $func = 'alien_'.$_;
      $alien_values{$_} = $self->$func if @{ $self->$func };
    }
    if(@{ $self->alien_bin_requires }) {
      $alien_values{bin_requires} = $self->alien_bin_requires;
    }
    $self->add_plugins([
      'Alien' => \%alien_values,
    ]);
  }

  unless ($self->no_installrelease || $self->is_alien) {
    $self->add_plugins([
      'InstallRelease' => {
        install_command => $self->installrelease_command,
      }
    ]);
  }

  unless (!$self->is_alien || $self->no_installrelease) {
    $self->add_plugins([
      'Run::Test' => 'AlienInstallTestHack' => {
        run_if_release => ['./Build install'],
      },
    ]);
  }

  unless ($self->no_cpan) {
    $self->add_plugins([
      'Authority' => {
        ':version'  => '1.009',
        authority   => $self->authority,
        do_munging  => 0,
        do_metadata => 1,
      }
    ]);
  }

  # @Basic's UploadToCPAN is the Releaser that no_cpan removes, and
  # Dist::Zilla refuses to release without any Releaser. Unless the dist
  # brings its own (the Docker default, or the Run::Release that any
  # run_*_release adds), fake one so the rest of the flow (changelog, tag,
  # version bump, push) runs.
  if ($self->no_cpan && !$self->_docker_default && !%{ $self->_run_config('release') }) {
    $self->add_plugins('FakeRelease');
  }

  $self->add_plugins([
    'Git::CheckFor::CorrectBranch' => {
      release_branch => $self->release_branch,
    },
  ]);

  $self->add_plugins('Prereqs::FromCPANfile');

  # NextRelease is handled by @Git::VersionManager, except for a task, which
  # uses @Git: it stamps Changes here, with the same format and time zone as
  # @Git::VersionManager (changes_version_columns 10). It has to come before
  # @Git, so that its Git::Commit sees the stamped Changes (allow_dirty), and
  # before Author::GETTY::GitHubRelease, which reads the release notes from Changes.
  if ($self->is_task && !$self->no_changes) {
    $self->add_plugins([
      'NextRelease' => {
        ':version' => '5.033',
        time_zone  => 'UTC',
        format     => q<%-8v  %{yyyy-MM-dd HH:mm:ss'Z'}d%{ (TRIAL RELEASE)}T>,
      }
    ]);
  }

  if ($self->is_task) {
    $self->add_plugins('TaskWeaver');
  } else {
    unless ($self->no_podweaver) {
      $self->add_plugins([
        PodWeaver => { config_plugin => $self->weaver_config }
      ]);
    }
  }

  unless ($self->is_task || $self->manual_version) {
    $self->add_bundle('@Git::VersionManager' => {
      'RewriteVersion::Transitional.fallback_version_provider' => 'Git::NextVersion',
      'Git::Tag.tag_format' => $self->tag_format,
      # RewriteVersion::Transitional hands this on to its Git::NextVersion.
      defined $self->_version_regexp
        ? ( 'RewriteVersion::Transitional.version_regexp' => $self->_version_regexp ) : (),
      # The configured default bumps :InstallModules and :PerlExecFiles, but
      # @Git::VersionManager's post-release commit only allows ^lib/.*\.pm$ to be
      # dirty. Without this, bumped Perl executables under bin/ are left behind
      # as uncommitted changes, so their source stays one version behind lib/.
      # script/ likewise: a dist that adds "[ExecDir] dir = script" to its own
      # dist.ini (App-Briefing, whose bin/ belongs to its Claude Code plugin)
      # gets those files into :PerlExecFiles, so they are bumped too, and
      # configure() cannot see the dist's own [ExecDir] to derive the directory.
      'post-release commit.allow_dirty_match' => [ '^bin/', '^script/' ],
      $self->no_changes ? ( 'NextRelease.format' => '' ) : (),
      @{ $self->commit_files_after_release } ? ( commit_files_after_release => $self->commit_files_after_release ) : (),
      @{ $self->version_finder } ? (
        'RewriteVersion::Transitional.finder' => $self->version_finder,
        'BumpVersionAfterRelease.finder'      => $self->version_finder,
      ) : (),
    });
    $self->add_plugins([
      'Git::Push' => { push_to => 'origin' }
    ]);
  } else {
    $self->add_bundle('@Git' => {
      tag_format => $self->tag_format,
      push_to    => [ qw(origin) ],
    });
  }

  unless ($self->no_github || $self->no_github_release) {
    $self->add_plugins([
      'Author::GETTY::GitHubRelease' => {
        branch     => $self->release_branch,
        notes_from => 'ChangeLog',
      }
    ]);
  }

  # Binaries: one @Author::GETTY::Binary per binary = ..., sharing the
  # binary_* keys. They are published as assets of the GitHub release, so
  # that has to exist.
  if ($self->_binaries) {
    die "[\@Author::GETTY] binary release needs the GitHub release, but it is off "
      . "(no_github, no_github_release or no GitHub remote)\n"
      if $self->no_github || $self->no_github_release;
    unless (defined $self->payload->{binary_default} && !$self->payload->{binary_default}) {
      $self->add_bundle('@Author::GETTY::Binary' => { binary_name => $_ }) for $self->_binaries;
    }
  }

  # Docker support: if docker_image is set on this bundle, auto-add a single
  # default [@Author::GETTY::Docker] subsection so the dist has a working
  # Releaser without any extra config. Users who want multiple targets via
  # explicit [@Author::GETTY::Docker / name] subsections can opt out with
  # docker_default = 0 to suppress the auto-default.
  if ($self->_docker_default) {
    $self->add_bundle('@Author::GETTY::Docker' => {});
  }
}

__PACKAGE__->meta->make_immutable;

no Moose;

__END__

=pod

=encoding UTF-8

=head1 NAME

Dist::Zilla::PluginBundle::Author::GETTY - BeLike::GETTY when you build your dists

=head1 VERSION

version 0.331

=head1 SYNOPSIS

  name    = Your-App
  author  = You User <you@universe.org>
  license = Perl_5
  copyright_holder = You User
  copyright_year   = 2013

  [@Author::GETTY]
  author = YOUONCPAN

=head1 DESCRIPTION

This is the plugin bundle that GETTY uses. You can configure it (given values
are default):

  [@Author::GETTY]
  author = GETTY
  authority = ; optional, overrides author
  deprecated = 0
  release_branch = main
  tag_format = %v
  weaver_config = @Author::GETTY
  no_cpan = 0
  no_install = 0
  no_makemaker = 0
  no_license = 0 ; 1 when no_cpan is set
  no_installrelease = 0
  no_changes = 0
  no_podweaver = 0
  include_readme = 0
  xs = 0
  xs_alien = ; e.g. Alien::TinyCDB for XS with Alien
  installrelease_command = cpanm .

In default configuration it is equivalent to:

  [Git::GatherDir]
  include_dotfiles = 1
  exclude_filename = README.md ; unless include_readme
  exclude_filename = .karr     ; unless no_cpan
  exclude_filename = .ack.md
  exclude_filename = .worktreeinclude
  exclude_match = ^docs/superpowers/

  [GatherAgentContext]

  [@Filter]
  -bundle = @Basic
  -remove = GatherDir
  -remove = PruneCruft
  -remove = License ; LICENSE is committed, see generate_license
  -remove = ConfirmRelease ; comes back behind InstallCheck

  [Author::GETTY::InstallCheck] ; cpanm --test-only on the tarball, before the upload;
                                ; not with no_installrelease or Alien
  [ConfirmRelease]

  [LicenseFile]     ; checks the committed LICENSE against dist.ini

  [MetaConfig]
  [MetaJSON]
  [PodSyntaxTests]
  [Test::ChangesHasContent]
  [MetaProvides::Package]
  inherit_version = 1
  inherit_missing = 1
  meta_noindex    = 1

  [GithubMeta]      ; with a GitHub remote; a Gitea/Forgejo remote gets
                    ; [Author::GETTY::GiteaMeta], any other remote
                    ; [Repository], no remote at all none of them;
                    ; each reads origin, or the first remote without one

  [InstallRelease]
  install_command = cpanm .

  [Authority]
  :version = 1.009
  authority = cpan:GETTY ; cpan:$author, or cpan:$authority if set
  do_munging = 0
  do_metadata = 1

  [Git::CheckFor::CorrectBranch]
  release_branch = main

  [Prereqs::FromCPANfile]

  [PodWeaver]
  config_plugin = @Author::GETTY

  [@Git::VersionManager]
  ; handles versioning, changelog (NextRelease), commits, tags
  post-release commit.allow_dirty_match = ^bin/
  post-release commit.allow_dirty_match = ^script/
  ; ... the bundle adds these on top of the ^lib/.*\.pm$ default

  [Git::Push]
  push_to = origin

  [Author::GETTY::GitHubRelease]   ; with a GitHub remote
  branch     = main
  notes_from = ChangeLog
  ; notes_file defaults to "Changes" when notes_from = ChangeLog

If the C<task> argument is given to the bundle, PodWeaver is replaced with
TaskWeaver and AutoVersion is used for versioning (instead of
@Git::VersionManager). L<Dist::Zilla::Plugin::NextRelease> stamps F<Changes>
with the version and the UTC release time exactly like it does with
@Git::VersionManager, before @Git commits it, and
L<Dist::Zilla::Plugin::Test::ChangesHasContent> checks it (unless
C<no_changes> is set). You can also give a bigger major version with C<version>:

  [@Author::GETTY]
  task = 1
  version = 2 ; dist versions become 2.YYYYMMDD.NNN

If the C<manual_version> argument is given (a Bool switch), AutoVersion and
Git::NextVersion are omitted and the version is the top-level C<version> of
F<dist.ini>:

  version = 1.222333

  [@Author::GETTY]
  manual_version = 1

You can also use shortcuts for integrating L<Dist::Zilla::Plugin::Run>:

  [@Author::GETTY]
  run_after_build = script/do_this.pl --dir %s --version %s
  run_before_build = script/do_this.pl --version %s
  run_before_release = script/myapp_before1.pl %s
  run_release = deployer.pl --dir %d --tgz %a --name %n --version %v
  run_after_release = script/myapp_after.pl --archive %s --version %s
  run_test = script/tester.pl --name %n --version %v some_file.ext
  run_if_release_test = ./Build install
  run_if_release_test = make install

The phases are C<after_build>, C<before_build>, C<before_release>, C<release>,
C<after_release> and C<test>; each phase that has any of these keys gets one
plugin of the matching name (L<Dist::Zilla::Plugin::Run::AfterBuild>,
L<Dist::Zilla::Plugin::Run::BeforeBuild>,
L<Dist::Zilla::Plugin::Run::BeforeRelease>,
L<Dist::Zilla::Plugin::Run::Release>,
L<Dist::Zilla::Plugin::Run::AfterRelease>, L<Dist::Zilla::Plugin::Run::Test>).
Besides C<run_E<lt>phaseE<gt>>, which always runs its command, every phase
takes the conditional forms of L<Dist::Zilla::Plugin::Run>, passed on as the
option of the same name without the phase suffix (C<run_if_release_test>
becomes C<run_if_release> of C<Run::Test>):

=over 4

=item *

C<run_if_trial_E<lt>phaseE<gt>> runs its command only on a trial build or
release

=item *

C<run_no_trial_E<lt>phaseE<gt>> runs its command only on a build or release
that is not a trial

=item *

C<run_if_release_E<lt>phaseE<gt>> runs its command only during C<dzil release>
(C<DZIL_RELEASING> is set)

=item *

C<run_no_release_E<lt>phaseE<gt>> runs its command only outside of
C<dzil release>

=back

All of these keys can be given more than once. C<dzil release> sets
C<DZIL_RELEASING> before it builds the release, so in C<before_release>,
C<release> and C<after_release> a C<run_if_release_E<lt>phaseE<gt>> command
always runs and a C<run_no_release_E<lt>phaseE<gt>> command never does.

The commands take the placeholders of L<Dist::Zilla::Plugin::Run>, among them
C<%n> (distribution name), C<%v> (version), C<%d> (build directory, not in
C<before_build>) and C<%a> (archive, in C<before_release>, C<release> and
C<after_release>). C<%s> is positional: each C<%s> takes the next value of its
phase, and is empty once they run out:

=over 4

=item *

C<before_build>: the version

=item *

C<after_build>: the build directory, then the version

=item *

C<before_release> and C<release>: the archive

=item *

C<after_release>: the archive, then the version

=item *

C<test>: none

=back

You can also use add up configuration for L<Dist::Zilla::Plugin::Git::GatherDir>,
excluding I<root> or I<prefix>:

  [@Author::GETTY]
  include_readme = 1 # README.md is excluded by default
  gather_include_dotfiles = 1 # activated by default
  gather_include_untracked = 0
  gather_exclude_filename = dir/skip
  gather_exclude_match = ^local_

F<.karr> — the tracked config file for the karr autonomous-loop prompt, not
the kanban board state itself (that lives in C<refs/karr/*>) — is also
excluded from the gathered distribution files for CPAN releases (the
default, C<no_cpan = 0>). Set C<no_cpan = 1> to keep it in the built
distribution.

By default also excluded are agent working files: everything under
F<docs/superpowers/>, F<.ack.md> and F<.worktreeinclude>. F<.claude/>,
F<.codex>, F<docs/adr>, F<docs/research> and F<docs/agents> stay in the
distribution. Your own C<gather_exclude_*> add to these defaults.

It also combines on request with L<Dist::Zilla::Plugin::Alien>, you can set
all parameter of the Alien plugin here, just by preceeding with I<alien_>, the
only required parameter here is C<alien_repo>:

  [@Author::GETTY]
  alien_repo = http://myapp.org/releases
  alien_bins = myapp myapp_helper
  alien_name = myapp
  alien_pattern_prefix = myapp-
  alien_pattern_version = ([\d\.]+)
  alien_pattern_suffix = \.tar\.gz
  alien_pattern = myapp-([\d\.]+)\.tar\.gz

=head1 ATTRIBUTES

=head2 author

This is used to name the L<CPAN|http://www.cpan.org/> author of the
distribution for the authority. See L<Dist::Zilla::Plugin::Authority/authority>.

=head2 authority

Override the authority used in metadata. Use this when uploading modules
originally owned by another CPAN author. For example, to upload modules
with ETHER as the authority:

  [@Author::GETTY]
  authority = ETHER

The value may be given either bare (C<ETHER>) or with the C<cpan:> prefix
(C<cpan:ETHER>); both produce the same C<cpan:ETHER> authority, so the
prefix is never doubled. If not set, defaults to the C<author> value.

=head2 deprecated

Adds L<Dist::Zilla::Plugin::Deprecated> to the distribution.

=head2 release_branch

This variable is used to set the release_branch, only releases on this branch
will be allowed. See L<Dist::Zilla::Plugin::Git::CheckFor::CorrectBranch/release_branch>.

=head2 tag_format

Forwarded to L<@Git::VersionManager|Dist::Zilla::PluginBundle::Git::VersionManager>'s
C<Git::Tag.tag_format> (or, for C<task>/C<manual_version> dists, to
L<Dist::Zilla::Plugin::Git::Tag/tag_format> directly). Defaults to C<%v>, the bare
C<$VERSION> string (e.g. C<0.317>) — I<not> a C<v>-prefixed SemVer tag.

Override this when a release tag needs to satisfy another ecosystem's tooling, e.g. a
Go module published from the same tag, which requires strict C<vMAJOR.MINOR.PATCH>:

  [@Author::GETTY]
  tag_format = v%v.0

Perl's decimal C<$VERSION> only has two parts (major.minor as one decimal number, e.g.
C<0.317>), so the trailing C<.0> supplies the third, patch, part SemVer requires,
yielding a tag like C<v0.317.0>.

Note that C<%v> is still whatever C<$VERSION> is (Perl's own decimal versioning); this
option only changes the tag's formatting, not the version scheme itself.

The matching C<version_regexp> for L<Dist::Zilla::Plugin::Git::NextVersion>, which
finds the last release tag for a dist without C<$VERSION> in its source, is derived
from this format automatically (C<%v> gives C<^(\d[\d._]*)$>, C<v%v.0> gives
C<^v(\d[\d._]*)\.0$>); a format with any other C<%> code keeps that plugin's own
default C<^v(.+)$>.

=head2 weaver_config

This defines the L<PodWeaver> config that is used. See B<config_plugin> on
L<Dist::Zilla::Plugin::PodWeaver>.

=head2 no_github

If set to 1, this attribute will disable L<Dist::Zilla::Plugin::GithubMeta> and
will add L<Dist::Zilla::Plugin::Repository> instead (if the repository has a
remote, see below). It also disables
L<Dist::Zilla::Plugin::Author::GETTY::GitHubRelease>.

When unset, the bundle auto-detects whether the repository has a remote
pointing at C<github.com> (by scanning F<.git/config>). If no GitHub remote is
found — e.g. the dist lives on GitLab, Codeberg, a private Gitea, or has no
remote at all — C<no_github> defaults to 1 so that the GitHub-specific plugins
are skipped entirely. Set C<no_github = 0> explicitly to force GitHub plugins
on even without a detected remote.

For repository metadata in the no-GitHub case the bundle is forge-aware: a
remote pointing at a Gitea/Forgejo host gets proper C<repository>/
C<bugtracker>/C<homepage> resources via
L<Dist::Zilla::Plugin::Author::GETTY::GiteaMeta> (the Gitea/Forgejo counterpart
of L<Dist::Zilla::Plugin::GithubMeta>); any other remote falls back to the
generic L<Dist::Zilla::Plugin::Repository>. A repository without any remote
gets none of them: there is no URL to report. The known Gitea hosts
(C<codeberg.org> and the author's own instance) are detected automatically;
for any other self-hosted Gitea/Forgejo instance set L</gitea>. Purely
additive — GitHub-hosted distributions are unaffected.

The repository metadata comes from the C<origin> remote, or from the first
remote when there is no C<origin>: GithubMeta, GiteaMeta and Repository are all
pointed at it, and its host is the one checked for a Gitea/Forgejo forge.

=head2 gitea

If set to 1, the dist's git remote host is treated as a Gitea/Forgejo instance
and gets C<repository>/C<bugtracker>/C<homepage> META via
L<Dist::Zilla::Plugin::Author::GETTY::GiteaMeta>, built for that host. Use this
for a self-hosted Gitea/Forgejo that is not one of the auto-detected known
hosts. Has no effect when a GitHub remote is present (GitHub wins).

=head2 no_github_release

If set to 1, L<Dist::Zilla::Plugin::Author::GETTY::GitHubRelease> will not be used
even though GitHub integration is otherwise active. Like L</no_github>, this
defaults to 1 when no GitHub remote is detected in the repository's remotes.

When this option is B<not> set (the default), C<dzil release> will create a
GitHub Release for the new tag and attach the CPAN tarball. This requires a
F<~/.github-identity> file in your home directory with C<login> and C<token>
fields; the token needs write access to the repository's Contents. See
L<Config::Identity::GitHub> for authentication details (including GPG-encrypted
identity files).

=head2 no_cpan

If set to 1, this attribute will disable L<Dist::Zilla::Plugin::UploadToCPAN>.
By default a dzil release would release to L<CPAN|http://www.cpan.org/>.

Dist::Zilla refuses to release without a Releaser plugin, so the bundle adds
L<Dist::Zilla::Plugin::FakeRelease> in its place, which lets C<dzil release>
run the rest of the flow (changelog, tag, version bump, push). It is left out
when the dist brings a Releaser of its own: the default Docker subsection
(L</docker_image>) or L<Dist::Zilla::Plugin::Run::Release>, which any of
C<run_release>, C<run_if_trial_release>, C<run_no_trial_release>,
C<run_if_release_release> and C<run_no_release_release> adds. A Releaser you
add by hand to your F<dist.ini> is not seen by the bundle, so if you do that,
you will have the fake one as well.

It also makes B<version_finder> default to C<:MainModule>.

=head2 no_changes

If set to 1, then L<Dist::Zilla::Plugin::NextRelease> (from @Git::VersionManager,
or the one a C<task> adds itself) will not generate changes entries. As the
version heading is then blank, L<Dist::Zilla::Plugin::Test::ChangesHasContent>
is left out as well.

=head2 commit_files_after_release

Extra files to fold into the release commit, forwarded to
L<@Git::VersionManager|Dist::Zilla::PluginBundle::Git::VersionManager>'s
option of the same name (which wires them into the C<Git::Commit> plugin's
C<allow_dirty>). Useful for companion artefacts that are rewritten by a
C<run_before_release> hook and must ship in the same commit as the version
bump — e.g. a sibling Python/JS package version file.

Multi-value:

  [@Author::GETTY]
  run_before_release = xbin/release.pl python-prep %v
  commit_files_after_release = python/locale_simple.py
  commit_files_after_release = js/package.json

This is B<not> needed for Perl executables: the C<$VERSION> bump after a
release covers them through the C<:PerlExecFiles> finder, but
@Git::VersionManager only allows C<^lib/.*\.pm$> to be dirty in the commit that
records the bump. The bundle therefore passes additional
C<allow_dirty_match> rules of C<^bin/> and C<^script/> into that commit, so a
bumped Perl executable is committed along with the modules instead of being
left behind in the working tree. C<script/> covers a dist that installs its
programs from there with C<[ExecDir] dir = script> in its own F<dist.ini>.

=head2 no_podweaver

If set to 1, then L<Dist::Zilla::Plugin::PodWeaver> is not used.

=head2 include_readme

By default, this bundle excludes F<README.md> from the gathered distribution
files. This keeps GitHub-specific Markdown READMEs out of release tarballs and
avoids awkward rendering on sites like MetaCPAN.

Set this attribute to 1 if you explicitly want to ship F<README.md> in the
distribution.

F<.karr> is also excluded from the gathered distribution files, independently
of this attribute, whenever this is a CPAN release (C<no_cpan = 0>, the
default). Set C<no_cpan = 1> to have it included in the built distribution.

=head2 generate_license

By default this bundle expects F<LICENSE> to be a committed file in the
repository. It removes L<Dist::Zilla::Plugin::License> from C<@Basic>, so the
file is gathered from git like any other source file, and adds
L<Dist::Zilla::Plugin::LicenseFile>, which aborts the build when that file is
missing or no longer matches the distribution's C<license>,
C<copyright_holder> and C<copyright_year>.

The point is the repository, not the tarball: GitHub, Gitea and Forgejo detect
and link a licence from a committed F<LICENSE>, and a generated one is never
there to be found. Write the file with C<dzil genlicense> and commit it.

Set this attribute to 1 to go back to the generated file — C<@Basic> keeps its
License plugin and no check is added. Use it for distributions that
deliberately ship no committed F<LICENSE>.

=head2 no_license

If set to 1, the bundle does nothing about F<LICENSE>: none is generated and
no committed one is demanded. A F<LICENSE> that is committed anyway is still
gathered from git like any other file, just not checked. C<license> in
F<dist.ini> stays required by L<Dist::Zilla> and still feeds the metadata and
the POD.

This is the default with C<no_cpan = 1> — a distribution that never reaches
CPAN is usually private and has no licence to publish. Set C<no_license = 0>
to keep the committed-file check there, or C<generate_license = 1> to have the
file generated. C<no_license = 1> together with C<generate_license = 1> is an
error.

=head2 xs

If set to 1, then L<Dist::Zilla::Plugin::ModuleBuildTiny> is used for building.
This is suitable for pure-Perl XS modules that don't need external libraries.
This will also automatically set B<no_makemaker> to 1.

For XS modules that depend on Alien-provided libraries, use B<xs_alien> instead.

=head2 no_install

If set to 1, the resulting distribution can't be installed.

=head2 no_makemaker

If set to 1, the resulting distribution will not use L<Dist::Zilla::Plugin::MakeMaker>.
This is an internal function, and you should know what you do, if you activate
this flag.

=head2 no_installrelease

By default, this bundle will install your distribution after the release. If
you set this attribute to 1, then this will not happen, and neither does the
install test before the upload
(L<Dist::Zilla::Plugin::Author::GETTY::InstallCheck>). See
L<Dist::Zilla::Plugin::InstallRelease>.

If you use the L<Dist::Zilla::Plugin::Alien> options, then this one will not
use L<Dist::Zilla::Plugin::InstallRelease>, instead, it will use the trick
mentioned in L<Dist::Zilla::Plugin::Alien/InstallRelease>.

=head2 installrelease_command

If you don't like the usage of L<App::cpanminus> to install your distribution
after install, you can set another command here. See B<install_command> on
L<Dist::Zilla::Plugin::InstallRelease>.

=head2 irc

Specify an IRC channel for support. This will be added to the distribution
metadata and displayed in the SUPPORT section of the generated POD.

  [@Author::GETTY]
  irc = #perl

The channel name can be specified with or without the leading C<#>.

=head2 irc_server

Specify the IRC server. Defaults to C<irc.perl.org>.

  [@Author::GETTY]
  irc = #mychannel
  irc_server = irc.libera.chat

=head2 irc_user

Specify the IRC username to display in the SUPPORT section. Defaults to
C<Getty> when author is C<GETTY>.

If C<irc> is set but C<irc_user> is not, the IRC section will only mention
the channel without referencing a specific user.

  [@Author::GETTY]
  irc = #perl
  irc_user = Getty or ether

=head2 adoptme

If set to 1, this marks the distribution as available for adoption. This will
add C<x_adoptme> metadata to the distribution, which is recognized by
L<MetaCPAN|https://metacpan.org/> and displayed prominently to indicate that
the current maintainer is looking for someone to take over the module.

  [@Author::GETTY]
  adoptme = 1

=head2 alien_build

Set to 1 for distributions that use L<Alien::Build> to provide a C library.
This adds L<Dist::Zilla::Plugin::AlienBuild>, which generates a C<Makefile.PL>
driven by C<Alien::Build::MM> — B<no_makemaker> is left at its default (0),
since C<Alien::Build::MM> munges the MakeMaker-generated C<Makefile.PL>
rather than replacing it. Ship an C<alienfile> in the distribution root to
describe how to probe for or build the library.

  [@Author::GETTY]
  alien_build = 1

=head2 xs_alien

For XS modules that depend on an Alien-provided library, specify the Alien
module name. This automatically sets up L<Dist::Zilla::Plugin::MakeMaker::Awesome>
with the correct configuration:

  [@Author::GETTY]
  xs_alien = Alien::TinyCDB

The XS object name is derived from the Alien module name (e.g., C<Alien::TinyCDB>
becomes C<TinyCDB>). If your XS file has a different name, use B<xs_object>
to override:

  [@Author::GETTY]
  xs_alien = Alien::TinyCDB
  xs_object = MyXS

=head2 xs_object

Override the XS object name when using B<xs_alien>. By default, the object
name is derived from the Alien module name (the last component after C<::>).

=head2 version_finder

Multi-value; forwarded verbatim as the C<finder> option of the plugins that
do the C<$VERSION> rewrite — see those for what a finder selects:

=over 4

=item *

L<Dist::Zilla::Plugin::RewriteVersion::Transitional> and
L<Dist::Zilla::Plugin::BumpVersionAfterRelease> (via
L<@Git::VersionManager|Dist::Zilla::PluginBundle::Git::VersionManager> on
the default release path)

=item *

L<Dist::Zilla::Plugin::PkgVersion> (when B<task> or B<manual_version> is
set)

=back

By default, CPAN distributions use C<:InstallModules> and
C<:PerlExecFiles>: modules and Perl executables get the distribution version,
while Bash and other non-Perl executables are not parsed by the PPI-based
version plugins. With B<no_cpan>, the default is C<:MainModule>. Setting the
option explicitly always wins.

=head1 CONTINUOUS INTEGRATION

Every distribution using C<[@Author::GETTY]> can share the same CI mechanics
via a composite GitHub Action hosted in this bundle's repository:

  Getty/p5-dist-zilla-pluginbundle-author-getty/.github/actions/dzil-test

The action installs L<Dist::Zilla>, bootstraps all C<dist.ini> plugins via
C<dzil authordeps>, and then installs distribution prerequisites with
C<dzil listdeps --author>.  The C<--author> flag is essential: it includes
C<develop>-phase prerequisites such as L<Test::Pod>, which
L<Dist::Zilla::Plugin::PodSyntaxTests> (always active in this bundle) registers
as a C<develop requires>.  Without it, author tests will fail with a missing
module — do B<not> paper over this by adding C<Test::Pod> to the cpanfile's
C<on test> block.

Reference the action as C<...dzil-test@v1>, as in the examples below. The
C<v1> tag is moved by the maintainer when the action changes, so a dist
pinned to it gets a change only then, and not on the next CI run as with
C<@main>, where every change lands in all consuming CI runs at once.

=head2 Pure-Perl distributions

A minimal workflow for a pure-Perl dist (no system libraries required):

  # .github/workflows/ci.yml
  name: ci
  on:
    push:
      branches: ['*']
      tags-ignore: ['*']
    pull_request:
  jobs:
    test:
      runs-on: ubuntu-latest
      strategy:
        fail-fast: false
        matrix:
          perl-version: ['5.36', '5.38', '5.40']
      container:
        image: perl:${{ matrix.perl-version }}-bookworm
      steps:
        - uses: actions/checkout@v4
        - name: Fix safe.directory
          run: git config --global --add safe.directory "$GITHUB_WORKSPACE"
        - name: perl -V
          run: perl -V
        - uses: Getty/p5-dist-zilla-pluginbundle-author-getty/.github/actions/dzil-test@v1

=head2 Alien / XS distributions (system libraries)

When the distribution wraps a C library, add system-library installation
before the shared action, and a second job that forces a vendored build:

  jobs:
    system-lib:
      runs-on: ubuntu-latest
      container:
        image: perl:5.40-bookworm
      steps:
        - uses: actions/checkout@v4
        - name: Fix safe.directory
          run: git config --global --add safe.directory "$GITHUB_WORKSPACE"
        - run: apt-get update && apt-get install -y libfoo-dev pkg-config
        - uses: Getty/p5-dist-zilla-pluginbundle-author-getty/.github/actions/dzil-test@v1

    share-build:
      runs-on: ubuntu-latest
      container:
        image: perl:5.40-bookworm
      steps:
        - uses: actions/checkout@v4
        - name: Fix safe.directory
          run: git config --global --add safe.directory "$GITHUB_WORKSPACE"
        - run: apt-get update && apt-get install -y cmake build-essential
        - uses: Getty/p5-dist-zilla-pluginbundle-author-getty/.github/actions/dzil-test@v1
          with:
            install-type: share

The C<install-type: share> input sets C<ALIEN_INSTALL_TYPE=share>, which forces
the dist to build and vendor the C library instead of using a system-provided one.

=head2 Forgejo / self-hosted Gitea

The composite action is forge-neutral (plain shell + cpanm + dzil).  On a
Forgejo instance, reference it with a fully-qualified URL so the action is
always fetched from GitHub regardless of the instance's
C<DEFAULT_ACTIONS_URL> setting:

  - uses: https://github.com/Getty/p5-dist-zilla-pluginbundle-author-getty/.github/actions/dzil-test@v1

Alternatively, set C<DEFAULT_ACTIONS_URL = https://github.com> in the
Forgejo C<app.ini> and use the short form as on GitHub.

Forgejo reads workflow files from F<.github/workflows/> as well as
F<.forgejo/workflows/>, so the same YAML file works on both forges.

To verify that your Forgejo instance resolves the composite action correctly,
push a minimal probe workflow and watch the job log:

  # .forgejo/workflows/probe.yml
  name: probe
  on: [push]
  jobs:
    probe:
      runs-on: ubuntu-latest
      container:
        image: perl:5.40-bookworm
      steps:
        - uses: https://github.com/actions/checkout@v4
        - uses: https://github.com/Getty/p5-dist-zilla-pluginbundle-author-getty/.github/actions/dzil-test@v1

If the action step fails to resolve (Forgejo does not yet support cross-repo
composite actions via subdirectory paths in all configurations), the fallback
is to vendor a copy of F<.github/actions/dzil-test/action.yml> directly into
each distribution repository and reference it locally:

  - uses: ./.github/actions/dzil-test

=head1 SEE ALSO

L<Dist::Zilla::Plugin::Alien>

L<Dist::Zilla::Plugin::Authority>

L<Dist::Zilla::PluginBundle::Git>

L<Dist::Zilla::PluginBundle::Git::VersionManager>

L<Dist::Zilla::Plugin::Git::CheckFor::CorrectBranch>

L<Dist::Zilla::Plugin::GitHub::CreateRelease>

L<Dist::Zilla::Plugin::Author::GETTY::GitHubRelease>

L<Dist::Zilla::Plugin::GithubMeta>

L<Dist::Zilla::Plugin::InstallRelease>

L<Dist::Zilla::Plugin::MakeMaker::Awesome>

L<Dist::Zilla::Plugin::MakeMaker::SkipInstall>

L<Dist::Zilla::Plugin::MetaProvides::Package>

L<Dist::Zilla::Plugin::PodWeaver>

L<Dist::Zilla::Plugin::Repository>

L<Dist::Zilla::Plugin::Author::GETTY::GiteaMeta>

L<Dist::Zilla::Plugin::Run>

L<Dist::Zilla::Plugin::TaskWeaver>

=head2 Docker Support

The bundle supports Docker image building via L<Dist::Zilla::Plugin::Docker::API>.
The simplest form is a single image — set C<docker_image> on the bundle and a
default Docker build/release pipeline is wired in for you:

  [@Author::GETTY]
  docker_image = registry/app
  docker_tags  = latest %v

That alone gives you a working Releaser (no separate C<[UploadToCPAN]> needed
for non-CPAN dists) — C<dzil build> builds the image, C<dzil release> tags
and pushes it.

For multi-target builds, add explicit C<[@Author::GETTY::Docker / name]>
subsections — each produces one independent C<Docker::API> plugin:

  [@Author::GETTY]
  docker_image    = registry/app
  docker_tags     = latest %v
  docker_default  = 0    ; suppress the auto-default; subsections handle it

  [@Author::GETTY::Docker / runtime-root]
  target = runtime-root

  [@Author::GETTY::Docker / runtime-user]
  target = runtime-user
  local  = 1
  tags   = user

Subsections inherit C<image>, C<tags>, and C<local> from the parent's
C<docker_image>, C<docker_tags>, and C<docker_local> settings, but each
subsection can override them individually. See
L<Dist::Zilla::PluginBundle::Author::GETTY::Docker> for the full attribute list.

=head2 docker_image

Docker image repository to publish to. When set, the bundle auto-adds a
single default L<Dist::Zilla::Plugin::Docker::API> plugin (via
L<[@Author::GETTY::Docker]|Dist::Zilla::PluginBundle::Author::GETTY::Docker>)
so C<dzil release> has a working Releaser without any extra config. Also
acts as the inherited default for any explicit C<[@Author::GETTY::Docker /
name]> subsections.

=head2 docker_tags

Whitespace-separated list of tags applied to the image. Default: C<latest
%V %v>. Inherited by subsections.

=head2 docker_local

If true, the image is built and tagged but not pushed. Inherited by
subsections.

=head2 docker_default

Defaults to true. Set to C<0> to suppress the auto-default plugin when
C<docker_image> is set — use this when you configure your Docker builds
exclusively through explicit C<[@Author::GETTY::Docker / name]> subsections
and don't want an extra plugin added behind your back.

=head2 Binaries

A distribution can ship standalone binaries of its scripts, packed with
L<PAR::Packer> (C<pp>), as assets of its GitHub release. Declare them with
C<binary>; the bundle adds one L<Dist::Zilla::Plugin::Author::GETTY::Binary>
per binary, which writes them to the C<x_binaries> key of F<META.json>. A
reusable GitHub Actions workflow of this repository reads that key, packs the
binaries on the five platforms, checks them and attaches them to the release.

  [@Author::GETTY]
  binary           = foo bar
  binary_modules   = Some::Module Other::*
  binary_require   = Some::Module
  binary_platforms = linux-x86_64 linux-arm64
  binary_pp_args   = sh share/pp-args.sh
  binary_verify    = sh share/verify.sh
  binary_smoke     = sh share/smoke.sh
  binary_prepare   = sh share/prepare.sh

Only C<binary> is needed; every other key is optional. A binary C<foo> is packed
from F<bin/foo> (a different script needs an explicit
C<[@Author::GETTY::Binary / foo]> subsection with C<script>, see
L<Dist::Zilla::PluginBundle::Author::GETTY::Binary>).

The distribution calls the workflow from its own
F<.github/workflows/binaries.yml>, which has to exist before C<dzil release>
(the release is refused without it):

  name: binaries
  on:
    release:
      types: [published]
    workflow_dispatch:
      inputs:
        tag:
          description: Release tag to build and attach; empty = probe run
          required: false
  jobs:
    binaries:
      permissions:
        contents: write
      uses: Getty/p5-dist-zilla-pluginbundle-author-getty/.github/workflows/dzil-binary.yml@binary-v1
      with:
        tag: ${{ github.event.release.tag_name || inputs.tag }}

A published release builds from the release's CPAN tarball and attaches, per
binary and platform, C<NAME-VERSION-PLATFORM> (C<.exe> on Windows), plus
F<SHA256SUMS>, F<install.sh>, F<install.ps1> and F<provenance.json>. Started by
hand with an empty C<tag>, the workflow is a probe run: it builds the
checked-out commit and keeps the result as workflow artifacts, touching no
release.

F<provenance.json> is the build's provenance manifest: the source commit (for
a release the commit its tag ends at), the commit of the workflow and of the
scripts it ran, the run, the dist tarball and the hash of every binary, and
per build leg and smoke run the runner, its image, the machine (OS,
architecture, libc or kernel ABI), the container image smoked in and the
packing perl and L<PAR::Packer>. Before it is written, what the plan, the
build legs and the smoke runs recorded is checked against the build plan, the
binaries and each other, and a failed check stops the release; the release
gets its assets only when the manifest matches F<SHA256SUMS>, which does not
list the manifest. Every run, probe or release, keeps the manifest as the
workflow artifact C<DIST-VERSION.provenance> (a probe's VERSION is C<probe->
and seven hex digits of its commit).

The workflow runs its scripts (F<.github/dzil-binary/> of this repository) from
its own commit, the one the C<uses:> line resolves to, and pins that commit
once for all of its jobs; the C<bundle_ref> input names another ref of this
repository to run them from instead. The calling workflow needs no permission
beyond the C<contents: write> shown above.

Binaries are assets of the GitHub release, so C<binary> forces it: the bundle
dies when C<no_github> or C<no_github_release> is set, or when no GitHub remote
was found. The release of a distribution with binaries is not marked as the
latest release by the release plugin
(L<Dist::Zilla::Plugin::Author::GETTY::GitHubRelease>); the workflow marks it
after it attached the binaries, when its version is newer than the current
latest release.

The installers are rendered per release. With the distribution name upper-cased
and C<-> turned into C<_> as prefix (C<MCP_WIKI_> for C<MCP-Wiki>), they read
C<PREFIX_VERSION> (install that version instead), C<PREFIX_INSTALL_DIR>
(default F<~/.local/bin>, or F<%LOCALAPPDATA%\Programs\DIST> on Windows),
C<PREFIX_PLATFORM> (override the detected platform) and C<PREFIX_BASE_URL> (the
releases URL, default the GitHub releases of the repository):

  curl -fsSL https://github.com/OWNER/REPO/releases/latest/download/install.sh | sh -s -- foo

Without names they install every binary of the release. The binaries are built
for C<linux-x86_64>, C<linux-arm64>, C<macos-arm64>, C<macos-x86_64> and
C<windows-x86_64>. The Linux binaries must not need a glibc newer than 2.28,
which the build checks (C<$GLIBC_FLOOR> in F<.github/dzil-binary/lib-gate.pl>).

Packing runs again at C<dzil build> as a local check, which needs C<pp> in the
C<PATH> (L<PAR::Packer>) and fails the build without it. Set the environment
variable C<DZIL_BINARY_SKIP> to a true value to skip that local check,
including C<binary_verify> and C<binary_smoke>. As in the workflow, neither
sees C<PERL5LIB> in the local check, and C<binary_verify> gets the caller's in
C<DZIL_BINARY_PERL5LIB>.

=head2 binary

Whitespace-separated names of the binaries; may be repeated. Each name becomes
a binary packed from F<bin/NAME>. Setting it turns the binary release on.

=head2 binary_default

Defaults to true. Set to C<0> to not add the binaries from C<binary> and
configure them through explicit C<[@Author::GETTY::Binary / name]> subsections
instead, as with C<docker_default>.

=head2 binary_modules

Whitespace-separated modules packed into every binary besides what C<pp>
finds itself, each passed as C<-M>. A trailing C<::*> takes the whole
namespace below, at any depth, but not the module itself: C<Foo::*> goes to
C<pp> as C<-M Foo::**> and packs every F<.pm> file below F<Foo/> in F<lib> and
C<@INC>, not F<Foo.pm>; name C<Foo> as well to pack that too. A namespace with
nothing in it packs nothing and does not fail the build; list it in
C<binary_require> to make it fail. Default: none. Inherited by subsections.

=head2 binary_require

Whitespace-separated modules (or C<Namespace::*> globs) that have to be inside
every finished binary; the build fails when one is missing. A glob is the
namespace of C<binary_modules>: any one module below C<Namespace>, at any
depth, meets it, F<Namespace.pm> alone does not. Default: none.
Inherited by subsections.

=head2 binary_platforms

Whitespace-separated platforms to build, out of C<linux-x86_64>,
C<linux-arm64>, C<macos-arm64>, C<macos-x86_64> and C<windows-x86_64>. Default:
all five. Dist-wide: a subsection that sets C<platforms> is refused.

=head2 binary_pp_args

A shell command run in the distribution root whose output is added to the
C<pp> command line, one argument per line (empty lines dropped, a trailing
carriage return removed, no word splitting). Default: none. Inherited by
subsections.

=head2 binary_verify

A shell command run in the distribution root after packing, with the path of
the binary appended as its argument. A failing exit status fails the build.
It runs without C<PERL5LIB>, so the binary under test finds no module outside
itself, and gets in C<DZIL_BINARY_PERL5LIB> the C<PERL5LIB> under which the
packing perl loads the distribution's dependencies: in the workflow the build
leg's local lib, with the packing perl first in the C<PATH>; in the local check
the caller's C<PERL5LIB>, empty without one. A verify that compares the binary
with its script runs that perl as
C<PERL5LIB=$DZIL_BINARY_PERL5LIB perl -Ilib bin/foo>.
Default: none, the workflow then notes that no verify is declared. Inherited by
subsections.

=head2 binary_smoke

A shell command like C<binary_verify>, which the workflow runs on every
platform on a clean machine without Perl (Linux inside the images AlmaLinux 8
and 9 and Debian bookworm slim, macOS and Windows on the runner as it is),
with the binary as its argument. It runs without C<PERL5LIB> and without
C<DZIL_BINARY_PERL5LIB>, in the local check too. Default: none, the binary is
then not smoke tested. Inherited by subsections.

=head2 binary_prepare

A shell command run once per platform before the dependencies are installed,
for building what the binaries need (a system library, say). Its first word
has to be a file of the distribution; the file's checksum keys the cache of its
result. Default: none. Dist-wide: a subsection that sets C<prepare> is refused.

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/Getty/p5-dist-zilla-pluginbundle-author-getty/issues>.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHOR

Torsten Raudssus <getty@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2012-2026 by Torsten Raudssus <torsten@raudssus.de> L<https://raudssus.de/>.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
