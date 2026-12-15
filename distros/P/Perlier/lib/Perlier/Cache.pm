package Perlier::Cache;
use v5.26;
use warnings;
use feature qw(signatures);
no warnings qw(experimental::signatures);

# Which file contents are already formatted: their output is their input.
# That depends on the bytes, what they are read as (Perl or a POD
# document), the layout options and perlier's code alone, not on the path,
# the time or other files, so entries are digests of contents and kind.
# Renames, branch switches and fresh clones keep their hits, and a stale
# entry cannot exist: changed bytes are other bytes. Only fixed points are
# kept; a file perlier changes or refuses is formatted each time.
# A fixed point may have statements left as written, and POD examples that
# are not Perl: their lines and why are kept with it, so the warnings come
# again without the verifications that found them (which also run the
# file's BEGIN blocks and use). The statements depend on the modules the
# file loads too: they hold for the library paths they were found with,
# and a module that changes in place is not noticed. At worst, a statement
# perlier could now format stays as written.
#
# One file per profile (perlier's code and options), of 32-byte SHA-256
# digests with the day each was last used, the statements left as written
# and the notes. Writers merge with what is on disk and rename into place, so
# parallel runs lose at most some entries. A cache that fails only costs
# time.

use Digest::SHA ();
use File::Spec;
use File::Temp ();

# Files of other formats, such as version 1's, read as empty
my $MAGIC = "perlier-cache 4\n";
my $RECORD = 'a32 N N/a*';
my $KEEP_DAYS = 30;

sub new($class, %arg) {
  return bless {
    dir => $arg{dir},
    warn_on_failure => $arg{warn_on_failure},
    today => int(time / 86400),
    entries => {},
  }, $class;
}

# Where a user's caches go
sub default_dir($class) {
  my $home = $ENV{HOME} || ($^O eq 'MSWin32' ? $ENV{USERPROFILE} : undef);
  my $base =
    $ENV{XDG_CACHE_HOME} ||
    ($^O eq 'MSWin32' ? $ENV{LOCALAPPDATA} : undef) ||
    ($home &&
      File::Spec->catdir(
        $home,
        $^O eq 'darwin' ? ('Library', 'Caches') : '.cache',
      )) ||
    return undef;
  return File::Spec->catdir($base, 'perlier');
}

# $kind: what the bytes are read as, such as 'pod' for a POD document;
# empty for Perl
sub digest($self, $bytes, $kind = '') {
  return Digest::SHA::sha256(length $kind ? "$kind\0$bytes" : $bytes);
}

# A name for perlier's code and these layout options, or undef when the
# code cannot be told apart: then there is no cache.
sub profile_id($self, $options) {
  my $code = $self->{code} //= eval { _code_identity() } // '';
  return undef if !length $code;
  my $layout = join "\0", map { "$_=$options->{$_}" } sort keys %$options;
  return Digest::SHA::sha256_hex("$code\0$layout");
}

# The modules perl loaded, and the compiled grammar, byte for byte: a change
# without a new version counts too
sub _code_identity() {
  my @files = (
    (map { $INC{$_} } sort grep { m{\APerlier(?:/|\.pm\z)} } keys %INC),
    grep { m{/Perlier/} } @DynaLoader::dl_shared_objects,
  );
  die "Perlier is not loaded\n" if !grep { m{/Perlier/Tree\.pm\z} } @files;
  my $sha = Digest::SHA->new(256);
  $sha->add("$^V\0");
  $sha->addfile($_, 'b') for @files;
  return $sha->hexdigest;
}

# Undef for contents not known to be formatted; else what was left as
# written in them, as Perlier::Result gives it: { kept => [...], notes =>
# [...] }. @$inc: the library paths of the verification.
sub known($self, $profile, $digest, $inc) {
  my $entry = $self->_entries($profile)->{$digest} // return undef;
  my ($paths, @lines) = split /\n/, $entry->{kept};
  return undef if length($paths // '') && $paths ne _paths($inc);
  $self->_use($profile, $digest, $entry->{kept});
  my %known = (kept => [], notes => []);
  for (@lines) {
    my ($kind, $first, $last, $why) = split /\t/;
    push @{$known{$kind eq 'n' ? 'notes' : 'kept'}}, [$why, $first, $last];
  }
  return \%known;
}

# $kept, $notes: as Perlier::Result->kept and ->notes give them, the
# statements kept found with the library paths @$inc; notes depend on the
# bytes alone
sub add($self, $profile, $digest, $inc, $kept, $notes = []) {
  my $line = sub ($kind, $item) {
    my ($why, $first, $last) = @$item;
    return join "\t", $kind, $first, $last, $why =~ s/[\t\n]/ /gr;
  };
  my @lines = (
    (map { $line->('k', $_) } @$kept),
    (map { $line->('n', $_) } @$notes),
  );
  $self->_use(
    $profile,
    $digest,
    join '', map { "$_\n" } !@lines ? () : (@$kept ? _paths($inc) : ''), @lines,
  );
  return;
}

sub _paths($inc) {
  return Digest::SHA::sha256_hex(
    join "\0", map { File::Spec->rel2abs($_) } @$inc,
  );
}

sub _use($self, $profile, $digest, $kept) {
  my $entries = $self->_entries($profile);
  my $was = $entries->{$digest};
  return if $was && $was->{day} >= $self->{today} && $was->{kept} eq $kept;
  $entries->{$digest} = { day => $self->{today}, kept => $kept };
  $self->{changed}{$profile} = 1;
  return;
}

# Writes the profiles that changed, merged with what other runs wrote
sub save($self) {
  my @changed = sort keys %{$self->{changed} // {}};
  return if !@changed;
  my $ok = eval {
    _make_dir($self->{dir});
    for my $profile (@changed) {
      my $file = $self->_file($profile);
      my %merged = %{_read($file)};
      my $mine = $self->{entries}{$profile};
      for my $digest (keys %$mine) {
        $merged{$digest} = $mine->{$digest}
          if !$merged{$digest} ||
            $merged{$digest}{day} <= $mine->{$digest}{day};
      }
      my $oldest = $self->{today} - $KEEP_DAYS;
      _write(
        $self->{dir},
        $file,
        join '',
          map { pack $RECORD, $_, @{$merged{$_}}{qw(day kept)} } sort grep {
            $merged{$_}{day} >= $oldest
          } keys %merged,
      );
    }
    $self->_forget_old_files;
    1;
  };
  warn "[warn] cache: $@" if !$ok && $self->{warn_on_failure};
  return;
}

sub _entries($self, $profile) {
  return $self->{entries}{$profile} //= _read($self->_file($profile));
}

sub _file($self, $profile) {
  return File::Spec->catfile($self->{dir}, "$profile.cache");
}

# Anything but a cache file of this format reads as empty
sub _read($file) {
  return {} if !-f $file;
  open my $fh, '<:raw', $file or return {};
  my $bytes =
    do {
      local $/;
      <$fh>;
    } // return {};
  return {} if substr($bytes, 0, length $MAGIC, '') ne $MAGIC;
  my @fields = eval { unpack "($RECORD)*", $bytes };
  return {}
    if @fields % 3 || length($bytes) != length pack "($RECORD)*", @fields;
  my %entries;
  while (my ($digest, $day, $kept) = splice @fields, 0, 3) {
    $entries{$digest} = { day => $day, kept => $kept };
  }
  return \%entries;
}

sub _write($dir, $file, $records) {
  my $tmp =
    eval { File::Temp->new(DIR => $dir, SUFFIX => '.tmp') } //
    die "$dir: cannot write\n";
  binmode $tmp;
  print {$tmp} $MAGIC, $records;
  close $tmp or die "$file: $!\n";
  # File::Temp makes it private; a cache is as shared as its directory
  chmod 0666 & ~umask, $tmp->filename;
  rename $tmp->filename, $file or die "$file: $!\n";
  $tmp->unlink_on_destroy(0);
  return;
}

sub _make_dir($dir) {
  return if -d $dir;
  require File::Path;
  File::Path::make_path($dir, { error => \my $errors });
  die "$dir: cannot create\n" if !-d $dir;
  # Tools that back up or archive skip directories marked as caches
  open my $tag, '>', File::Spec->catfile($dir, 'CACHEDIR.TAG') or return;
  print {$tag}
    "Signature: 8a477f597d28d172789f06886806bc55\n",
    "# perlier's cache; see https://bford.info/cachedir/\n";
  return;
}

# Profiles of older perliers and other options, unused for a month, and
# what an interrupted write left
sub _forget_old_files($self) {
  opendir my $dh, $self->{dir} or return;
  for my $name (readdir $dh) {
    my $days =
      $name =~ /\A[0-9a-f]{64}\.cache\z/
        ? $KEEP_DAYS
        : $name =~ /\.tmp\z/
          ? 1
          : next;
    my $file = File::Spec->catfile($self->{dir}, $name);
    my $age = -M $file // next; # another run removed it
    unlink $file if $age > $days;
  }
  return;
}

1;
